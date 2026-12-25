import { translate } from '../utils/I18n'
import { ApiBook, ApiPeer, ApiFailure, ApiLoginOption, RustDeskApiService, AccountSession } from '../service/RustDeskApiService';
import { common } from '@kit.AbilityKit';
import { RemotePageRoute } from '../service/RemotePageRoute';
import { ApiAddressBookImport } from '../service/ApiAddressBookImport';
import { RustDeskNapi } from '../service/RustDeskNapi';
import { ApiConnectionPolicy } from '../service/ApiConnectionPolicy';
import { ApiAccountAction } from './ApiAccountAction';
import { ApiOAuthProviderButton } from './ApiOAuthProviderButton';
import { SettingsAction, SettingsChoice } from './SettingsControls';
import { settingsPalette } from '../theme/SettingsSkin';
import { ApiBookSync, BookSyncPlan, BookSyncChange } from '../service/ApiBookSync';
import { ConnectionService } from '../service/ConnectionService';
import { ConnectionStatus } from '../model/ConnectionModel';

@Component
struct AccountStatusRow {
  @StorageLink('uiLanguage') uiLanguage: string = 'zh-Hans';
  @StorageLink('isDarkMode') isDarkMode: boolean = false;
  @Prop title: string = '';
  @Prop value: string = '';
  @Prop tone: string = 'normal';

  build() {
    Row({ space: 12 }) {
      Text(translate(this.title, this.uiLanguage)).fontSize(13).fontColor(settingsPalette(this.isDarkMode).muted);
      Text(translate(this.value, this.uiLanguage)).fontSize(13).textAlign(TextAlign.End).layoutWeight(1)
        .fontColor(this.tone === 'ready' ? settingsPalette(this.isDarkMode).green :
          this.tone === 'warn' ? settingsPalette(this.isDarkMode).red : settingsPalette(this.isDarkMode).ink);
    }.width('100%');
  }
}

@CustomDialog
export struct ApiAccountDialog {
  verifyOnOpen: boolean = false;
  @State reverifying: boolean = false;
  @State authState: string = 'signed_out';
  @State bookState: string = 'loading';
  @StorageLink('uiLanguage') uiLanguage: string = 'zh-Hans'
  controller: CustomDialogController;
  @StorageLink('isDarkMode') isDarkMode: boolean = false;
  @State server: string = '';
  @State provider: string = 'official';
  @State loginMode: string = 'public';
  @State username: string = '';
  @State password: string = '';
  @State code: string = '';
  @State allowHttp: boolean = false;
  @State remember: boolean = false;
  @State authorizeConnections: boolean = false;
  @State busy: boolean = false;
  @State loggedIn: boolean = false;
  @State challenge: string = '';
  @State message: string = '';
  @State books: ApiBook[] = [];
  @State peers: ApiPeer[] = [];
  @State selected: string[] = [];
  @State bookIndex: number = -1;
  @State loginOptions: ApiLoginOption[] = [];
  @State loginOptionsState: string = 'idle';
  @State webWaiting: boolean = false;
  @State syncPlan: BookSyncPlan | undefined = undefined;
  @State syncDirectIp: boolean = false;
  @State preferLocal: boolean = false;
  @State editingId: string = '';
  @State editingName: string = '';
  @State editingTags: string = '';
  private webTimer: number = -1;
  private webAttempt: number = 0;
  private webRetryCount: number = 0;
  private api: RustDeskApiService = AccountSession.getApi();
  private alive: boolean = true;
  private openingAddressBookSession: boolean = false;
  private proServerDraft: string = '';
  private thirdPartyServerDraft: string = '';
  private proHttpDraft: boolean = false;
  private thirdPartyHttpDraft: boolean = false;
  private authorizationNetwork: string = '';
  private preferenceScope: string = '';

  aboutToAppear(): void {
    this.alive = true;
    this.api = AccountSession.getApi();
    this.openingAddressBookSession = false;
    this.server = RustDeskApiService.defaultServer();
    this.provider = RustDeskNapi.getOption('api-account-provider') === 'thirdParty' ? 'thirdParty' : 'official';
    this.proServerDraft = RustDeskApiService.defaultCustomServer('official');
    this.thirdPartyServerDraft = RustDeskApiService.defaultCustomServer('thirdParty');
    this.loginMode = this.provider === 'thirdParty' ? 'thirdParty' :
      RustDeskApiService.isPublicServer(this.server) ? 'public' : 'pro';
    this.initialize();
  }
  aboutToDisappear(): void {
    this.alive = false;
    this.password = ''; this.code = '';
    // Closing after a successful handoff must not invalidate the account
    // revision that protects reconnects for the active session.
    if (!this.openingAddressBookSession) this.stopWebLogin();
  }

  async connectAddressBookPeer(peer: ApiPeer): Promise<void> {
    const book = this.books[this.bookIndex];
    if (!book || this.busy) return;
    this.busy = true;
    this.message = '';
    try {
      const status = await ConnectionService.connect(peer.id, '', 'smooth', false,
        { lockAfterDisconnect: false, privacyMode: false, autoUnlock: false }, '', false, book);
      if (!this.alive) return;
      if (status !== ConnectionStatus.CONNECTING) {
        this.message = ConnectionService.getLastConnectionError();
        return;
      }
      AppStorage.setOrCreate<string>('connectedPeerId', peer.id);
      this.openingAddressBookSession = true;
      await RemotePageRoute.open();
      this.controller.close();
    } catch (error) {
      if (this.openingAddressBookSession) {
        this.openingAddressBookSession = false;
        ConnectionService.disconnect();
      }
      if (this.alive) {
        this.showError(error as Error);
        if (!(error instanceof ApiFailure)) this.message = '无法打开地址簿连接，请重试。';
      }
    } finally {
      if (this.alive) this.busy = false;
    }
  }

  stopWebLogin(): void {
    this.webAttempt++;
    if (this.webTimer >= 0) clearTimeout(this.webTimer);
    this.webTimer = -1; this.webWaiting = false; this.webRetryCount = 0;
    this.api.cancel();
  }

  isOfficialPublic(): boolean {
    return this.loginMode === 'public';
  }

  shouldOfferCustomAuthorization(): boolean {
    return !this.isOfficialPublic();
  }

  refreshAuthorization(requireConfirmation: boolean = false): void {
    this.authorizationNetwork = ApiConnectionPolicy.network();
    this.preferenceScope = this.loginMode === 'pro' ? ApiConnectionPolicy.proScope(this.server, this.allowHttp) : '';
    this.authorizeConnections = !requireConfirmation && ApiConnectionPolicy.preselect(this.preferenceScope);
  }

  changeAuthorization(value: boolean): void {
    // ArkUI may also report a programmatic select() update.
    if (this.busy || this.loggedIn || this.challenge || this.isOfficialPublic() || value === this.authorizeConnections) return;
    if (this.authorizationNetwork !== ApiConnectionPolicy.network()) {
      this.refreshAuthorization(true);
      this.message = '服务器配置已改变，请核对连接认证选项后重新登录';
      return;
    }
    this.authorizeConnections = value;
    if (this.preferenceScope && !ApiConnectionPolicy.remember(this.preferenceScope, value)) {
      this.message = '未能保存连接认证偏好，请在下次登录时核对';
    }
  }

  authorizationForLogin(): boolean {
    if (this.isOfficialPublic()) return false;
    if (this.authorizationNetwork !== ApiConnectionPolicy.network()) {
      this.refreshAuthorization(true);
      throw new ApiFailure('服务器配置已改变，请核对连接认证选项后重新登录');
    }
    return this.authorizeConnections;
  }

  async selectLoginMode(mode: string): Promise<void> {
    if (this.reverifying || this.busy || this.loggedIn || this.challenge || !['public', 'pro', 'thirdParty'].includes(mode)) return;
    if (this.loginMode === mode) return;
    if (this.loginMode === 'pro') { this.proServerDraft = this.server; this.proHttpDraft = this.allowHttp; }
    if (this.loginMode === 'thirdParty') { this.thirdPartyServerDraft = this.server; this.thirdPartyHttpDraft = this.allowHttp; }
    this.api.cancel();
    this.loginMode = mode; this.provider = mode === 'thirdParty' ? 'thirdParty' : 'official';
    this.server = mode === 'public' ? RustDeskApiService.PUBLIC_API : mode === 'pro' ? this.proServerDraft : this.thirdPartyServerDraft;
    this.allowHttp = mode === 'pro' ? this.proHttpDraft : mode === 'thirdParty' ? this.thirdPartyHttpDraft : false;
    this.username = ''; this.password = ''; this.code = ''; this.message = '';
    this.refreshAuthorization();
    this.resetLoginOptions();
    // Selecting a mode edits this dialog only. ID/relay/key and saved API
    // options remain unchanged until a login actually succeeds.
    if (mode === 'public') await this.loadLoginOptions();
  }

  resetLoginOptions(): void {
    this.loginOptions = []; this.loginOptionsState = 'idle';
  }

  async loadLoginOptions(): Promise<void> {
    if (this.busy || this.loggedIn || this.challenge) return;
    this.busy = true; this.message = ''; this.loginOptions = []; this.loginOptionsState = 'loading';
    try {
      this.api.configure(this.server, this.provider, this.allowHttp);
      const options = await this.api.loginOptions();
      if (this.alive) {
        this.loginOptions = options; this.loginOptionsState = 'ready';
        if (!options.length) this.message = this.isOfficialPublic() ? '暂未获取到第三方登录方式，请检查网络后刷新' :
          '服务器没有提供第三方登录方式；如果服务器支持，可使用账号密码登录';
      }
    } catch (error) { if (this.alive) this.loginOptionsState = 'failed'; this.showError(error as Error); }
    finally { if (this.alive) this.busy = false; }
  }

  async webLogin(op: string): Promise<void> {
    if (!this.alive || this.busy || this.loggedIn || this.challenge) return;
    this.busy = true; this.webWaiting = true; this.message = '正在向服务器请求登录地址…';
    this.webRetryCount = 0;
    const attempt: number = ++this.webAttempt;
    let browserPhase: boolean = false;
    try {
      const address = await this.api.startWebLogin(op, this.remember, this.authorizationForLogin());
      if (!this.alive || attempt !== this.webAttempt) return;
      browserPhase = true;
      this.message = '正在打开安全登录网页…';
      this.api.recordWebLaunch('start', attempt);
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await context.startAbility({ action: 'ohos.want.action.viewData', uri: address });
      if (!this.alive || attempt !== this.webAttempt) return;
      this.api.recordWebLaunch('complete', attempt);
      this.message = '请在浏览器完成登录后返回，正在等待确认（最多 3 分钟）';
      this.pollWebLogin(attempt);
    } catch (error) {
      if (!this.alive || attempt !== this.webAttempt) return;
      this.api.recordWebLaunch(browserPhase ? 'browser' : 'authorization', attempt);
      this.stopWebLogin(); this.busy = false;
      if (browserPhase) {
        this.showError(new ApiFailure('无法打开登录网页，请检查系统默认浏览器后重试'));
      } else {
        this.showError(error as Error);
      }
    }
  }

  async pollWebLogin(attempt: number): Promise<void> {
    if (!this.alive || attempt !== this.webAttempt) return;
    try {
      const done = await this.api.pollWebLogin();
      if (!this.alive || attempt !== this.webAttempt) return;
      if (this.webRetryCount > 0) {
        this.api.recordWebRecovery(this.webRetryCount); this.webRetryCount = 0;
        this.message = '请在浏览器完成登录后返回，正在等待确认（最多 3 分钟）';
      }
      if (done) {
        this.reverifying = false;
        this.loggedIn = true; this.username = this.api.username;
        this.webWaiting = false; this.busy = false;
        this.message = this.api.warning || '登录成功';
        await this.refreshBooks();
        return;
      }
      this.challenge = this.api.challenge;
      if (this.challenge) { this.webWaiting = false; this.busy = false; return; }
    } catch (error) {
      if (!this.alive || attempt !== this.webAttempt) return;
      if (error instanceof ApiFailure && error.retryable) {
        this.webRetryCount++;
        const delay = Math.min(8000, 1000 * Math.pow(2, Math.min(this.webRetryCount - 1, 3)));
        this.api.recordWebRetry(error, this.webRetryCount, delay);
        this.message = '登录确认遇到临时网络问题，正在重试；请检查网络和 HTTPS 证书';
        this.webTimer = setTimeout(() => { this.pollWebLogin(attempt); }, delay);
        return;
      }
      this.stopWebLogin(); this.busy = false; this.showError(error as Error);
      return;
    }
    this.webTimer = setTimeout(() => { this.pollWebLogin(attempt); }, 1000);
  }
  async initialize(): Promise<void> {
    this.busy = true;
    try {
      this.loggedIn = this.api.isLoggedIn() || await this.api.restore();
      if (!this.alive) return;
      if (this.loggedIn) {
        this.server = this.api.server; this.provider = this.api.provider;
        this.loginMode = this.provider === 'thirdParty' ? 'thirdParty' :
          RustDeskApiService.isPublicServer(this.server) ? 'public' : 'pro';
        this.username = this.api.username; this.allowHttp = this.api.allowHttp;
        this.message = this.api.warning;
        if (this.verifyOnOpen && this.loginMode === 'pro' && this.api.connectionAuthorizationState() === 'book_only') {
          this.beginReverification();
          return;
        }
        await this.fetchBooks();
      }
    } catch (error) { this.showError(error as Error); }
    finally {
      if (this.alive) {
        if (!this.loggedIn) this.refreshAuthorization();
        this.busy = false;
      }
    }
    // Only contact the well-known public API automatically. Custom endpoints
    // are queried after the user explicitly chooses to load login methods.
    if (this.alive && !this.loggedIn && !this.message && this.isOfficialPublic()) await this.loadLoginOptions();
  }
  showError(error: Error | ApiFailure): void {
    if (!this.alive) return;
    this.message = error instanceof ApiFailure ? error.message : '操作失败，请稍后重试';
    const wasLoggedIn = this.loggedIn;
    this.loggedIn = this.api.isLoggedIn();
    this.authState = this.api.connectionAuthorizationState();
    if (!this.loggedIn) {
      this.clearBookSelection();
      if (wasLoggedIn) { this.refreshAuthorization(); this.resetLoginOptions(); }
    }
  }
  clearBookSelection(): void {
    this.syncDirectIp = false;
    this.books = []; this.peers = []; this.selected = []; this.bookIndex = -1;
    this.editingId = ''; this.editingName = ''; this.editingTags = ''; this.syncPlan = undefined;
  }
  async login(): Promise<void> {
    this.busy = true; this.message = '';
    try {
      if (!this.challenge) {
        this.api.configure(this.server, this.provider, this.allowHttp);
        this.loggedIn = await this.api.login(this.username, this.password, this.remember, this.authorizationForLogin());
      } else { this.loggedIn = await this.api.verify(this.code); }
      if (!this.alive) return;
      this.challenge = this.api.challenge;
      this.message = this.api.warning;
      if (this.loggedIn) {
        this.reverifying = false;
        this.username = this.api.username;
        await this.fetchBooks();
      }
    } catch (error) { this.showError(error as Error); this.challenge = this.api.challenge; }
    finally { this.password = ''; this.code = ''; if (this.alive) this.busy = false; }
  }
  beginReverification(): void {
    if (!this.loggedIn || this.reverifying) return;
    try {
      const draft = this.api.beginReverification();
      this.remember = this.api.remembersLogin();
      this.api = draft;
      this.reverifying = true; this.loggedIn = false;
      this.clearBookSelection();
      this.password = ''; this.code = ''; this.challenge = ''; this.message = '';
      this.resetLoginOptions();
      this.refreshAuthorization();
      if (!this.busy && this.isOfficialPublic()) this.loadLoginOptions();
    } catch (error) { this.showError(error as Error); }
  }

  async fetchBooks(): Promise<void> {
    this.authState = this.api.connectionAuthorizationState();
    this.books = []; this.bookState = 'loading';
    try {
      const result = await this.api.books();
      if (this.alive) { this.books = result; this.bookState = 'listed'; }
    } catch (error) {
      if (this.alive) this.bookState = 'failed';
      throw error as Error;
    }
  }

  async logout(): Promise<void> {
    this.busy = true;
    try { await this.api.logout(); }
    catch (error) { this.showError(error as Error); return; }
    finally { if (this.alive) this.busy = false; }
    if (!this.alive) return;
    this.loggedIn = false; this.challenge = ''; this.clearBookSelection();
    this.refreshAuthorization();
    this.resetLoginOptions();
    this.message = this.api.warning || '已退出账号，本地已保存连接不受影响';
  }
  async refreshBooks(): Promise<void> {
    this.syncDirectIp = false;
    this.syncPlan = undefined; this.editingId = '';
    this.busy = true; this.peers = []; this.selected = []; this.bookIndex = -1;
    try { await this.fetchBooks(); }
    catch (error) { this.showError(error as Error); }
    finally { if (this.alive) this.busy = false; }
  }
  async loadBook(index: number): Promise<void> {
    this.syncDirectIp = false;
    this.syncPlan = undefined; this.editingId = '';
    this.busy = true; this.message = ''; this.peers = []; this.selected = []; this.bookIndex = index;
    try {
      const peers = await this.api.browsePeers(this.books[index]);
      if (this.alive) {
        this.bookState = 'listed';
        this.peers = peers; this.message = `已获取 ${peers.length} 台设备，可直接连接或勾选导入`;
      }
    } catch (error) { this.bookState = 'failed'; this.showError(error as Error); }
    finally { if (this.alive) this.busy = false; }
  }
  toggle(id: string): void {
    this.selected = this.selected.includes(id) ? this.selected.filter((item: string) => item !== id) : this.selected.concat([id]);
  }
  importPeers(): void {
    try {
      const count = ApiAddressBookImport.importSelected(this.books[this.bookIndex],
        this.peers.filter((peer: ApiPeer) => this.selected.includes(peer.id)));
      this.message = `已新增 ${count} 台设备；已有设备已跳过，未覆盖密码或修改服务器地址`;
      this.selected = [];
    } catch (error) { this.showError(error as Error); }
  }
  async previewSync(): Promise<void> {
    if (this.bookIndex < 0 || this.busy) return;
    this.busy = true; this.syncPlan = undefined;
    try {
      const plan = await ApiBookSync.preview(this.api, this.books[this.bookIndex], this.syncDirectIp);
      if (this.alive) {
        this.syncPlan = plan;
        this.message = plan.changes.length ? '请核对以下双向同步变更，再点击确认执行' :
          (plan.skipped.length ? '已跳过待确认或重复的连接，其他连接无需变更' : '本地和服务器一致，无需变更');
      }
    } catch (error) { this.showError(error as Error); }
    finally { if (this.alive) this.busy = false; }
  }
  async applySync(): Promise<void> {
    if (!this.syncPlan || this.busy || this.syncPlan.includeDirect !== this.syncDirectIp) return;
    this.busy = true;
    try {
      await ApiBookSync.apply(this.api, this.books[this.bookIndex], this.syncPlan, this.preferLocal);
      if (!this.alive) return;
      const peers = await this.api.browsePeers(this.books[this.bookIndex]);
      if (this.alive) { this.syncPlan = undefined; this.peers = peers; this.message = '双向同步完成，未同步密码'; }
    } catch (error) { this.syncPlan = undefined; this.showError(error as Error); }
    finally { if (this.alive) { this.busy = false; this.syncDirectIp = false; } }
  }
  syncLabel(kind: string): string {
    if (kind === 'upload') return '上传至服务器';
    if (kind === 'download') return '更新至本地';
    if (kind === 'deleteRemote') return '删除服务器记录';
    if (kind === 'deleteLocal') return '删除本地记录';
    return '两端冲突';
  }
  async savePeer(): Promise<void> {
    const old = this.peers.find((p: ApiPeer) => p.id === this.editingId);
    if (!old || this.busy) return;
    this.busy = true; this.syncPlan = undefined;
    try {
      await this.api.writePeer(this.books[this.bookIndex], { id: old.id, name: this.editingName.trim() || old.id,
        platform: old.platform, tags: this.editingTags.split(/[,，]/).map((s: string) => s.trim()).filter((s: string) => !!s) }, false);
      if (!this.alive) return;
      const peers = await this.api.browsePeers(this.books[this.bookIndex]);
      if (this.alive) { this.editingId = ''; this.peers = peers; this.message = '服务器设备信息已保存'; }
    } catch (error) { this.showError(error as Error); }
    finally { if (this.alive) this.busy = false; }
  }
  confirmDeletePeer(peer: ApiPeer): void {
    AlertDialog.show({ title: translate('删除地址簿设备', this.uiLanguage), message: `从服务器地址簿删除“${peer.name}”？不会删除远端设备或其文件。`,
      primaryButton: { value: translate('取消', this.uiLanguage), action: () => {} },
      secondaryButton: { value: translate('删除', this.uiLanguage), action: () => { this.deletePeer(peer); } } });
  }
  async deletePeer(peer: ApiPeer): Promise<void> {
    if (this.busy) return;
    this.busy = true; this.syncPlan = undefined;
    try {
      await this.api.deletePeer(this.books[this.bookIndex], peer.id);
      if (!this.alive) return;
      const peers = await this.api.browsePeers(this.books[this.bookIndex]);
      if (this.alive) { this.peers = peers; this.message = '已从服务器地址簿删除'; }
    } catch (error) { this.showError(error as Error); }
    finally { if (this.alive) this.busy = false; }
  }
  textColor(): ResourceColor { return settingsPalette(this.isDarkMode).ink; }
  secondaryColor(): ResourceColor { return settingsPalette(this.isDarkMode).muted; }
  bookOptions(): SettingsChoice[] {
    return this.books.map((book: ApiBook): SettingsChoice => ({ key: this.bookKey(book), label: book.name, literal: true }));
  }

  private bookKey(book: ApiBook): string { return (book.legacy ? 'personal:' : 'shared:') + book.guid; }

  private selectBook(key: string): void {
    if (this.busy) return;
    const index = this.books.findIndex((book: ApiBook) => this.bookKey(book) === key);
    if (index < 0) return;
    this.syncPlan = undefined;
    this.editingId = '';
    this.loadBook(index);
  }

  authorizationLabel(): string {
    if (this.authState === 'changed') return '服务器配置已改变';
    if (this.authState === 'rejected') return '本机未接受认证配置';
    if (this.authState === 'book_only') return '仅地址簿';
    if (this.authState === 'ready') return '已启用，连接时验证';
    return '未启用';
  }

  keyLabel(): string {
    if (this.authState === 'changed') return '请核对当前服务器和公钥';
    if (this.isOfficialPublic()) return '使用内置公钥';
    if (this.authState === 'rejected') return '请核对公钥和账号';
    return RustDeskNapi.getOption('key').trim().length > 0 ? '已填写' : '未填写';
  }

  @Builder
  accountStatusPanel() {
    Column({ space: 10 }) {
      AccountStatusRow({ title: '地址簿', value: this.bookState === 'listed' ? '已获取列表' :
        this.bookState === 'failed' ? '读取失败' : '正在获取…', tone: this.bookState === 'failed' ? 'warn' : 'normal' });
      AccountStatusRow({ title: '连接权限认证', value: this.authorizationLabel(),
        tone: this.authState === 'ready' ? 'ready' : this.authState === 'book_only' ? 'normal' : 'warn' });
      AccountStatusRow({ title: 'ID 服务器公钥', value: this.keyLabel() });
      Flex({ justifyContent: FlexAlign.End, wrap: FlexWrap.Wrap }) {
        ApiAccountAction({ label: '重新验证', isEnabled: !this.busy && this.api.canReverify(),
          onAction: () => { this.beginReverification(); } });
        ApiAccountAction({ label: '退出', tone: 'warn', isEnabled: !this.busy,
          onAction: () => { this.logout(); } }).margin({ left: 8 });
      }.width('100%');
    }.width('100%').padding(14).backgroundColor(settingsPalette(this.isDarkMode).app)
      .border({ width: 1, color: settingsPalette(this.isDarkMode).hair }).borderRadius(12);
  }

  @Builder
  thirdPartyLoginSection() {
    Column({ space: 10 }) {
      Row() {
        Column({ space: 3 }) {
          Text(translate('第三方账号登录', this.uiLanguage)).fontSize(15).fontWeight(FontWeight.Medium)
            .fontColor(this.textColor()).width('100%');
          Text(translate('将在浏览器中安全完成登录', this.uiLanguage)).fontSize(12)
            .fontColor(this.secondaryColor()).width('100%');
        }.layoutWeight(1).alignItems(HorizontalAlign.Start);
        if (this.loginOptionsState === 'ready' && this.loginOptions.length > 0) {
          ApiAccountAction({ label: '刷新', isEnabled: !this.busy, onAction: () => { this.loadLoginOptions(); } });
        }
      }.width('100%');
      if (this.loginOptionsState === 'loading') {
        Row({ space: 8 }) {
          LoadingProgress().width(20).height(20);
          Text(translate('正在获取登录方式…', this.uiLanguage)).fontSize(13).fontColor(this.secondaryColor()).layoutWeight(1);
        }.width('100%').constraintSize({ minHeight: 48 });
      } else if (this.loginOptions.length > 0) {
        ForEach(this.loginOptions, (option: ApiLoginOption) => {
          ApiOAuthProviderButton({ providerName: option.name, isEnabled: !this.busy, onAction: () => { this.webLogin(option.name); } });
        }, (option: ApiLoginOption) => option.name);
      } else {
        ApiAccountAction({ label: this.loginOptionsState === 'idle' ? '获取登录方式' : '重新获取登录方式',
          isEnabled: !this.busy, onAction: () => { this.loadLoginOptions(); } });
      }
    }.width('100%').padding(14).alignItems(HorizontalAlign.Start)
      .backgroundColor(settingsPalette(this.isDarkMode).app)
      .border({ width: 1, color: settingsPalette(this.isDarkMode).hair }).borderRadius(12);
  }

  build() {
    Column({ space: 12 }) {
      Row() {
        Text(translate('服务器账号与地址簿', this.uiLanguage)).fontSize(19).fontWeight(FontWeight.Bold).fontColor(this.textColor()).layoutWeight(1);
        ApiAccountAction({ label: this.busy ? '取消请求' : '关闭', onAction: () => {
          if (this.webWaiting) {
            this.stopWebLogin(); this.busy = false; this.message = '已取消网页登录';
          } else if (this.busy) {
            // Leave controls disabled until the cancelled HTTP call settles.
            this.api.cancel();
          } else {
            this.stopWebLogin(); this.controller.close();
          }
        } });
      }.width('100%');
      Scroll() {
        Column({ space: 12 }) {
          if (this.reverifying) {
            Text(translate('请重新登录验证。验证完成前，原账号和连接权限保持不变。', this.uiLanguage))
              .fontSize(13).fontColor(settingsPalette(this.isDarkMode).blue).width('100%');
          }
          Flex({ direction: FlexDirection.Row, wrap: FlexWrap.Wrap }) {
            ApiAccountAction({ label: '官方公共服务器', selected: this.loginMode === 'public',
              isEnabled: !this.reverifying && !this.busy && !this.loggedIn && !this.challenge,
              onAction: () => { this.selectLoginMode('public'); } }).margin({ right: 8, bottom: 4 });
            ApiAccountAction({ label: '自建 Server Pro', selected: this.loginMode === 'pro',
              isEnabled: !this.reverifying && !this.busy && !this.loggedIn && !this.challenge,
              onAction: () => { this.selectLoginMode('pro'); } }).margin({ right: 8, bottom: 4 });
            ApiAccountAction({ label: '第三方 rustdesk-api', selected: this.loginMode === 'thirdParty',
              isEnabled: !this.reverifying && !this.busy && !this.loggedIn && !this.challenge,
              onAction: () => { this.selectLoginMode('thirdParty'); } }).margin({ bottom: 4 });
          }.width('100%');
          TextInput({ text: this.server, placeholder: translate('API 地址，例如 https://api.example.com', this.uiLanguage) }).fontSize(14)
            .enabled(!this.reverifying && !this.isOfficialPublic() && !this.loggedIn && !this.busy && !this.challenge).onChange((value: string) => {
              if (this.server !== value) { this.server = value; this.resetLoginOptions(); this.refreshAuthorization(); }
            });
          if (!this.loggedIn && !this.challenge) {
            if (!this.isOfficialPublic()) {
              Row() {
                Checkbox({ name: 'allowHttp' }).select(this.allowHttp).enabled(!this.busy)
                  .onChange((value: boolean) => {
                    if (this.allowHttp !== value) { this.allowHttp = value; this.resetLoginOptions(); this.refreshAuthorization(); }
                  });
                Text(translate('允许 HTTP（账号密码和令牌可能被窃听）', this.uiLanguage)).fontSize(12).fontColor(this.secondaryColor()).layoutWeight(1);
              }.width('100%');
            }
            Row() {
              Checkbox({ name: 'rememberApi' }).select(this.remember).enabled(!this.busy)
                .onChange((value: boolean) => { this.remember = value; });
              Text(translate('记住登录（仅令牌保存在本机安全存储）', this.uiLanguage)).fontSize(12).fontColor(this.secondaryColor()).layoutWeight(1);
            }.width('100%');
            if (this.shouldOfferCustomAuthorization()) {
              Row() {
                Checkbox({ name: 'authorizeConnections' }).select(this.authorizeConnections).enabled(!this.busy)
                  .onChange((value: boolean) => { this.changeAuthorization(value); });
                Text(translate('用于当前自建 ID 服务器的连接权限认证（需公钥）', this.uiLanguage))
                  .fontSize(12).fontColor(this.secondaryColor()).layoutWeight(1);
              }.width('100%');
              if (this.authorizeConnections) {
                Text(translate('验证并加密连接后，才会向 ID 服务器发送账号令牌。远端仍可能要求输入密码。', this.uiLanguage))
                  .fontSize(12).fontColor(this.secondaryColor()).width('100%');
              } else {
                Text(translate('不勾选时，登录仅用于地址簿，不参与远控连接认证。', this.uiLanguage))
                  .fontSize(12).fontColor(this.secondaryColor()).width('100%');
              }
            }
            if (!this.isOfficialPublic()) {
              TextInput({ text: this.username, placeholder: translate('服务器账号，不是远端设备 ID', this.uiLanguage) }).enabled(!this.busy)
                .onChange((value: string) => { this.username = value; }).maxLength(128);
              TextInput({ text: this.password, placeholder: translate('账号密码', this.uiLanguage) }).type(InputType.Password).enabled(!this.busy)
                .onChange((value: string) => { this.password = value; }).maxLength(256);
              ApiAccountAction({ label: '登录', selected: true, isEnabled: !this.busy, onAction: () => { this.login(); } });
            } else {
              Text(translate('官方公共服务器请使用第三方账号登录', this.uiLanguage))
                .fontSize(13).fontColor(this.secondaryColor()).width('100%');
            }
            this.thirdPartyLoginSection();
            Text(translate(this.isOfficialPublic() ?
              '官方账号登录不会修改当前自建 ID/中继服务器配置；账号登录与远控网络选择相互独立。' :
              '自建 API 地址需由服务器提供；自动推算的地址不代表已部署账号服务。账号密码不是远端设备密码。', this.uiLanguage))
              .fontSize(12).fontColor(this.secondaryColor());
          } else if (!this.loggedIn) {
            Text(translate(this.challenge === 'email' ? '请输入邮箱验证码' : '请输入身份验证器验证码', this.uiLanguage))
              .fontSize(14).fontColor(this.textColor());
            TextInput({ text: this.code, placeholder: translate('6 位验证码', this.uiLanguage) }).maxLength(6).type(InputType.Number)
              .id('apiAccountTwoFactorInput').defaultFocus(true).enterKeyType(EnterKeyType.Done)
              .enabled(!this.busy)
              .onFocus(() => { RustDeskNapi.appendDiagnosticLog('input-2fa', 'api_local_input_focus'); })
              .onChange((value: string) => { this.code = value.replace(/[^0-9]/g, '').slice(0, 6); })
              .onSubmit(() => { if (!this.busy && /^\d{6}$/.test(this.code)) this.login(); });
            Row({ space: 8 }) {
              ApiAccountAction({ label: '验证', selected: true, isEnabled: !this.busy, onAction: () => { this.login(); } });
              ApiAccountAction({ label: '重新登录', isEnabled: !this.busy, onAction: () => { this.api.cancel(); this.challenge = ''; this.code = ''; } });
            }
          } else {
            Row({ space: 8 }) {
              Text(translate(`已登录：${this.username}`, this.uiLanguage)).fontSize(14).fontColor(this.textColor()).layoutWeight(1);
              ApiAccountAction({ label: '刷新', isEnabled: !this.busy, onAction: () => { this.refreshBooks(); } });
            }.width('100%');
            this.accountStatusPanel();
            SettingsAction({
              label: this.books[this.bookIndex]?.name ?? translate('选择个人或共享地址簿', this.uiLanguage),
              items: this.bookOptions(), selected: this.books[this.bookIndex] ? this.bookKey(this.books[this.bookIndex]) : '',
              isEnabled: !this.busy && this.books.length > 0, trailing: 'down', maxWidth: 224,
              onSelect: (key: string) => { this.selectBook(key); }
            }).alignSelf(ItemAlign.Start);
            if (this.bookIndex >= 0) {
              Text(translate('默认仅同步当前网络的设备 ID、备注和标签。待确认、重复记录、密码及密钥不参与同步。请核对变更后再确认。', this.uiLanguage))
                .fontSize(12).fontColor(this.secondaryColor());
              Row() {
                Checkbox().select(this.syncDirectIp).enabled(!this.busy).onChange((v: boolean) => {
                  if (v !== this.syncDirectIp) {
                    this.syncDirectIp = v;
                    this.syncPlan = undefined;
                    this.message = '';
                  }
                });
                Text(translate('本次同时同步 IP 直连地址与备注', this.uiLanguage)).fontSize(12).fontColor(this.textColor()).layoutWeight(1);
              }
              ApiAccountAction({ label: '预览双向同步', isEnabled: !this.busy, onAction: () => { this.previewSync(); } });
            }
            if (this.syncPlan) {
              if (this.syncPlan.skipped.length > 0) {
                Text(translate('已跳过待确认或重复的连接', this.uiLanguage)).fontSize(12).fontColor(this.secondaryColor());
              }
              ForEach(this.syncPlan.changes, (change: BookSyncChange) => {
                Text(`${translate(this.syncLabel(change.kind), this.uiLanguage)}：${change.name} (${change.id})`).fontSize(13).fontColor(this.textColor()).width('100%');
              }, (change: BookSyncChange) => change.id);
              Row() {
                Checkbox().select(this.preferLocal).enabled(!this.busy).onChange((v: boolean) => { this.preferLocal = v; });
                Text(translate('冲突时使用本地版本（不选则使用服务器版本）', this.uiLanguage)).fontSize(12).fontColor(this.textColor()).layoutWeight(1);
              }
              ApiAccountAction({ label: '确认执行上述变更（含删除）', tone: 'danger',
                isEnabled: !this.busy && this.syncPlan.changes.length > 0,
                onAction: () => { this.applySync(); } });
              ApiAccountAction({ label: '取消同步', isEnabled: !this.busy,
                onAction: () => { this.syncPlan = undefined; this.syncDirectIp = false; this.message = ''; } });
            }
            if (this.editingId) {
              TextInput({ text: this.editingName, placeholder: translate('设备名称', this.uiLanguage) }).maxLength(100).onChange((v: string) => { this.editingName = v; });
              TextInput({ text: this.editingTags, placeholder: translate('标签，用逗号分隔', this.uiLanguage) }).maxLength(400).onChange((v: string) => { this.editingTags = v; });
              Row({ space: 8 }) {
                ApiAccountAction({ label: '保存到服务器', isEnabled: !this.busy, onAction: () => { this.savePeer(); } });
                ApiAccountAction({ label: '取消修改', isEnabled: !this.busy, onAction: () => { this.editingId = ''; } });
              }
            }
            if (this.peers.length > 0) {
              Row({ space: 8 }) {
                ApiAccountAction({ label: this.selected.length === this.peers.length ? '取消全选' : '全选', isEnabled: !this.busy, onAction: () => {
                  this.selected = this.selected.length === this.peers.length ? [] : this.peers.map((peer: ApiPeer) => peer.id);
                } });
                ApiAccountAction({ label: `导入已选 (${this.selected.length})`, selected: true,
                  isEnabled: !this.busy && this.selected.length > 0, onAction: () => { this.importPeers(); } });
              }.width('100%');
              ForEach(this.peers, (peer: ApiPeer) => {
                Row({ space: 8 }) {
                  // The framework also fires onChange for state-driven select()
                  // changes. Only toggle on a real user click (callback value
                  // disagrees with the selection set); otherwise "select all"
                  // would oscillate forever against toggle()'s unconditional flip.
                  Checkbox({ name: peer.id }).select(this.selected.includes(peer.id)).onChange((value: boolean) => {
                    if (value !== this.selected.includes(peer.id)) this.toggle(peer.id);
                  });
                  Column({ space: 3 }) {
                    Text(peer.name).fontSize(15).fontColor(this.textColor()).width('100%').wordBreak(WordBreak.BREAK_WORD);
                    Text(translate(`${peer.id} · ${peer.platform || '设备'}${peer.tags.length > 0 ? ' · ' + peer.tags.join(' / ') : ''}`, this.uiLanguage))
                      .fontSize(12).fontColor(this.secondaryColor()).width('100%');
                    if (peer.note) {
                      Text(peer.note).fontSize(12).fontColor(this.secondaryColor()).width('100%');
                    }
                  }.layoutWeight(1);
                  ApiAccountAction({ label: '连接', isEnabled: !this.busy,
                    onAction: () => { this.connectAddressBookPeer(peer); } });
                  if (this.books[this.bookIndex]?.writable) {
                    SettingsAction({
                      icon: 'dots', tone: 'quiet', accessibleLabel: translate('更多操作', this.uiLanguage),
                      isEnabled: !this.busy,
                      items: [
                        { key: 'edit', label: '修改名称 / 标签', icon: 'edit' },
                        { key: 'delete', label: '删除服务器记录', icon: 'trash', tone: 'warn' }
                      ],
                      onSelect: (key: string) => {
                        if (this.busy || !this.books[this.bookIndex]?.writable) return;
                        if (key === 'edit') {
                          this.editingId = peer.id; this.editingName = peer.name; this.editingTags = peer.tags.join(', ');
                        } else if (key === 'delete') {
                          this.confirmDeletePeer(peer);
                        }
                      }
                    });
                  }
                }.width('100%').padding(9).backgroundColor(settingsPalette(this.isDarkMode).app)
                  .border({ width: 1, color: settingsPalette(this.isDarkMode).hair }).borderRadius(11);
              }, (peer: ApiPeer) => peer.id);
            }
          }
          if (this.busy && !this.webWaiting && this.loginOptionsState !== 'loading') {
            Text(translate('正在请求服务器…', this.uiLanguage)).fontSize(13).fontColor(this.secondaryColor());
          }
          if (this.message) { Text(translate(this.message, this.uiLanguage)).fontSize(13).fontColor(this.textColor()).width('100%'); }
          Text(translate('从地址簿点「连接」可使用该记录的凭证。导入到本地只保存设备信息，不导入密码或密码哈希；也不会自动上传本地密码。', this.uiLanguage))
            .fontSize(12).fontColor(this.secondaryColor()).width('100%');
        }.width('100%');
      }.width('100%').layoutWeight(1).scrollBar(BarState.Auto);
    }.padding(16).width('94%').constraintSize({ maxWidth: 585, maxHeight: '86%' })
      .backgroundColor(settingsPalette(this.isDarkMode).surface)
      .border({ width: 1, color: settingsPalette(this.isDarkMode).line, radius: 16 });
  }
}
