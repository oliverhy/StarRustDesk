import { rcp } from '@kit.RemoteCommunicationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { url, util } from '@kit.ArkTS';
import { RustDeskNapi } from './RustDeskNapi';
import { ApiAccountStore, ApiSession, ApiClientIdentity } from './ApiAccountStore';
import { ApiConnectionPolicy } from './ApiConnectionPolicy';

export interface ApiPeer {
  id: string;
  name: string;
  platform: string;
  tags: string[];
  note?: string;
}
export interface ApiBook {
  guid: string;
  name: string;
  legacy: boolean;
  shared?: boolean;
  writable?: boolean;
}
export interface AddressBookCredential {
  kind: number; // 1: personal salted hash; 2: shared password
  value: string;
}
interface PersonalHash {
  id: string; guid: string; hash: string; created: number; network: string; revision: number;
}
interface BookLookup {
  key: string; result: Promise<AddressBookCredential | undefined>;
}
interface ApiUser { name?: string; display_name?: string; }
interface SharedBookInfo { password?: string; }
interface ApiRow {
  id?: string; alias?: string; hostname?: string; platform?: string; tags?: string[];
  guid?: string; name?: string; owner?: string; rule?: number;
  hash?: string; password?: string; info?: SharedBookInfo; same_server?: boolean; note?: string;
}
interface AuthFields {
  code?: string; url?: string;
  error?: string; access_token?: string; type?: string; tfa_type?: string; secret?: string;
  user?: ApiUser;
}
interface WebFields extends AuthFields {
  authUrl?: string; auth_url?: string; authorizationUrl?: string; authorization_url?: string;
  success?: boolean; status?: string | number; message?: string; msg?: string;
}
interface WebEnvelope extends WebFields { data?: WebFields; }
interface WebOptionsEnvelope extends WebFields { data?: string[]; }
interface ApiReply extends AuthFields {
  loginOptions?: string[]; name?: string; guid?: string; total?: number;
  data?: string | ApiRow[]; peers?: ApiRow[];
}
interface LoginDevice { name: string; os: string; type: string; }
interface LoginBody {
  username?: string; password?: string; id: string; uuid: string; autoLogin: boolean;
  type: string; deviceInfo: LoginDevice; secret?: string; verificationCode?: string; tfaCode?: string;
}
interface AccountTransport { token: string; rendezvous: string; key: string; }
export interface ApiLoginOption { name: string; }
interface OidcRequest { op: string; id: string; uuid: string; deviceInfo: LoginDevice; apiDomain: string; }
interface WebProxyRequest { api: string; rendezvous: string; key: string; route: string; body: string; }
interface WebProxyReply { status: number; body: string; bytes: number; reason: string; }

export class ApiFailure extends Error {
  status: number;
  kind: string;
  retryable: boolean;
  constructor(message: string, status: number = 0, kind: string = 'other', retryable: boolean = false) {
    super(message); this.status = status; this.kind = kind; this.retryable = retryable;
  }
}

export class AccountSession {
  private static instance: RustDeskApiService | undefined = undefined;
  static getApi(): RustDeskApiService {
    if (!AccountSession.instance) AccountSession.instance = new RustDeskApiService();
    return AccountSession.instance;
  }

  static replace(previous: RustDeskApiService, next: RustDeskApiService): void {
    if (AccountSession.instance !== previous) throw new ApiFailure('请求已取消');
    AccountSession.instance = next;
  }
}

export class RustDeskApiService {
  static readonly PUBLIC_API: string = 'https://admin.rustdesk.com';
  private static readonly PUBLIC_BINDING: string = '@public';
  server: string = '';
  provider: string = 'official';
  username: string = '';
  allowHttp: boolean = false;
  challenge: string = '';
  warning: string = '';
  private token: string = '';
  private secret: string = '';
  private remember: boolean = false;
  private epoch: number = 0;
  private requests: rcp.Session[] = [];
  private proxyRequests: Set<number> = new Set<number>();
  private boundRendezvous: string = '';
  private boundKey: string = '';
  private transportReady: boolean = false;
  private transportRejected: boolean = false;
  private previousSession?: RustDeskApiService;
  private previousRevision: number = -1;
  private personalHash?: PersonalHash;
  private hashExpiry: number = -1;
  private lookup?: BookLookup;
  private bookGeneration: number = 0;
  private static readonly HASH_TTL_MS: number = 15000;
  private loginNetwork: string = '';
  private restorePromise: Promise<boolean> | undefined = undefined;
  private restoring: boolean = false;
  private oidcCode: string = '';
  private oidcDeadline: number = 0;
  private oidcOptions: string[] = [];
  private legacyOidc: boolean = false;
  private clientIdentity?: ApiClientIdentity;
  private oidcPolls: number = 0;
  private static diagnosticSequence: number = 0;

  // Only fixed event names, booleans and counters may enter this method.
  // Never pass a URL, request/response body, account name or exception message.
  private trace(event: string): void {
    try {
      if (RustDeskNapi.getOption('diagnostic-log-enabled') === '1') {
        RustDeskNapi.appendDiagnosticLog('api-account', `epoch=${this.epoch} ${event}`);
      }
    } catch (_e) { /* Diagnostics must not change authentication behavior. */ }
  }

  private operation(path: string): string {
    const route = path.split('?')[0];
    if (route.startsWith('/api/ab/peer/add/')) return 'peer_add';
    if (route.startsWith('/api/ab/peer/update/')) return 'peer_update';
    if (route.startsWith('/api/ab/peer/')) return 'peer_delete';
    switch (route) {
      case '/api/login': return 'login';
      case '/api/currentUser': return 'current_user';
      case '/api/login-options': return 'login_options';
      case '/api/oidc/auth': return 'web_start';
      case '/api/oidc/auth-query': return 'web_poll';
      case '/api/logout': return 'logout';
      case '/api/ab': return 'book_legacy';
      case '/api/ab/personal': return 'book_personal';
      case '/api/ab/shared/profiles': return 'book_shared';
      case '/api/ab/peers': return 'book_peers';
      default: return 'other';
    }
  }

  static defaultServer(): string {
    const configured = RustDeskNapi.getOption('api-server').trim();
    if (configured) return configured;
    const custom = RustDeskNapi.getOption('custom-rendezvous-server').trim();
    if (!custom) return RustDeskApiService.PUBLIC_API;
    // Match upstream ID port minus two; IPv6 literals must stay bracketed.
    try {
      const value = new url.URL(custom.includes('://') ? custom : `http://${custom}`);
      const port = value.port ? Number(value.port) - 2 : 21114;
      if (port < 1 || port > 65535) return '';
      return `http://${value.hostname}:${port}`;
    } catch (_e) { return ''; }
  }

  static isPublicServer(value: string): boolean {
    try { return RustDeskApiService.normalizeServer(value, false) === RustDeskApiService.PUBLIC_API; }
    catch (_e) { return false; }
  }

  static defaultCustomServer(provider: string): string {
    const saved = RustDeskNapi.getOption(provider === 'thirdParty' ? 'api-custom-third-party-server' : 'api-custom-pro-server').trim();
    if (saved && !RustDeskApiService.isPublicServer(saved)) return saved;
    const currentProvider = RustDeskNapi.getOption('api-account-provider') === 'thirdParty' ? 'thirdParty' : 'official';
    const current = RustDeskNapi.getOption('api-server').trim();
    if (current && currentProvider === provider && !RustDeskApiService.isPublicServer(current)) return current;
    const custom = RustDeskNapi.getOption('custom-rendezvous-server').trim();
    if (!custom) return '';
    try {
      const address = new url.URL(custom.includes('://') ? custom : `http://${custom}`);
      const port = address.port ? Number(address.port) - 2 : 21114;
      return port >= 1 && port <= 65535 ? `http://${address.hostname}:${port}` : '';
    } catch (_e) { return ''; }
  }

  private isPublicAccount(): boolean {
    return this.provider === 'official' && this.server === RustDeskApiService.PUBLIC_API &&
      RustDeskNapi.getOption('custom-rendezvous-server').trim() === '' &&
      RustDeskNapi.getOption('key').trim() === '';
  }

  private bindTransport(authorizeConnections: boolean): void {
    this.boundRendezvous = ''; this.boundKey = '';
    this.loginNetwork = ApiConnectionPolicy.network();
    if (this.isPublicAccount()) {
      this.boundRendezvous = RustDeskApiService.PUBLIC_BINDING;
    } else if (authorizeConnections) {
      if (RustDeskApiService.isPublicServer(this.server)) {
        throw new ApiFailure('官方账号不能用于自建服务器的连接认证');
      }
      this.boundRendezvous = RustDeskNapi.getOption('custom-rendezvous-server').trim();
      this.boundKey = RustDeskNapi.getOption('key').trim();
      if (!this.boundRendezvous || !this.boundKey) {
        this.trace('binding_rejected reason=missing_server_or_key');
        throw new ApiFailure('请先在服务器配置中填写自建 ID 服务器及公钥，再启用账号连接认证');
      }
    }
    this.trace(`binding_selected mode=${this.boundRendezvous === RustDeskApiService.PUBLIC_BINDING ? 'public' : this.boundRendezvous ? 'custom' : 'address_book_only'}`);
  }

  private bindingMatchesCurrentNetwork(): boolean {
    if (!this.currentApiMatches()) return false;
    if (this.boundRendezvous === RustDeskApiService.PUBLIC_BINDING) return this.isPublicAccount();
    return this.boundRendezvous.length > 0 &&
      RustDeskNapi.getOption('custom-rendezvous-server').trim() === this.boundRendezvous &&
      RustDeskNapi.getOption('key').trim() === this.boundKey;
  }

  connectionAuthorizationState(): string {
    if (!this.isLoggedIn()) return 'signed_out';
    if (!this.currentApiMatches() || (this.boundRendezvous && !this.bindingMatchesCurrentNetwork())) return 'changed';
    if (!this.boundRendezvous) return 'book_only';
    if (this.transportRejected) return 'rejected';
    return this.transportReady ? 'ready' : 'unavailable';
  }

  connectionAuthorizationHint(): string {
    if (!this.token) return '';
    if (!this.currentApiMatches() || (this.boundRendezvous.length > 0 && !this.bindingMatchesCurrentNetwork())) {
      return '登录账号与当前服务器配置不匹配，请核对 ID 服务器、公钥和 API 地址，再重新登录。';
    }
    if (!this.boundRendezvous) {
      return RustDeskNapi.getOption('custom-rendezvous-server').trim().length > 0 ?
        '已登录地址簿，但未启用连接认证。请到「设置 → API 账号」重新登录，并勾选用于当前自建 ID 服务器的连接权限认证。' : '';
    }
    if (!this.transportReady) {
      return '本机未能启用连接认证，请核对 ID 服务器和公钥，再重新验证账号。';
    }
    return '服务器未通过当前账号的连接校验，请重新登录 API 账号，或请管理员确认设备访问权限。';
  }

  private currentApiMatches(): boolean {
    try { return RustDeskApiService.normalizeServer(RustDeskApiService.defaultServer(), this.allowHttp) === this.server; }
    catch (_e) { return false; }
  }

  async prepareConnection(): Promise<void> {
    // An anonymous custom ID server does not need API session restoration.
    // A remembered session must still be checked even if the API field was cleared.
    if (RustDeskNapi.getOption('custom-rendezvous-server').trim().length > 0 &&
      RustDeskNapi.getOption('api-server').trim().length === 0 &&
      RustDeskNapi.getOption('api-session-disabled') !== '0' &&
      !this.token && !this.restorePromise && !this.restoring) {
      this.trace('prepare_skipped reason=custom_server_without_api_account');
      return;
    }
    const started = Date.now();
    this.trace(`prepare_start restore_pending=${this.restorePromise !== undefined} token_present=${this.token.length > 0}`);
    try {
      if (this.restorePromise) await this.restorePromise;
      else if (!this.isLoggedIn()) await this.restore();
      if (this.token) this.publishTransport();
      this.trace(`prepare_complete elapsed_ms=${Date.now() - started} token_present=${this.token.length > 0} binding_match=${this.bindingMatchesCurrentNetwork()} transport_ready=${this.transportReady}`);
    } catch (_e) {
      // A separate address-book-only account must not make anonymous remote
      // control depend on that API server's availability.
      if (!this.bindingMatchesCurrentNetwork()) {
        this.trace(`prepare_bypass reason=unrelated_account elapsed_ms=${Date.now() - started}`);
        return;
      }
      this.trace(`prepare_failed reason=bound_account_unavailable elapsed_ms=${Date.now() - started}`);
      throw new ApiFailure('账号登录恢复未完成，请检查网络后重试，或到设置中的 API 账号重新登录');
    }
    if (this.transportRejected && this.bindingMatchesCurrentNetwork()) {
      throw new ApiFailure(this.connectionAuthorizationHint(), 0, 'transport_rejected');
    }
  }

  static normalizeServer(value: string, allowHttp: boolean): string {
    if (value.length > 2048) throw new ApiFailure('API 地址过长');
    let parsed: url.URL;
    try { parsed = new url.URL(value.trim()); } catch (_e) { throw new ApiFailure('请输入完整 API 地址，例如 https://api.example.com'); }
    if (parsed.protocol !== 'https:' && !(allowHttp && parsed.protocol === 'http:')) {
      throw new ApiFailure('默认只允许 HTTPS；确需 HTTP 时请明确勾选风险确认');
    }
    if (!parsed.hostname || parsed.username || parsed.password || parsed.search || parsed.hash) {
      throw new ApiFailure('API 地址不能包含账号、密码、查询参数或片段');
    }
    return parsed.toString().replace(/\/+$/, '').replace(/\/api$/, '');
  }

  isLoggedIn(): boolean { return this.token.length > 0 && !this.restoring; }

  remembersLogin(): boolean { return this.remember; }

  canReverify(): boolean {
    return this.isLoggedIn() && this.currentApiMatches() && AccountSession.getApi() === this;
  }

  // A fresh authentication (including SSO / 2FA) runs in isolation. Merely
  // opening, cancelling or failing this form cannot change the live account.
  beginReverification(): RustDeskApiService {
    if (!this.canReverify()) {
      throw new ApiFailure('服务器配置已改变，请核对连接认证选项后重新登录');
    }
    const draft = new RustDeskApiService();
    draft.previousSession = this;
    draft.previousRevision = this.epoch;
    return draft;
  }

  private checkPreviousSession(): void {
    const previous = this.previousSession;
    if (previous && (AccountSession.getApi() !== previous || previous.sessionRevision() !== this.previousRevision ||
      !previous.isLoggedIn() || !previous.currentApiMatches())) {
      throw new ApiFailure('服务器配置或账号已改变，请返回首页重新连接');
    }
  }

  private clearTransport(): void {
    this.transportReady = false;
    this.transportRejected = false;
    this.invalidateBookCredentials();
    if (!this.previousSession) RustDeskNapi.setApiAccountContext('');
  }

  onNetworkChanged(): void {
    this.cancel();
    this.clearTransport();
    if (this.isLoggedIn() && this.bindingMatchesCurrentNetwork()) {
      try { this.publishTransport(); }
      catch (_error) { this.trace('transport_auth_failed reason=network_refresh'); }
    }
  }

  configure(server: string, provider: string, allowHttp: boolean): void {
    const normalized = RustDeskApiService.normalizeServer(server, allowHttp);
    this.checkPreviousSession();
    if (this.previousSession && (normalized !== this.previousSession.server || provider !== this.previousSession.provider)) {
      throw new ApiFailure('服务器配置已改变，请核对连接认证选项后重新登录');
    }
    if (provider !== 'official' && provider !== 'thirdParty') throw new ApiFailure('不支持的 API 类型');
    this.cancel();
    if (!this.previousSession) AppStorage.setOrCreate('showProConnectionNotice', false);
    this.clearTransport();
    this.boundRendezvous = ''; this.boundKey = '';
    this.server = normalized;
    this.oidcOptions = [];
    this.legacyOidc = false;
    this.clientIdentity = undefined;
    this.provider = provider;
    this.allowHttp = allowHttp;
    this.token = ''; this.username = ''; this.challenge = ''; this.secret = ''; this.warning = '';
    this.trace(`configured provider=${provider === 'official' ? 'official' : 'third_party'} endpoint=${normalized === RustDeskApiService.PUBLIC_API ? 'public' : 'custom'} https=${normalized.startsWith('https:')}`);
  }

  cancel(): void {
    if (this.requests.length > 0 || this.oidcCode || this.secret) {
      this.trace(`cancel_requested requests=${this.requests.length} web_pending=${this.oidcCode.length > 0} challenge_pending=${this.secret.length > 0}`);
    }
    this.epoch++;
    this.invalidateBookCredentials();
    // A token loaded from the vault is provisional until currentUser returns.
    // Cancelling that request must not turn it into a logged-in session.
    if (this.restoring && this.token) {
      this.token = '';
      this.clearTransport();
    }
    this.requests.forEach((session: rcp.Session) => { session.cancel(); });
    this.proxyRequests.forEach((id: number) => {
      try { RustDeskNapi.cancelOidcProxy(id); } catch (_e) { /* The epoch still rejects late results. */ }
    });
    this.proxyRequests.clear();
    this.secret = ''; this.challenge = '';
    this.oidcCode = ''; this.oidcDeadline = 0;
    if (!this.token) this.clientIdentity = undefined;
  }

  async restore(): Promise<boolean> {
    if (this.isLoggedIn()) { this.trace('restore_skip reason=already_logged_in'); return true; }
    if (this.restorePromise) { this.trace('restore_join reason=in_flight'); return this.restorePromise; }
    const started = Date.now();
    this.trace('restore_start');
    this.restoring = true;
    this.restorePromise = this.restoreStored();
    try {
      const restored = await this.restorePromise;
      this.trace(`restore_complete restored=${restored} elapsed_ms=${Date.now() - started}`);
      return restored;
    } catch (_e) {
      this.trace(`restore_failed elapsed_ms=${Date.now() - started} raw_redacted=true`);
      throw _e as Error;
    }
    finally { this.restorePromise = undefined; this.restoring = false; }
  }

  private async restoreStored(): Promise<boolean> {
    const epoch = this.epoch;
    const saved = await ApiAccountStore.load();
    if (epoch !== this.epoch) { this.trace('restore_skip reason=cancelled'); throw new ApiFailure('请求已取消'); }
    if (!saved) { this.trace('restore_skip reason=no_saved_session'); return false; }
    // A backup or manual server change must not silently restore the old account.
    const configuredServer = RustDeskApiService.defaultServer();
    if (!configuredServer || RustDeskApiService.normalizeServer(configuredServer, saved.allowHttp === true) !== saved.server) {
      this.trace('restore_skip reason=api_changed'); return false;
    }
    this.configure(saved.server, saved.provider, saved.allowHttp === true);
    const restoreEpoch = this.epoch;
    this.token = saved.token; this.username = saved.username; this.remember = true;
    this.boundRendezvous = saved.boundRendezvous || ''; this.boundKey = saved.boundKey || '';
    if (!this.boundRendezvous && this.isPublicAccount()) {
      this.boundRendezvous = RustDeskApiService.PUBLIC_BINDING;
      this.trace('restore_binding_migrated mode=public');
    }
    try {
      this.clientIdentity = this.restoreIdentity(saved);
      const user = await this.request('/api/currentUser', 'POST', JSON.stringify(this.clientIdentity));
      if (this.epoch !== restoreEpoch || !this.token) throw new ApiFailure('请求已取消');
      if (typeof user.name !== 'string' || user.name.length === 0) throw new ApiFailure('服务器返回的账号信息无效');
      this.username = user.name;
      this.publishTransport();
      // A legacy address-book session is still address-book only. Do not
      // mint a binding from a checkbox preference or rewrite its credentials.
      if (saved.connectionChoiceVersion === undefined && !this.boundRendezvous &&
        this.provider === 'official' && !RustDeskApiService.isPublicServer(this.server) &&
        this.currentApiMatches() && RustDeskNapi.getOption('custom-rendezvous-server').trim()) {
        ApiConnectionPolicy.offerNotice();
      }
      return true;
    } catch (error) {
      if (this.epoch === restoreEpoch) {
        this.token = '';
        this.clientIdentity = undefined;
        this.clearTransport();
      }
      throw error as Error;
    }
  }

  private publishTransport(): void {
    this.transportReady = false;
    this.transportRejected = false;
    RustDeskNapi.setApiAccountContext('');
    if (!this.boundRendezvous) {
      this.invalidateBookCredentials();
      this.trace('transport_auth_skipped reason=address_book_only'); return;
    }
    if (this.boundRendezvous === RustDeskApiService.PUBLIC_BINDING) {
      if (!this.isPublicAccount() || !this.currentApiMatches()) {
        this.invalidateBookCredentials();
        this.warning = '服务器配置已改变，官方账号认证未启用';
        this.trace('transport_auth_skipped mode=public reason=network_changed');
        return;
      }
      const context: AccountTransport = { token: this.token, rendezvous: this.boundRendezvous, key: '' };
      if (RustDeskNapi.setApiAccountContext(JSON.stringify(context)) !== 0) {
        this.transportRejected = true;
        this.invalidateBookCredentials();
        this.trace('transport_auth_failed mode=public reason=native_rejected');
        throw new ApiFailure('官方账号认证上下文设置失败，请重新登录');
      }
      this.transportReady = true;
      this.warning = '';
      this.trace('transport_auth_ready mode=public');
      return;
    }
    if (RustDeskNapi.getOption('custom-rendezvous-server').trim() !== this.boundRendezvous ||
      RustDeskNapi.getOption('key').trim() !== this.boundKey || !this.currentApiMatches()) {
      this.invalidateBookCredentials();
      this.warning = '服务器配置已改变，账号连接认证未启用；请在新网络下重新登录绑定';
      this.trace('transport_auth_skipped mode=custom reason=network_changed');
      return;
    }
    const context: AccountTransport = { token: this.token, rendezvous: this.boundRendezvous, key: this.boundKey };
    if (RustDeskNapi.setApiAccountContext(JSON.stringify(context)) !== 0) {
      this.transportRejected = true;
      this.invalidateBookCredentials();
      this.warning = this.connectionAuthorizationHint();
      this.trace('transport_auth_failed mode=custom reason=native_rejected');
    } else {
      this.transportReady = true;
      this.warning = '';
      this.trace('transport_auth_ready mode=custom');
    }
  }

  private validIdentity(value: ApiClientIdentity): boolean {
    if (!value || typeof value.id !== 'string' || !/^[1-9]\d{5,9}$/.test(value.id) ||
      typeof value.uuid !== 'string' || !/^[A-Za-z0-9+/]{43}=$/.test(value.uuid)) return false;
    const codec = new util.Base64Helper();
    const bytes = codec.decodeSync(value.uuid);
    return bytes.length === 32 && bytes.some((b: number) => b !== 0) && codec.encodeToStringSync(bytes) === value.uuid;
  }

  private identityFailure(): ApiFailure {
    this.trace('client_identity_failed raw_redacted=true');
    return new ApiFailure('登录设备标识不可用，请检查本机存储后重新登录', 0, 'device_identity');
  }

  private restoreIdentity(saved: ApiSession): ApiClientIdentity {
    if (saved.clientIdentity !== undefined) {
      if (!this.validIdentity(saved.clientIdentity)) throw this.identityFailure();
      this.trace('client_identity source=session format=base64');
      return { id: saved.clientIdentity.id, uuid: saved.clientIdentity.uuid };
    }
    // Do not re-bind an old token to a newly generated ID, even after a failed new login.
    const id = RustDeskNapi.getOption('client-id');
    const uuid = RustDeskNapi.getOption('api-client-uuid');
    if (!id || !uuid || id.length > 128 || uuid.length > 128 || /[\x00-\x1f\x7f]/.test(id + uuid)) {
      throw this.identityFailure();
    }
    this.trace('client_identity source=session format=legacy');
    return { id: id, uuid: uuid };
  }

  private newIdentity(): ApiClientIdentity {
    let id = RustDeskNapi.getOption('client-id');
    if (!/^[1-9]\d{5,9}$/.test(id)) {
      // Same range as the RustDesk mobile auto-ID. Independent of the UUID.
      const random = util.generateRandomBinaryUUID(false);
      const n = new DataView(random.buffer, random.byteOffset, random.byteLength).getUint32(0);
      id = (1000000000 + n % 1000000000).toString();
    }
    // Harmony's RFC 4122 generator is available on all target device types.
    // This install-local tag is not a key or a substitute for authentication.
    const tag = new Uint8Array(32);
    tag.set(util.generateRandomBinaryUUID(false));
    tag.set(util.generateRandomBinaryUUID(false), 16);
    return { id: id, uuid: new util.Base64Helper().encodeToStringSync(tag) };
  }

  // SCTGDesk's legacy GitHub endpoint interprets the decoded tag as UTF-8.
  // Keep the 32-byte RustDesk wire contract and never rewrite the installation
  // identity or re-bind an existing token. This is a label, not a credential.
  private webUuid(uuid: string, op: string): string {
    if (this.provider !== 'thirdParty' || !this.legacyOidc || op.toLowerCase() !== 'github' ||
      RustDeskApiService.isPublicServer(this.server)) return uuid;
    const codec = new util.Base64Helper();
    if (codec.decodeSync(uuid).every((b: number) => b >= 32 && b <= 126)) {
      this.trace('web_identity mode=text_existing raw_redacted=true');
      return uuid;
    }
    const tag = ApiConnectionPolicy.webIdentityTag(this.server, uuid);
    if (!tag) {
      this.trace('web_identity mode=unavailable raw_redacted=true');
      throw new Error();
    }
    const encoded = codec.encodeToStringSync(util.TextEncoder.create().encodeInto(tag));
    this.trace('web_identity mode=text_derived raw_redacted=true');
    return encoded;
  }

  private beginIdentity(webOp: string = ''): ApiClientIdentity {
    // Match the mobile wire format, not a hardware identifier or the PC host's
    // private identity. Never replace the native client-id used by remote sessions.
    const option = 'api-client-identity-v2';
    try {
      const stored = RustDeskNapi.getOption(option);
      const value = stored ? JSON.parse(stored) as ApiClientIdentity : this.newIdentity();
      if (this.validIdentity(value) && (stored || RustDeskNapi.setOption(option, JSON.stringify(value)) === 0)) {
        this.clientIdentity = { id: value.id, uuid: webOp ? this.webUuid(value.uuid, webOp) : value.uuid };
        this.trace('client_identity source=' + (stored ? 'local' : 'generated') + ' id_kind=numeric format=base64');
        return this.clientIdentity;
      }
    } catch (_e) { /* Do not send an unstable identity or expose local storage errors. */ }
    throw this.identityFailure();
  }

  private loginDevice(): LoginDevice {
    return { name: RustDeskNapi.getDeviceName(), os: 'harmonyos', type: 'client' };
  }

  async login(username: string, password: string, remember: boolean, authorizeConnections: boolean = false): Promise<boolean> {
    this.trace(`login_start method=password remember=${remember} authorize_custom=${authorizeConnections}`);
    if (!username.trim() || !password) throw new ApiFailure('请输入账号和密码');
    this.cancel();
    this.token = '';
    this.clearTransport();
    this.bindTransport(authorizeConnections);
    // Keep an existing remembered session intact until the new login succeeds.
    this.remember = remember;
    this.username = username.trim();
    const identity = this.beginIdentity();
    const body: LoginBody = {
      username: this.username, password: password, id: identity.id, uuid: identity.uuid,
      autoLogin: remember, type: 'account', deviceInfo: this.loginDevice()
    };
    return this.submitLogin(body);
  }

  private async submitLogin(body: LoginBody): Promise<boolean> {
    const epoch = this.epoch;
    const reply = await this.request('/api/login', 'POST', JSON.stringify(body), false);
    if (epoch !== this.epoch) throw new ApiFailure('请求已取消', 0, 'cancelled');
    return this.acceptLogin(reply);
  }

  private checkLoginNetwork(): void {
    this.checkPreviousSession();
    if (this.loginNetwork !== ApiConnectionPolicy.network()) {
      this.cancel();
      this.trace('login_rejected reason=network_changed');
      throw new ApiFailure('服务器配置已改变，请核对连接认证选项后重新登录');
    }
  }

  async verify(code: string): Promise<boolean> {
    this.trace(`verification_start challenge=${this.challenge === 'email' ? 'email' : this.challenge === 'totp' ? 'totp' : 'none'}`);
    if (!this.secret || !/^\d{6}$/.test(code)) throw new ApiFailure('请输入 6 位验证码');
    this.checkLoginNetwork();
    const identity = this.clientIdentity;
    if (!identity) throw this.identityFailure();
    // Upstream sends email_code for both email and TOTP, with tfaCode for TOTP.
    const body: LoginBody = {
      username: this.username, id: identity.id, uuid: identity.uuid, autoLogin: this.remember,
      type: 'email_code', secret: this.secret, verificationCode: code,
      deviceInfo: this.loginDevice()
    };
    if (this.challenge !== 'email') body.tfaCode = code;
    return this.submitLogin(body);
  }

  private parseLoginOptions(raw: string): string[] {
    const invalid = new ApiFailure('网页登录选项格式不兼容，请检查 API 地址和服务器版本', 0, 'invalid_response');
    let value: string[] | WebOptionsEnvelope;
    try { value = JSON.parse(raw) as string[] | WebOptionsEnvelope; }
    catch (_e) { throw invalid; }
    if (!Array.isArray(value)) {
      if (this.provider !== 'thirdParty' || !value || typeof value !== 'object') throw invalid;
      this.checkWebStatus('login_options', value, true);
      if (!Array.isArray(value.data) || this.hasLoginResult(value) || this.webUrlFields(value).length) throw invalid;
      value = value.data;
    }
    if (value.some((item: string) => typeof item !== 'string')) throw invalid;
    return value;
  }

  async loginOptions(): Promise<ApiLoginOption[]> {
    this.trace('web_options_start');
    const epoch = this.epoch;
    const offered: string[] = [];
    this.oidcOptions = offered;
    this.legacyOidc = false;
    const reply = await this.request('/api/login-options', 'GET', undefined, false);
    if (epoch !== this.epoch || offered !== this.oidcOptions) throw new ApiFailure('请求已取消', 0, 'cancelled');
    const options = reply.loginOptions || [];
    const common = options.find((item: string) => item.startsWith('common-oidc/'));
    let names: string[];
    // Like upstream, a common list supersedes, rather than extends, legacy options.
    if (common) {
      try {
        const values = JSON.parse(common.substring('common-oidc/'.length)) as ApiLoginOption[];
        if (!Array.isArray(values)) throw new Error();
        names = values.map((value: ApiLoginOption) => value.name);
      } catch (_e) { throw new ApiFailure('网页登录选项格式不兼容', 0, 'invalid_response'); }
    } else {
      names = options.filter((item: string) => item.startsWith('oidc/')).map((item: string) => item.substring(5));
    }
    for (const name of names) {
      if (typeof name === 'string' && name.trim() && name.length <= 128 &&
        !/[\x00-\x1f\x7f-\x9f\ud800-\udfff]/u.test(name) && !this.oidcOptions.includes(name)) {
        this.oidcOptions.push(name);
        if (this.oidcOptions.length === 30) break;
      }
    }
    this.legacyOidc = !common;
    this.trace('web_options_ready count=' + this.oidcOptions.length + ' format=' + (common ? 'common' : 'legacy'));
    return this.oidcOptions.map((name: string) => { return { name: name } as ApiLoginOption; });
  }

  private webStartFailure(reason: string, message: string): ApiFailure {
    this.trace('web_start_rejected reason=' + reason + ' raw_redacted=true');
    return new ApiFailure(message, 0, 'invalid_response');
  }

  private webFieldKind(value?: string): string {
    if (value === undefined) return 'absent';
    if (value === null) return 'null';
    if (typeof value === 'number') return 'number';
    if (typeof value !== 'string') return 'other';
    return value.trim() ? 'string' : 'empty';
  }

  private webUrlFields(value: WebFields): string[] {
    const fields: string[] = [];
    if (value.url !== undefined) fields.push(value.url);
    if (value.authUrl !== undefined) fields.push(value.authUrl);
    if (value.auth_url !== undefined) fields.push(value.auth_url);
    if (value.authorizationUrl !== undefined) fields.push(value.authorizationUrl);
    if (value.authorization_url !== undefined) fields.push(value.authorization_url);
    return fields;
  }

  private webFormatFailure(): ApiFailure {
    return new ApiFailure('网页登录响应格式不兼容，请核对 API 地址和服务器版本', 0, 'invalid_response');
  }

  private webSuccessStatus(status?: string | number): boolean {
    return status === undefined || status === 0 || status === 200 || status === '0' || status === '200' ||
      status === 'ok' || status === 'success';
  }

  private webRefusal(operation: string, value: WebFields): ApiFailure {
    const message = typeof value.error === 'string' ? value.error : typeof value.msg === 'string' ? value.msg :
      typeof value.message === 'string' ? value.message : '';
    const error = this.serverFailure(operation, message);
    if (error.kind !== 'server_rejected') return error;
    return new ApiFailure('服务器拒绝了网页登录请求，请核对登录方式和 API 配置', 0, 'web_rejected');
  }

  private checkWebStatus(operation: string, value: WebFields, statusCode: boolean): void {
    if (value.error !== undefined || (value.success !== undefined && value.success !== true) ||
      !this.webSuccessStatus(value.status) || (statusCode && !this.webSuccessStatus(value.code))) {
      throw this.webRefusal(operation, value);
    }
  }

  private hasLoginResult(value: WebFields): boolean {
    return value.type !== undefined || value.access_token !== undefined || value.secret !== undefined ||
      value.tfa_type !== undefined;
  }

  private webResponse(operation: string, root: WebEnvelope, sampled: boolean): ApiReply {
    const start = operation === 'web_start';
    const wrapped = root.data !== undefined && root.data !== null;
    const nested = wrapped && typeof root.data === 'object' && !Array.isArray(root.data);
    const payload: WebFields = nested && root.data ? root.data : root;
    const urls = this.webUrlFields(payload);
    const message = payload.msg !== undefined || payload.message !== undefined ||
      root.msg !== undefined || root.message !== undefined;
    if (sampled) {
      this.trace('web_response op=' + operation + ' shape=' + (nested ? 'data' : wrapped ? 'other' : 'flat') +
        ' code_kind=' + this.webFieldKind(payload.code) + ' url_kind=' + this.webFieldKind(urls[0]) +
        ' url_field=' + (urls.length > 1 ? 'multiple' : payload.url !== undefined ? 'standard' :
          urls.length > 0 ? 'alternate' : 'none') + ' has_message=' + message +
        ' has_error=' + (root.error !== undefined || payload.error !== undefined) + ' raw_redacted=true');
    }
    // Never combine a polling code from one level with a URL or token from another.
    if (wrapped) {
      this.checkWebStatus(operation, root, true);
      if (this.provider !== 'thirdParty' || !nested || this.webUrlFields(root).length || this.hasLoginResult(root)) {
        throw this.webFormatFailure();
      }
    }
    if (!start && typeof payload.error === 'string' && payload.error.includes('No authed oidc is found') &&
      !this.hasLoginResult(payload) && !urls.length) return {};
    this.checkWebStatus(operation, payload, !start);
    if (start) {
      if (urls.length > 1 || (urls.length && payload.url === undefined && this.provider !== 'thirdParty') ||
        this.hasLoginResult(payload)) throw this.webFormatFailure();
      // Some gateways use a numeric business status in "code" alongside a
      // message, not the opaque string required by auth-query.
      if ((payload.msg !== undefined || payload.message !== undefined) &&
        (typeof payload.code === 'number' || (typeof payload.code === 'string' && /^[+-]?\d{1,6}$/.test(payload.code)))) {
        if (!this.webSuccessStatus(payload.code)) throw this.webRefusal(operation, payload);
        throw this.webFormatFailure();
      }
      if (!urls.length && (message || typeof payload.code === 'number')) throw this.webRefusal(operation, payload);
      return { code: payload.code, url: urls[0] };
    }
    // The official AuthBody can contain unused 2FA fields. Extra wrappers,
    // however, must not present conflicting challenge and credential results.
    if (urls.length || (!payload.type && this.hasLoginResult(payload)) ||
      (wrapped && payload.type === 'access_token' && payload.secret)) throw this.webFormatFailure();
    if (!payload.type && (payload.msg !== undefined || payload.message !== undefined)) {
      throw this.webRefusal(operation, payload);
    }
    return { type: payload.type, access_token: payload.access_token, user: payload.user, secret: payload.secret,
      tfa_type: payload.tfa_type };
  }

  private webLoginAddress(value: string | undefined): string {
    const invalid = '服务器返回的网页登录地址格式无效，请检查第三方登录配置';
    const unsafe = '网页登录仅允许安全 HTTPS 地址，请检查服务器的第三方登录配置';
    if (value === undefined || value === null || (typeof value === 'string' && !value.trim())) {
      throw this.webStartFailure('missing_url', '服务器未提供网页登录地址，请稍后重试或联系管理员检查 API 兼容性');
    }
    // With the Unicode flag a valid surrogate pair counts as one scalar. Reject
    // lone halves rather than silently replacing characters in a signed URL.
    if (typeof value !== 'string' || value.length > 8192 || /^[?#]/.test(value) ||
      /[\ud800-\udfff]/u.test(value) || /%(?![0-9a-f]{2})/i.test(value)) {
      throw this.webStartFailure('invalid_url', invalid);
    }
    // Validate the reference before parsing: URL parsers can silently strip controls,
    // treat backslashes as slashes, or reinterpret a network-path reference as a new host.
    const absolute = /^https:\/\//i.test(value);
    const path = value.split(/[?#]/, 1)[0];
    if (/[\s\\\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]|%(?:[01][0-9a-f]|7f)/i.test(value) ||
      value.startsWith('//') || (!absolute && (/^[^/]*:/.test(path) || /^%2f/i.test(path))) ||
      (absolute && !/^https:\/\/[^/?#@%]+(?:[/?#]|$)/i.test(value)) || /%5c/i.test(path)) {
      throw this.webStartFailure('unsafe_url', unsafe);
    }

    // The API endpoint may be mounted under a prefix. Treat it as a directory
    // for path references; a leading slash instead starts at the origin root.
    let base: url.URL;
    let target: url.URL;
    try {
      base = new url.URL(this.server + '/');
      target = absolute ? new url.URL(value) : new url.URL(value, base);
    } catch (_e) {
      throw this.webStartFailure('invalid_url', invalid);
    }
    if (target.protocol !== 'https:' || !target.hostname || target.username || target.password ||
      /^\/(?:\/|%2f)/i.test(target.pathname) ||
      (!absolute && (base.protocol !== 'https:' || target.hostname !== base.hostname || target.port !== base.port))) {
      throw this.webStartFailure('unsafe_url', unsafe);
    }
    const address = target.toString();
    if (address.length > 8192 || !address.startsWith('https://')) {
      throw this.webStartFailure('invalid_url', invalid);
    }
    const kind = absolute ? 'absolute' : (value.startsWith('/') ? 'root_relative' : 'path_relative');
    this.trace('web_authorization_ready timeout_ms=180000 url_kind=' + kind);
    return address;
  }

  async startWebLogin(op: string, remember: boolean, authorizeConnections: boolean): Promise<string> {
    this.trace(`login_start method=web remember=${remember} authorize_custom=${authorizeConnections}`);
    if (!this.oidcOptions.includes(op)) throw new ApiFailure('请先刷新服务器提供的网页登录方式');
    this.cancel(); this.token = ''; this.warning = '';
    this.clearTransport();
    this.bindTransport(authorizeConnections);
    this.remember = remember;
    const identity = this.beginIdentity(op);
    const body: OidcRequest = { op: op, id: identity.id, uuid: identity.uuid, deviceInfo: this.loginDevice(),
      apiDomain: this.server };
    const epoch = this.epoch;
    const reply = await this.request('/api/oidc/auth', 'POST', JSON.stringify(body), false);
    if (epoch !== this.epoch) throw new ApiFailure('请求已取消', 0, 'cancelled');
    this.checkLoginNetwork();
    if (this.provider === 'thirdParty' && reply.code === 'UUID_ERROR') {
      throw this.webStartFailure('uuid_rejected', '服务器不接受当前登录设备标识，请联系管理员核对 API 版本');
    }
    if (typeof reply.code !== 'string' || !reply.code.trim() || reply.code.length > 16384 ||
      /[\x00-\x1f\x7f-\x9f\ud800-\udfff]/u.test(reply.code)) {
      throw this.webStartFailure('invalid_code', '服务器未提供有效的网页登录确认码，请检查第三方登录配置');
    }
    const address = this.webLoginAddress(reply.url);
    this.oidcCode = reply.code; this.oidcDeadline = Date.now() + 180000;
    this.oidcPolls = 0;
    return address;
  }

  private checkWebAttempt(): void {
    if (!this.oidcCode) throw new ApiFailure('网页登录已取消，请重新开始');
    this.checkLoginNetwork();
    if (Date.now() >= this.oidcDeadline) {
      this.trace(`web_timeout polls=${this.oidcPolls}`);
      this.cancel(); throw new ApiFailure('网页登录已超时，请重试');
    }
  }

  async pollWebLogin(): Promise<boolean> {
    this.checkWebAttempt();
    const identity = this.clientIdentity;
    if (!identity) throw this.identityFailure();
    const epoch = this.epoch;
    this.oidcPolls++;
    const path = `/api/oidc/auth-query?code=${encodeURIComponent(this.oidcCode)}` +
      `&id=${encodeURIComponent(identity.id)}&uuid=${encodeURIComponent(identity.uuid)}`;
    const reply = await this.request(path, 'GET', undefined, false);
    if (epoch !== this.epoch) throw new ApiFailure('请求已取消', 0, 'cancelled');
    this.checkWebAttempt();
    if (!reply.type) {
      if (this.oidcPolls === 1 || this.oidcPolls % 15 === 0) this.trace(`web_pending polls=${this.oidcPolls}`);
      return false;
    }
    // Consume a final result once. A 2FA continuation still uses the very same identity.
    this.oidcCode = ''; this.oidcDeadline = 0;
    const accepted = await this.acceptLogin(reply);
    if (accepted) this.trace(`web_complete polls=${this.oidcPolls}`);
    return accepted;
  }

  // Only a fixed allowlist of categories and bounded numeric metadata are logged.
  recordWebLaunch(phase: string, attempt: number): void {
    const count = Math.max(1, Math.min(9999, Math.floor(attempt)));
    if (phase === 'start' || phase === 'complete') {
      this.trace('web_browser_open_' + phase + ' attempt=' + count);
    } else if (phase === 'authorization' || phase === 'browser') {
      this.trace('web_launch_failed attempt=' + count + ' phase=' + phase + ' raw_redacted=true');
    }
  }

  recordWebRetry(error: ApiFailure, attempt: number, delayMs: number): void {
    const kind = ['network', 'server_busy', 'rate_limited'].includes(error.kind) ? error.kind : 'temporary';
    const count = Math.max(1, Math.min(9999, Math.floor(attempt)));
    const delay = Math.max(0, Math.min(10000, Math.floor(delayMs)));
    this.trace(`web_retry kind=${kind} attempt=${count} delay_ms=${delay}`);
  }

  recordWebRecovery(attempt: number): void {
    this.trace(`web_retry_recovered attempts=${Math.max(1, Math.min(9999, Math.floor(attempt)))}`);
  }

  private async acceptLogin(reply: ApiReply): Promise<boolean> {
    // Also covers OIDC polling and a change while waiting for the 2FA code.
    this.checkLoginNetwork();
    const resultKind = reply.type === 'access_token' ? 'token' : reply.type === 'email_check' ? 'email_check' :
      reply.type === 'tfa_check' ? 'tfa_check' : 'unknown';
    this.trace(`login_response kind=${resultKind}`);
    if (reply.type === 'email_check' || reply.type === 'tfa_check') {
      if (typeof reply.secret !== 'string' || !reply.secret || reply.secret.length > 16384) throw new ApiFailure('二次验证响应无效');
      const tfaType: string = typeof reply.tfa_type === 'string' ? reply.tfa_type.toLowerCase() : '';
      if (tfaType && !['email', 'email_check', 'tfa_check', 'totp'].includes(tfaType)) {
        this.trace('login_rejected reason=unsupported_challenge');
        throw new ApiFailure('服务器返回了不支持的二次验证方式，请更新客户端或联系服务器管理员', 0, 'unsupported_challenge');
      }
      this.secret = reply.secret;
      this.challenge = tfaType === 'tfa_check' || tfaType === 'totp' || (!tfaType && reply.type === 'tfa_check')
        ? 'totp' : 'email';
      this.trace(`login_challenge type=${this.challenge}`);
      if (reply.user && typeof reply.user.name === 'string') this.username = reply.user.name;
      return false;
    }
    if (reply.type !== 'access_token' || typeof reply.access_token !== 'string' ||
      !reply.access_token || reply.access_token.length > 16384 || /[\r\n]/.test(reply.access_token)) {
      this.trace('login_rejected reason=invalid_token_response');
      throw new ApiFailure('服务器未返回兼容的登录令牌，请检查 API 版本和登录策略，或重新选择网页登录方式');
    }
    this.token = reply.access_token; this.secret = ''; this.challenge = '';
    if (reply.user && typeof reply.user.name === 'string') this.username = reply.user.name;
    const previousSession = this.previousSession;
    if (previousSession) {
      try {
        this.publishTransport();
        if (this.boundRendezvous && !this.transportReady) throw new ApiFailure(this.connectionAuthorizationHint());
      } catch (error) {
        this.token = '';
        previousSession.publishTransport();
        throw error as Error;
      }
      AccountSession.replace(previousSession, this);
      previousSession.cancel();
      previousSession.token = '';
      previousSession.transportReady = false;
      this.epoch = previousSession.sessionRevision() + 1;
      this.previousSession = undefined;
    }
    AppStorage.setOrCreate('showProConnectionNotice', false);
    // Preserve the custom API independently before a successful public login
    // changes the active account endpoint. Never change ID/relay/key options.
    const previous = RustDeskNapi.getOption('api-server').trim();
    if (previous && !RustDeskApiService.isPublicServer(previous)) {
      const previousProvider = RustDeskNapi.getOption('api-account-provider');
      RustDeskNapi.setOption(previousProvider === 'thirdParty' ? 'api-custom-third-party-server' : 'api-custom-pro-server', previous);
    }
    if (!RustDeskApiService.isPublicServer(this.server)) {
      RustDeskNapi.setOption(this.provider === 'thirdParty' ? 'api-custom-third-party-server' : 'api-custom-pro-server', this.server);
    }
    RustDeskNapi.setOption('api-server', this.server);
    RustDeskNapi.setOption('api-account-provider', this.provider);
    if (!previousSession) this.publishTransport();
    if (this.provider === 'official' && !this.warning && this.currentApiMatches()) {
      const scope = ApiConnectionPolicy.proScope(this.server, this.allowHttp);
      if (scope && !ApiConnectionPolicy.remember(scope, this.boundRendezvous.length > 0)) {
        this.warning = '未能保存连接认证偏好，请在下次登录时核对';
      }
    }
    if (this.remember) {
      const saved: ApiSession = { server: this.server, provider: this.provider, token: this.token,
        username: this.username, allowHttp: this.allowHttp, boundRendezvous: this.boundRendezvous, boundKey: this.boundKey,
        connectionChoiceVersion: 1, clientIdentity: this.clientIdentity };
      try { await ApiAccountStore.save(saved); this.trace('credential_save_complete'); }
      catch (_e) { this.trace('credential_save_failed raw_redacted=true'); this.warning = '已登录，但安全存储失败；退出应用后需要重新登录'; }
    } else {
      // On a successful non-remembered login, do not restore an older session
      // after restart. A failed or cancelled attempt does not remove it.
      try { await ApiAccountStore.clear(); this.trace('credential_clear_complete reason=login_not_remembered'); }
      catch (_e) {
        this.trace('credential_clear_failed reason=login_not_remembered raw_redacted=true');
        this.warning = '已登录，但未能清除旧的本机登录信息，请退出账号后重试';
      }
    }
    this.trace(`login_complete remember=${this.remember} warning_present=${this.warning.length > 0}`);
    return true;
  }

  async logout(): Promise<void> {
    this.trace('logout_start');
    try {
      if (this.token && this.clientIdentity) await this.request('/api/logout', 'POST', JSON.stringify(this.clientIdentity));
    }
    catch (_e) { this.warning = '本机已退出；服务器注销未确认，可在服务端撤销会话'; }
    finally {
      this.cancel(); this.token = ''; this.clientIdentity = undefined; this.username = ''; this.remember = false;
      AppStorage.setOrCreate('showProConnectionNotice', false);
      this.clearTransport();
      await ApiAccountStore.clear();
      this.trace('logout_complete credential_disabled=true');
    }
  }

  async books(): Promise<ApiBook[]> {
    this.invalidateBookCredentials();
    return this.listBooks(await this.personalBook());
  }

  private async personalBook(): Promise<ApiBook> {
    let personal: ApiReply = {};
    try { personal = await this.request('/api/ab/personal', 'POST'); }
    catch (error) { if (!(error instanceof ApiFailure) || error.status !== 404) throw error as Error; }
    if (typeof personal.guid === 'string' && personal.guid.length > 0) {
      return { guid: personal.guid, name: '个人地址簿', legacy: false, writable: true, shared: false };
    }
    return { guid: '', name: '个人地址簿（旧版）', legacy: true, writable: true, shared: false };
  }

  private async listBooks(personal: ApiBook, onShared?: (row: ApiRow) => void): Promise<ApiBook[]> {
    const books: ApiBook[] = [personal];
    const seen: string[] = books.map((book: ApiBook) => book.guid);
    for (let page = 1; page <= 20; page++) {
      let result: ApiReply;
      try { result = await this.request(`/api/ab/shared/profiles?current=${page}&pageSize=100`, 'POST'); }
      catch (error) { if (error instanceof ApiFailure && error.status === 404) break; throw error as Error; }
      if (result.data === undefined || result.data === null) break;
      if (!Array.isArray(result.data)) throw new ApiFailure('共享地址簿格式不兼容');
      let added = 0;
      for (const row of result.data) {
        if (row && row.guid !== books[0].guid) onShared?.(row);
        if (row && typeof row.guid === 'string' && row.guid && !seen.includes(row.guid)) {
          seen.push(row.guid); added++;
          books.push({ guid: row.guid, name: (typeof row.name === 'string' ? row.name : '共享地址簿').slice(0, 100), legacy: false,
            shared: true, writable: row.rule === 2 || row.rule === 3 });
        }
      }
      if (!added || result.data.length < 100 || (typeof result.total === 'number' && (result.total === 0 || page * 100 >= result.total))) break;
      if (page === 20) throw new ApiFailure('地址簿数量过多，请在服务端缩小范围');
    }
    return books;
  }

  private static validIpv4(address: string): boolean {
    const parts = address.split('.');
    return parts.length === 4 && parts.every((part: string) =>
      /^(0|[1-9][0-9]{0,2})$/.test(part) && Number(part) <= 255);
  }

  private static validIpv6(address: string): boolean {
    // Match Rust's IpAddr input, including IPv4-mapped IPv6 but not zone IDs.
    if (!address.includes(':') || !/^[0-9A-Fa-f:.]+$/.test(address)) return false;
    if (address.includes('.')) {
      const lastColon = address.lastIndexOf(':');
      if (!RustDeskApiService.validIpv4(address.slice(lastColon + 1))) return false;
      address = address.slice(0, lastColon) + ':0:0';
    }
    const halves = address.split('::');
    if (halves.length > 2) return false;
    let groups = 0;
    for (const half of halves) {
      if (!half) continue;
      const parts = half.split(':');
      if (!parts.every((part: string) => /^[0-9A-Fa-f]{1,4}$/.test(part))) return false;
      groups += parts.length;
    }
    return halves.length === 2 ? groups < 8 : groups === 8;
  }

  // Use the same ID/endpoint rules for browsing, importing and two-way sync.
  // Preserve the original spelling: it is also the server's address-book key.
  static validPeerId(id: string): boolean {
    if (!id || id.length > 64) return false;
    if (id.startsWith('[')) {
      const endpoint = /^\[([0-9A-Fa-f:.]+)\](?::([0-9]+))?$/.exec(id);
      return endpoint !== null && RustDeskApiService.validIpv6(endpoint[1]) &&
        (endpoint[2] === undefined || (Number(endpoint[2]) > 0 && Number(endpoint[2]) <= 65535));
    }
    if (id.includes(':')) {
      if (RustDeskApiService.validIpv6(id)) return true;
      const endpoint = /^([0-9.]+):([0-9]+)$/.exec(id);
      return endpoint !== null && RustDeskApiService.validIpv4(endpoint[1]) &&
        Number(endpoint[2]) > 0 && Number(endpoint[2]) <= 65535;
    }
    if (id.includes('.') && /^[0-9.]+$/.test(id)) return RustDeskApiService.validIpv4(id);
    return /^[A-Za-z0-9_.\-]+$/.test(id);
  }

  static parsePeers(rows: ApiRow[], showNotes: boolean = false): ApiPeer[] {
    const peers: ApiPeer[] = [];
    for (const row of rows) {
      if (!row || typeof row.id !== 'string' || !RustDeskApiService.validPeerId(row.id)) continue;
      if (peers.some((peer: ApiPeer) => peer.id === row.id)) continue;
      const name = typeof row.alias === 'string' && row.alias ? row.alias :
        (typeof row.hostname === 'string' ? row.hostname : row.id);
      const peer: ApiPeer = { id: row.id, name: name.slice(0, 100),
        platform: typeof row.platform === 'string' ? row.platform.slice(0, 32) : '',
        tags: Array.isArray(row.tags) ? row.tags.filter((tag: string) => typeof tag === 'string').slice(0, 20) : [] };
      if (showNotes && typeof row.note === 'string' && row.note.trim()) peer.note = row.note.slice(0, 2000);
      peers.push(peer);
    }
    return peers;
  }

  sessionRevision(): number { return this.epoch; }

  addressBookScopeCurrent(revision: number): boolean {
    return revision === this.epoch && this.transportReady && this.isLoggedIn() && this.server.startsWith('https://') &&
      this.bindingMatchesCurrentNetwork();
  }

  invalidateBookCredentials(): void {
    this.bookGeneration++;
    this.lookup = undefined;
    this.personalHash = undefined;
    if (this.hashExpiry >= 0) clearTimeout(this.hashExpiry);
    this.hashExpiry = -1;
  }

  // The home page never enumerates shared books or checks direct endpoints.
  async personalCredential(id: string): Promise<AddressBookCredential | undefined> {
    if (!/^[A-Za-z0-9_-]{1,64}$/.test(id) || !this.addressBookScopeCurrent(this.epoch)) return undefined;
    return this.addressBookCredential(undefined, id);
  }

  // Only the last personal salted hash can outlive its request. Shared
  // passwords are only shared by simultaneous requests for the same book.
  async addressBookCredential(book: ApiBook | undefined, id: string): Promise<AddressBookCredential | undefined> {
    const revision = this.epoch;
    if (!this.addressBookScopeCurrent(revision)) {
      this.invalidateBookCredentials();
      this.trace('address_book_connect phase=scope outcome=unbound_or_insecure');
      if (this.transportRejected) throw new ApiFailure(this.connectionAuthorizationHint());
      throw new ApiFailure('地址簿凭证仅用于 HTTPS 登录且已关联当前 ID 服务器的账号。自建服务器请先启用连接权限认证并登录。');
    }
    if (!/^[A-Za-z0-9_-]{1,64}$/.test(id)) {
      throw new ApiFailure('只能对经过身份验证的设备 ID 使用地址簿凭证，请手动连接此设备。');
    }
    const network = ApiConnectionPolicy.network();
    const cached = this.personalHash;
    const age = cached ? Date.now() - cached.created : -1;
    if (cached && cached.revision === revision && cached.network === network && cached.id === id &&
      age >= 0 && age < RustDeskApiService.HASH_TTL_MS && (!book ||
        (book.shared === false && book.guid === cached.guid && book.legacy === !cached.guid))) {
      this.trace('address_book_connect phase=cache outcome=personal_hit');
      return { kind: 1, value: cached.hash };
    }
    const key = JSON.stringify([revision, network, id, book?.guid, book?.legacy, book?.shared]);
    if (this.lookup?.key === key) {
      this.trace('address_book_connect phase=lookup outcome=joined');
      return this.lookup.result;
    }
    const generation = this.bookGeneration;
    const pending: BookLookup = { key: key, result: this.lookupCredential(book, id, revision, generation, network) };
    this.lookup = pending;
    try {
      return await pending.result;
    } catch (error) {
      if (generation === this.bookGeneration) this.invalidateBookCredentials();
      throw error as Error;
    } finally {
      if (this.lookup === pending) this.lookup = undefined;
    }
  }

  private async lookupCredential(book: ApiBook | undefined, id: string, revision: number,
    generation: number, network: string): Promise<AddressBookCredential | undefined> {
    const current = (): boolean => generation === this.bookGeneration && this.addressBookScopeCurrent(revision) &&
      network === ApiConnectionPolicy.network();
    const personal = await this.personalBook();
    if (!current()) throw new ApiFailure('地址簿权限或网络已改变，请刷新后重试。');
    const matchingProfiles: ApiRow[] = [];
    let selected = personal;
    if (book && (book.guid !== personal.guid || book.legacy !== personal.legacy || book.shared === true)) {
      if (book.shared === false || book.legacy || !book.guid || book.guid === personal.guid) {
        throw new ApiFailure('地址簿权限或网络已改变，请刷新后重试。');
      }
      const books = await this.listBooks(personal, (row: ApiRow) => {
        if (row.guid === book.guid) matchingProfiles.push(row);
      });
      const found = books.find((item: ApiBook) => item.shared && item.guid === book.guid);
      if (!found || matchingProfiles.length !== 1 || !current()) {
        throw new ApiFailure('地址簿权限或网络已改变，请刷新后重试。');
      }
      selected = found;
    }
    const matchingPeers: ApiRow[] = [];
    try {
      await this.readPeers(selected, true, (row: ApiRow) => {
        if (row.id === id) matchingPeers.push(row);
      });
    } catch (error) {
      // A server without either address-book API can still authenticate IDs.
      if (!book && personal.legacy && current() && error instanceof ApiFailure && error.status === 404) return undefined;
      throw error as Error;
    }
    if (!current()) {
      throw new ApiFailure('地址簿权限或网络已改变，请刷新后重试。');
    }
    if (!book && matchingPeers.length === 0) {
      this.trace('address_book_connect phase=lookup outcome=not_in_personal_book');
      return undefined;
    }
    const selectedRow = matchingPeers[0];
    if (matchingPeers.length !== 1 || !selectedRow ||
      (selectedRow.same_server !== undefined && selectedRow.same_server !== true)) {
      this.trace('address_book_connect phase=lookup outcome=peer_or_scope_changed');
      throw new ApiFailure('设备已不可用或不属于当前 ID 网络，请刷新地址簿后重试。');
    }
    const profile = matchingProfiles.length === 1 ? matchingProfiles[0] : undefined;
    const credential = RustDeskApiService.selectAddressBookCredential(selectedRow, profile);
    if (!credential && (profile ? selectedRow.password || profile.info?.password : selectedRow.hash)) {
      this.trace('address_book_connect phase=lookup outcome=malformed');
      throw new ApiFailure('这条记录没有可用的地址簿凭证，请在首页输入远端密码连接。');
    }
    if (credential && credential.kind === 1) {
      this.personalHash = { id: id, guid: selected.guid, hash: credential.value, created: Date.now(),
        revision: revision, network: network };
      if (this.hashExpiry >= 0) clearTimeout(this.hashExpiry);
      this.hashExpiry = setTimeout(() => {
        this.personalHash = undefined; this.hashExpiry = -1;
      }, RustDeskApiService.HASH_TTL_MS);
    }
    this.trace(`address_book_connect phase=lookup shared=${profile !== undefined} outcome=${credential ? 'available' : 'peer_challenge'}`);
    return credential;
  }

  private static selectAddressBookCredential(peer: ApiRow, shared?: ApiRow): AddressBookCredential | undefined {
    if (!shared) {
      return typeof peer.hash === 'string' && /^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$/.test(peer.hash)
        ? { kind: 1, value: peer.hash } : undefined;
    }
    const password = typeof peer.password === 'string' && peer.password.length > 0
      ? peer.password : shared.info?.password;
    return typeof password === 'string' && password.length > 0 && !password.includes('\u0000') &&
      util.TextEncoder.create().encodeInto(password).length < 512 ? { kind: 2, value: password } : undefined;
  }

  async peers(book: ApiBook, strict: boolean = false): Promise<ApiPeer[]> {
    this.invalidateBookCredentials();
    return this.readPeers(book, strict);
  }

  async browsePeers(book: ApiBook): Promise<ApiPeer[]> {
    this.invalidateBookCredentials();
    return this.readPeers(book, false, undefined, true);
  }

  private async readPeers(book: ApiBook, strict: boolean, onRow?: (row: ApiRow) => void,
    showNotes: boolean = false): Promise<ApiPeer[]> {
    if (book.legacy) {
      const result = await this.request('/api/ab', 'GET');
      if (result.data === undefined || result.data === null || result.data === '') {
        if (strict) throw new ApiFailure('服务器未返回明确的设备列表，已取消同步');
        return [];
      }
      if (typeof result.data !== 'string') throw new ApiFailure('旧版地址簿格式不兼容');
      let data: ApiReply;
      try { data = JSON.parse(result.data) as ApiReply; } catch (_e) { throw new ApiFailure('旧版地址簿内容无效'); }
      if (!data || data.peers === undefined || data.peers === null) {
        if (strict) throw new ApiFailure('服务器未返回明确的设备列表，已取消同步');
        return [];
      }
      if (!Array.isArray(data.peers)) throw new ApiFailure('地址簿设备列表无效');
      const parsed = RustDeskApiService.parsePeers(data.peers, showNotes);
      if (strict && parsed.length !== data.peers.length) throw new ApiFailure('设备列表含无效或重复记录，已取消同步');
      if (onRow) data.peers.forEach(onRow);
      return parsed;
    }
    const peers: ApiPeer[] = [];
    let total = -1;
    for (let page = 1; page <= 50; page++) {
      const result = await this.request(`/api/ab/peers?current=${page}&pageSize=100&ab=${encodeURIComponent(book.guid)}`, 'POST');
      if (result.data === undefined || result.data === null) throw new ApiFailure('服务器未返回完整设备列表，已取消同步');
      if (!Array.isArray(result.data)) throw new ApiFailure('地址簿设备列表无效');
      // Browsing may show a partial list from a non-standard server. Sync must
      // prove completeness before missing rows can become deletion candidates.
      const pageTotal = typeof result.total === 'number' && Number.isSafeInteger(result.total) && result.total >= 0
        ? result.total : -1;
      if (strict && ((result.total !== undefined && pageTotal < 0) ||
        (total >= 0 && pageTotal >= 0 && pageTotal !== total))) {
        throw new ApiFailure('服务器未正确分页，设备列表不完整，请升级 API 服务');
      }
      if (total < 0 && pageTotal >= 0) total = pageTotal;
      const rows = RustDeskApiService.parsePeers(result.data, showNotes);
      if (strict && rows.length !== result.data.length) throw new ApiFailure('设备列表含无效或重复记录，已取消同步');
      if (onRow) result.data.forEach(onRow);
      let added = 0;
      for (const row of rows) {
        if (!peers.some((peer: ApiPeer) => peer.id === row.id)) { peers.push(row); added++; }
      }
      if (strict && total >= 0 && peers.length > total) {
        throw new ApiFailure('服务器未正确分页，设备列表不完整，请升级 API 服务');
      }
      if (total >= 0 && peers.length >= total) break;
      if (!added) {
        if (strict && (total > peers.length || result.data.length > 0)) {
          throw new ApiFailure('服务器未正确分页，设备列表不完整，请升级 API 服务');
        }
        break;
      }
      // Without total, a short page is only a browsing hint. A sync must
      // continue to an explicit empty page (servers may cap their own page size).
      if (!strict && total < 0 && result.data.length < 100) break;
      if (page === 50) throw new ApiFailure('设备超过分页限制，请在服务端分组后重试');
    }
    return peers;
  }

  async writePeer(book: ApiBook, peer: ApiPeer, create: boolean): Promise<void> {
    this.invalidateBookCredentials();
    if (!book.writable) throw new ApiFailure('当前地址簿为只读，不能上传或修改');
    if (!RustDeskApiService.validPeerId(peer.id)) throw new ApiFailure('设备 ID 不支持地址簿同步');
    const data: ApiRow = { id: peer.id, alias: peer.name.slice(0, 100), tags: peer.tags.slice(0, 20) };
    if (book.legacy) { await this.editLegacyPeer(data, false); return; }
    const action = create ? 'add' : 'update';
    await this.request(`/api/ab/peer/${action}/${encodeURIComponent(book.guid)}`, create ? 'POST' : 'PUT', JSON.stringify(data));
  }

  async deletePeer(book: ApiBook, id: string): Promise<void> {
    this.invalidateBookCredentials();
    if (!book.writable) throw new ApiFailure('当前地址簿为只读，不能删除');
    if (book.legacy) { await this.editLegacyPeer({ id: id }, true); return; }
    await this.request(`/api/ab/peer/${encodeURIComponent(book.guid)}`, 'DELETE', JSON.stringify([id]));
  }

  private async editLegacyPeer(peer: ApiRow, remove: boolean): Promise<void> {
    // Keep fields from other clients (including their hashes) in the server document.
    // Do not create password/hash fields or copy credentials from local storage.
    const epoch = this.epoch;
    const reply = await this.request('/api/ab', 'GET');
    let document: ApiReply = { peers: [] };
    if (reply.data !== undefined && reply.data !== null && typeof reply.data !== 'string') {
      throw new ApiFailure('旧版地址簿格式不兼容，未覆盖');
    }
    if (typeof reply.data === 'string' && reply.data) {
      try { document = JSON.parse(reply.data) as ApiReply; }
      catch (_e) { throw new ApiFailure('旧版地址簿内容无效，已取消写入'); }
    }
    if (!Array.isArray(document.peers)) throw new ApiFailure('旧版地址簿格式不兼容，未覆盖');
    if (remove) document.peers = document.peers.filter((row: ApiRow) => row.id !== peer.id);
    else {
      const found = document.peers.find((row: ApiRow) => row.id === peer.id);
      if (found) { found.alias = peer.alias; found.tags = peer.tags; }
      else document.peers.push(peer);
    }
    if (epoch !== this.epoch) throw new ApiFailure('操作已取消');
    const latest = await this.request('/api/ab', 'GET');
    if (latest.data !== reply.data) throw new ApiFailure('旧版地址簿被其他客户端修改，请重新预览');
    await this.request('/api/ab', 'POST', JSON.stringify({ data: JSON.stringify(document) }));
  }

  private serverFailure(operation: string, value: string): ApiFailure {
    // Classify known errors locally; never display or log server-supplied text.
    const error = value.toLowerCase();
    if (((error.includes('verification') || error.includes('tfa') || error.includes('otp')) &&
      (error.includes('invalid') || error.includes('incorrect') || error.includes('wrong') || error.includes('expired'))) ||
      (error.includes('验证码') && (error.includes('错误') || error.includes('无效') || error.includes('过期')))) {
      return new ApiFailure('验证码不正确或已过期，请检查后重试', 0, 'verification_rejected');
    }
    if (((error.includes('password') || error.includes('credential')) &&
      (error.includes('invalid') || error.includes('incorrect') || error.includes('wrong'))) ||
      (error.includes('密码') && (error.includes('错误') || error.includes('不正确')))) {
      return new ApiFailure('账号或密码不正确，请检查后重试', 0, 'credentials_rejected');
    }
    if (error.includes('disabled') && (error.includes('account') || error.includes('user'))) {
      return new ApiFailure('账号已被禁用，请联系服务器管理员', 0, 'account_disabled');
    }
    if (error.includes('permission denied') || error.includes('forbidden') || error.includes('not authorized')) {
      return new ApiFailure('服务器拒绝了权限请求，请联系服务器管理员', 0, 'permission_denied');
    }
    return new ApiFailure(operation.startsWith('book_') || operation.startsWith('peer_')
      ? '服务器拒绝了地址簿请求，请检查账号权限和服务器策略'
      : '服务器拒绝了登录请求，请检查登录方式和服务器策略', 0, 'server_rejected');
  }

  private proxyNetworkError(code: number): boolean {
    // RCP (and earlier HTTP adapter) network failures only. Do not retry
    // certificate, TLS, cancellation, policy, decoding or arbitrary exceptions.
    if (!Number.isSafeInteger(code)) return false;
    const curl = code >= 1007900000 ? code - 1007900000 : code - 2300000;
    return [6, 7, 28, 52, 55, 56].includes(curl);
  }

  // Coarse hint only. No text, URL, header, identifier or body fragment is logged.
  private failureBodyKind(chunks: Uint8Array[]): string {
    let inspected = 0;
    for (const chunk of chunks) {
      for (let i = 0; i < chunk.length; i++) {
        if (++inspected > 128) return 'other';
        const b = chunk[i];
        if (b === 32 || b === 9 || b === 13 || b === 10) continue;
        if (b === 123 || b === 91) return 'json_like';
        if (b === 60) return 'markup_like';
        return 'other';
      }
    }
    return 'empty';
  }

  private checkProxyAttempt(operation: string, epoch: number, network: string): void {
    if (epoch !== this.epoch || network !== ApiConnectionPolicy.network()) {
      throw new ApiFailure('登录请求已取消或服务器配置已改变，请重试', 0, 'cancelled');
    }
    if (operation === 'web_poll') this.checkWebAttempt();
    else if (operation === 'web_start') this.checkLoginNetwork();
    else this.checkPreviousSession();
  }

  private async webFallback(id: number, epoch: number, network: string, path: string, content: string,
    status: number, errorCode: number, size: number): Promise<WebProxyReply | undefined> {
    const operation = this.operation(path);
    this.checkProxyAttempt(operation, epoch, network);
    const prefix = 'web_proxy id=' + id + ' op=' + operation;
    const blocked = ApiConnectionPolicy.webProxyBlock(this.server);
    const trigger = status ? 'server_5xx' : 'transport';
    this.trace(prefix + ' trigger=' + trigger + ' http=' + status + ' error_code=' + errorCode +
      ' bytes=' + size + (blocked ? ' outcome=skipped reason=' + blocked : ' outcome=start') + ' raw_redacted=true');
    if (blocked) return undefined;

    const request: WebProxyRequest = {
      api: this.server, rendezvous: RustDeskNapi.getOption('custom-rendezvous-server').trim(),
      key: RustDeskNapi.getOption('key').trim(), route: path, body: content
    };
    const started = Date.now();
    this.proxyRequests.add(id);
    let reply: WebProxyReply | undefined = undefined;
    try {
      reply = JSON.parse(await RustDeskNapi.oidcProxy(id, JSON.stringify(request))) as WebProxyReply;
    } catch (_e) { /* Preserve the HTTPS failure, never log the bridge exception. */ }
    finally { this.proxyRequests.delete(id); }
    const elapsed = ' elapsed_ms=' + (Date.now() - started);
    try { this.checkProxyAttempt(operation, epoch, network); }
    catch (error) {
      this.trace(prefix + ' outcome=cancelled' + elapsed + ' raw_redacted=true');
      throw error as Error;
    }
    if (reply && reply.reason === 'response' && Number.isInteger(reply.status) &&
      reply.status >= 200 && reply.status <= 599 && typeof reply.body === 'string' &&
      Number.isInteger(reply.bytes) && reply.bytes >= 0 && reply.bytes <= 2 * 1024 * 1024) {
      this.trace(prefix + ' outcome=response http=' + reply.status + ' bytes=' + reply.bytes + elapsed + ' raw_redacted=true');
      return reply;
    }
    const reasons: string[] = ['invalid_target', 'invalid_key', 'invalid_request', 'connect', 'identity', 'handshake',
      'timeout', 'send', 'closed', 'receive', 'invalid_response', 'unexpected_message', 'proxy_error',
      'response_limit', 'cancelled', 'internal'];
    const reason = reply && reasons.includes(reply.reason) ? reply.reason : 'bridge';
    this.trace(prefix + ' outcome=failed reason=' + reason + elapsed + ' raw_redacted=true');
    if (reason === 'cancelled') throw new ApiFailure('请求已取消', 0, 'cancelled');
    if (reason === 'identity' || reason === 'invalid_key') {
      throw new ApiFailure('无法验证 ID 服务器身份，已停止网页登录，请核对服务器公钥', 0, 'proxy_identity');
    }
    if (reason === 'response_limit') throw new ApiFailure('服务器响应超过安全大小限制', 0, 'response_limit');
    return undefined;
  }

  private async request(path: string, method: rcp.HttpMethod, content?: string, authenticated: boolean = true): Promise<ApiReply> {
    const operation = this.operation(path);
    if (authenticated && !this.token) {
      this.trace(`request_skipped op=${operation} reason=no_token`);
      throw new ApiFailure('请先登录');
    }
    const requestId = ++RustDeskApiService.diagnosticSequence;
    const started = Date.now();
    const sampled = operation !== 'web_poll' || this.oidcPolls === 1 || this.oidcPolls % 15 === 0;
    const epoch = this.epoch;
    const web = !authenticated && (operation === 'login_options' || operation === 'web_start' || operation === 'web_poll');
    const network = web ? ApiConnectionPolicy.network() : '';
    let via = this.server.startsWith('https://') ? 'https' : 'http';
    if (sampled) this.trace(`request_start id=${requestId} op=${operation} authenticated=${authenticated}`);
    const session = rcp.createSession();
    this.requests.push(session);
    const chunks: Uint8Array[] = [];
    let size = 0;
    let tooLarge = false;
    let status = 0;
    let phase = 'transport';
    let outcome = 'failed';
    let errorCode = 0;
    let failureKind = 'none';
    const headers: Record<string, string> = { 'Content-Type': 'application/json', 'Accept': 'application/json' };
    if (authenticated) headers['Authorization'] = `Bearer ${this.token}`;
    try {
      const direct = new rcp.Request(this.server + path, method, headers, content,
        undefined, undefined, {
          transfer: { autoRedirect: false, timeout: { connectMs: 10000, transferMs: 15000 } },
          tracing: { verbose: false, httpEventsHandler: { onDataReceive: (buffer: ArrayBuffer): number => {
            size += buffer.byteLength;
            if (size > 2 * 1024 * 1024) { tooLarge = true; session.cancel(); return 0; }
            chunks.push(new Uint8Array(buffer)); return buffer.byteLength;
          } } }
        });
      let proxy: WebProxyReply | undefined = undefined;
      try {
        const response = await session.fetch(direct);
        status = response.statusCode;
      } catch (error) {
        const code = (error as BusinessError)?.code;
        if (!web || epoch !== this.epoch || tooLarge || size !== 0 || !this.proxyNetworkError(code)) throw error as Error;
        proxy = await this.webFallback(requestId, epoch, network, path, content || '', 0, code, size);
        if (!proxy) throw error as Error;
      }
      phase = 'http_status';
      if (epoch !== this.epoch) throw new ApiFailure('请求已取消');
      if (tooLarge) throw new ApiFailure('服务器响应超过安全大小限制');
      // Retry a completed 5xx exactly once; never re-enter the direct request or
      // retry a rejected login, malformed HTTP 200, redirect, or a TCP reply.
      if (web && !proxy && status >= 500 && status <= 599) {
        this.trace('web_http_failure id=' + requestId + ' op=' + operation + ' http=' + status +
          ' shape=' + this.failureBodyKind(chunks) + ' raw_redacted=true');
        proxy = await this.webFallback(requestId, epoch, network, path, content || '', status, 0, size);
      }
      if (proxy) {
        this.checkProxyAttempt(operation, epoch, network);
        via = 'tcp';
        status = proxy.status;
        size = proxy.bytes;
        chunks.length = 0;
      }
      if (status >= 300 && status < 400) throw new ApiFailure('API 地址发生跳转，请填写最终地址；为保护凭据已阻止跳转', status, 'redirect_blocked');
      if (status === 401 || (status === 400 && path === '/api/currentUser')) {
        if (authenticated) {
          this.clearTransport();
          this.token = ''; this.secret = ''; this.challenge = '';
          await ApiAccountStore.clear();
          this.trace(`credential_invalidated id=${requestId} reason=unauthorized credential_disabled=true`);
        }
        if (!authenticated && operation === 'login' && this.challenge) {
          throw new ApiFailure('验证码不正确或已过期，请检查后重试', status, 'verification_rejected');
        }
        throw new ApiFailure(authenticated ? '登录已过期，请重新登录' : '服务器未通过登录验证，请检查账号或登录方式',
          status, 'unauthorized');
      }
      if (status === 408 || status >= 500) {
        throw new ApiFailure(`API 服务器暂时不可用（HTTP ${status}），请稍后重试`, status, 'server_busy', true);
      }
      if (status === 429) {
        throw new ApiFailure('登录请求过于频繁，请稍后重试', 429, 'rate_limited', true);
      }
      if (status === 403) throw new ApiFailure('服务器拒绝了访问权限，请联系管理员', 403, 'permission_denied');
      if (status === 404) throw new ApiFailure('API 接口不存在，请检查 API 地址和服务器版本', 404, 'endpoint_missing');
      if (status !== 200) throw new ApiFailure(`API 请求被拒绝（HTTP ${status}），请检查地址和账号权限`, status, 'http_rejected');
      phase = 'decode';
      let raw: string;
      if (proxy) {
        raw = proxy.body;
      } else {
        const bytes = new Uint8Array(size);
        let offset = 0;
        for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
        raw = util.TextDecoder.create('utf-8').decodeToString(bytes);
      }
      if (!raw.trim() || raw.trim() === 'null') { outcome = 'empty'; return {}; }
      phase = 'response_format';
      if (path === '/api/login-options') {
        const options = this.parseLoginOptions(raw);
        outcome = 'ok'; return { loginOptions: options };
      }
      let reply: ApiReply | WebEnvelope;
      try { reply = JSON.parse(raw) as ApiReply | WebEnvelope; }
      catch (_e) { throw new ApiFailure('服务器没有返回 JSON，请检查 API 地址是否指向网页', 0, 'invalid_response'); }
      if (!reply || typeof reply !== 'object' || Array.isArray(reply)) throw new ApiFailure('API 响应格式不兼容', 0, 'invalid_response');
      phase = 'server_result';
      if (operation === 'web_start' || operation === 'web_poll') {
        const result = this.webResponse(operation, reply as WebEnvelope, sampled);
        outcome = operation === 'web_start' ? 'received' : result.type ? 'received' : 'pending';
        return result;
      }
      if (reply.error !== undefined) throw this.serverFailure(operation, typeof reply.error === 'string' ? reply.error : '');
      outcome = 'ok';
      return reply as ApiReply;
    } catch (error) {
      if (authenticated && epoch === this.epoch && status !== 404) this.invalidateBookCredentials();
      if (error !== null && error !== undefined) {
        const code = (error as BusinessError).code;
        if (typeof code === 'number' && Number.isSafeInteger(code)) errorCode = code;
      }
      if (epoch !== this.epoch) phase = 'cancelled';
      else if (tooLarge) phase = 'response_limit';
      if (epoch !== this.epoch) { failureKind = 'cancelled'; throw new ApiFailure('请求已取消', 0, 'cancelled'); }
      if (tooLarge) { failureKind = 'response_limit'; throw new ApiFailure('服务器响应超过安全大小限制', 0, 'response_limit'); }
      if (error instanceof ApiFailure) { failureKind = error.kind; throw error; }
      failureKind = phase === 'transport' ? 'network' : 'invalid_response';
      if (phase !== 'transport') throw new ApiFailure('服务器响应格式无效，请检查 API 地址和服务器版本', 0, 'invalid_response');
      throw new ApiFailure('API 网络请求失败，请检查网络、端口和 HTTPS 证书', 0, 'network', true);
    } finally {
      // Query parameters may contain one-time codes and device identities.
      // Only the allowlisted operation label and numeric metadata are exported.
      if (sampled || outcome === 'failed') {
        this.trace(`request_end id=${requestId} request_epoch=${epoch} op=${operation} outcome=${outcome} phase=${phase} failure_kind=${failureKind} http=${status} error_code=${errorCode} elapsed_ms=${Date.now() - started} bytes=${size} via=${via} raw_redacted=true`);
      }
      this.requests = this.requests.filter((item: rcp.Session) => item !== session);
      session.close();
    }
  }
}
