import { SavedConnectionEditing } from '../model/SavedConnectionEditing'
import { ConnectionStatus } from '../model/ConnectionModel'
import { AccountSession } from './RustDeskApiService'
import { RustDeskNapi } from './RustDeskNapi'

export interface PreflightReport {
  route: number
  ms: number
  reason: string
}

interface PreflightRequest {
  peer: string
  server: string
  key: string
  relay_only: boolean
  account_required: boolean
}

function failure(reason: string): PreflightReport {
  return { route: 0, ms: 0, reason: reason }
}

export function preflightTip(code: string): string {
  switch (code) {
    case 'key': return '请先配置有效的 ID 服务器公钥'
    case 'identity': return '未能验证设备身份，已停止预测速'
    case 'offline': return '设备离线'
    case 'not_found': return '服务器未找到此设备'
    case 'refused': return '服务器拒绝了本次预测速，请检查访问权限'
    case 'account': return '账号认证未就绪，请检查服务器登录状态'
    case 'busy': return '正在连接或测速，请稍后再试'
    case 'path': return '未能建立加密测速链路'
    case 'timeout': return '测试超时'
    case 'server': return 'ID 服务器未响应'
    case 'cancelled': return '已取消'
    case 'no_sample':
    case 'unsupported': return '远端未返回有效延迟，可正常连接后查看'
    default: return '预测速失败，请稍后重试'
  }
}

// The dialog owns this job. No saved credential, account token, route history
// or auto-connect callback crosses the ArkTS/native interface.
export class PeerPreflight {
  private static serial: number = 0
  private id: number = 0
  private timer: number = -1
  private abort?: (value: PreflightReport) => void

  static available(id: string): boolean {
    return SavedConnectionEditing.validDeviceId(id)
  }

  stop(reason: string = 'cancelled'): void {
    if (!this.id) return
    const id = this.id
    this.id = 0
    clearTimeout(this.timer)
    this.timer = -1
    this.abort?.(failure(reason))
    this.abort = undefined
    try { RustDeskNapi.cancelPeerPreflight(id) } catch (_) {}
  }

  private static idle(): boolean {
    const status = RustDeskNapi.getConnectionStatus()
    return !RustDeskNapi.pcObserver && (status === ConnectionStatus.DISCONNECTED || status === ConnectionStatus.FAILED)
  }

  async run(peer: string, relayOnly: boolean, current: () => boolean): Promise<PreflightReport> {
    if (this.id || !PeerPreflight.idle()) return failure('busy')
    if (!PeerPreflight.available(peer) || !current()) return failure('cancelled')
    PeerPreflight.serial = (PeerPreflight.serial % 2147483646) + 1
    const id = PeerPreflight.serial
    this.id = id
    const interrupted = new Promise<PreflightReport>((resolve) => { this.abort = resolve })
    this.timer = setTimeout(() => this.stop('timeout'), 15000)
    try {
      const task = this.measure(peer, relayOnly, id, current)
      return await Promise.race([task, interrupted])
    } catch (_) {
      return failure('busy')
    } finally {
      if (this.id === id) this.stop()
    }
  }

  private async measure(peer: string, relayOnly: boolean, id: number,
    current: () => boolean): Promise<PreflightReport> {
    const api = AccountSession.getApi()
    const server = RustDeskNapi.getOption('custom-rendezvous-server').trim()
    const key = RustDeskNapi.getOption('key').trim()
    if (server && !key) return failure('key')
    try {
      await api.prepareConnection()
    } catch (_) {
      return failure('account')
    }
    const fresh = (): boolean => this.id === id && current() && PeerPreflight.idle() &&
      api === AccountSession.getApi() && server === RustDeskNapi.getOption('custom-rendezvous-server').trim() &&
      key === RustDeskNapi.getOption('key').trim()
    if (!fresh()) return failure('cancelled')
    const revision = api.sessionRevision()
    const auth = api.connectionAuthorizationState()
    if (auth !== 'signed_out' && auth !== 'ready' && auth !== 'book_only') return failure('account')
    const request: PreflightRequest = { peer: peer, server: server, key: key, relay_only: relayOnly,
      account_required: auth === 'ready' }
    const raw = await RustDeskNapi.peerPreflight(id, JSON.stringify(request))
    if (!fresh() || revision !== api.sessionRevision()) return failure('cancelled')
    const result = JSON.parse(raw) as PreflightReport
    if (!result || typeof result.reason !== 'string') return failure('invalid')
    if (result.reason !== 'ok') return failure(result.reason)
    if (!Number.isInteger(result.ms) || result.ms <= 0 || result.ms > 3600 ||
      (result.route !== 2 && (relayOnly || result.route !== 1))) return failure('invalid')
    return result
  }
}
