import { url, util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { RustDeskNapi } from './RustDeskNapi';

// These local preferences only preselect a visible checkbox. They are not
// credentials and must never authorize an existing session or a connection.
const CHOICES: string = 'api-pro-connection-choices-v1';
const NOTICE: string = 'api-pro-connection-notice-v1';
const LIMIT: number = 16;

export class ApiConnectionPolicy {
  // Compare the exact configuration again at submit, including manual grants.
  // This snapshot stays in memory and is never logged or written to settings.
  static network(): string {
    return JSON.stringify(['api-server', 'custom-rendezvous-server', 'key'].map((name: string) =>
      RustDeskNapi.getOption(name).trim()));
  }

  private static validKey(key: string): boolean {
    // Same canonical 32-byte standard Base64 format as get_rs_pk. Actual
    // ownership of this key is verified by the native encrypted handshake.
    if (!/^[A-Za-z0-9+/]{43}=$/.test(key)) return false;
    const codec = new util.Base64Helper();
    const bytes = codec.decodeSync(key);
    return bytes.length === 32 && bytes.some((b: number) => b !== 0) && codec.encodeToStringSync(bytes) === key;
  }

  // An ID server proxies a path, not an arbitrary HTTPS URL. A separate host
  // must not receive the login code merely because it appears in Settings.
  static webProxyBlock(api: string): string {
    try {
      if (!api.startsWith('https://')) return 'not_https';
      const parsed = new url.URL(api);
      const host = parsed.hostname.toLowerCase();
      if (host === 'rustdesk.com' || host.endsWith('.rustdesk.com')) return 'public';
      if (!host || host.endsWith('.') || parsed.port === '0' ||
        !/^\/[a-zA-Z0-9_./~-]*$/.test(parsed.pathname) || parsed.pathname.includes('//')) return 'invalid_target';
      const server = RustDeskNapi.getOption('custom-rendezvous-server').trim();
      if (!server) return 'no_id_server';
      if (RustDeskNapi.getOption('allow-websocket') === 'Y' || /^wss?:\/\//i.test(server)) return 'websocket';
      if (server.length > 260 || !/^(?:[a-zA-Z0-9.-]+|\[[0-9A-Fa-f:]+\])(?::[0-9]{1,5})?$/.test(server)) {
        return 'invalid_target';
      }
      const id = new url.URL('https://' + server);
      if (id.port === '0' || id.hostname.toLowerCase() !== server.replace(/:\d+$/, '').toLowerCase()) return 'invalid_target';
      if (host !== id.hostname.toLowerCase()) return 'different_host';
      if (!ApiConnectionPolicy.validKey(RustDeskNapi.getOption('key').trim())) return 'invalid_key';
      return '';
    } catch (_e) { return 'invalid_target'; }
  }

  // Scope this compatibility label to the normalized API, not to a login or
  // to the ID server. It grants no trust and never contains a hardware ID.
  static webIdentityTag(api: string, uuid: string): string {
    try {
      if (canIUse('SystemCapability.Security.CryptoFramework.MessageDigest')) {
        const md = cryptoFramework.createMd('SHA256');
        const scope = JSON.stringify(['oidc-text-v1', api, uuid]);
        md.updateSync({ data: new util.TextEncoder().encodeInto(scope) });
        const bytes = md.digestSync().data;
        if (bytes.length !== 32) return '';
        let tag = '';
        for (let i = 0; i < 16; i++) tag += bytes[i].toString(16).padStart(2, '0');
        return tag;
      }
    } catch (_e) { /* Do not replace an unavailable tag with an ephemeral one. */ }
    return '';
  }

  private static endpoint(value: string): string {
    if (value.length > 2048 ||
      !/^https:\/\/(?:[a-zA-Z0-9.-]+|\[[a-fA-F0-9:]+\])(?::[0-9]{1,5})?(?:\/api)?\/?$/.test(value)) return '';
    const parsed = new url.URL(value);
    const host = value.slice(8).split('/')[0].replace(/:\d+$/, '').toLowerCase();
    if (!host || parsed.hostname.toLowerCase() !== host || host === 'admin.rustdesk.com' || parsed.port === '0') return '';
    if (!host.startsWith('[') && host.split('.').some((part: string) =>
      !part || part.length > 63 || part.startsWith('-') || part.endsWith('-'))) return '';
    return parsed.toString().replace(/\/+$/, '').replace(/\/api$/, '');
  }

  static proScope(server: string, allowHttp: boolean): string {
    if (allowHttp) return '';
    try {
      const id = RustDeskNapi.getOption('custom-rendezvous-server').trim();
      const key = RustDeskNapi.getOption('key').trim();
      const configured = RustDeskNapi.getOption('api-server').trim();
      const api = ApiConnectionPolicy.endpoint(server.trim());
      if (!api || (configured && ApiConnectionPolicy.endpoint(configured) !== api) ||
        !/^(?:[A-Za-z0-9.-]+|\[[0-9A-Fa-f:]+\])(?::[0-9]{1,5})?$/.test(id) ||
        id.length > 260 || !ApiConnectionPolicy.validKey(key)) return '';
      const target = new url.URL('https://' + id);
      const host = id.replace(/:\d+$/, '').toLowerCase();
      // No suffix, DNS or IP alias matching. A split-host deployment needs
      // explicit consent, even when the two names resolve to the same IP.
      if (target.port === '0' || target.hostname.toLowerCase() !== host ||
        new url.URL(api).hostname.toLowerCase() !== host) return '';
      const md = cryptoFramework.createMd('SHA256');
      const scope = JSON.stringify(['pro-v1', api, id, key]);
      md.updateSync({ data: new util.TextEncoder().encodeInto(scope) });
      let digest = '';
      for (const b of md.digestSync().data) digest += b.toString(16).padStart(2, '0');
      return digest;
    } catch (_error) { return ''; }
  }

  static preselect(scope: string): boolean {
    if (!scope) return false;
    const saved = RustDeskNapi.getOption(CHOICES);
    // The first eligible configuration gets the default. A new key or
    // endpoint after that is a new trust decision, not an inherited grant.
    return !saved || saved.split(',').includes('1' + scope);
  }

  static remember(scope: string, enabled: boolean): boolean {
    if (!/^[0-9a-f]{64}$/.test(scope)) return false;
    const saved = RustDeskNapi.getOption(CHOICES);
    const others = saved.split(',').filter((item: string) =>
      /^[01][0-9a-f]{64}$/.test(item) && item.slice(1) !== scope);
    const next = [(enabled ? '1' : '0') + scope, ...others.slice(0, LIMIT - 1)].join(',');
    return next === saved || RustDeskNapi.setOption(CHOICES, next) === 0;
  }

  static offerNotice(): void {
    if (RustDeskNapi.getOption(NOTICE) !== '1') AppStorage.setOrCreate('showProConnectionNotice', true);
  }

  static noticeShown(): void {
    if (RustDeskNapi.getOption(NOTICE) !== '1') RustDeskNapi.setOption(NOTICE, '1');
  }
}
