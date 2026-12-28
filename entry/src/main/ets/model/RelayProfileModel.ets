import { url } from '@kit.ArkTS'
import { endpointTarget, ID_TCP_PORT, RELAY_TCP_PORT } from './EndpointTarget'
import { ServerConfigModel } from './ServerConfigModel'

// Saved locally, separately from the live server fields and cloud backups.
// Relay-only profiles never retain even a stale copy of the ID/API/key.
export interface RelayProfile {
  name: string
  full: boolean
  relayServer: string
  idServer: string
  apiServer: string
  serverKey: string
}

export const RELAY_PROFILE_LIMIT: number = 32
export const RELAY_NAME_LIMIT: number = 32

function unsafeText(value: string): boolean {
  return /[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069\ud800-\udfff]/u.test(value)
}

function validApi(value: string): boolean {
  // No embedded credentials, query secrets or fragments in a saved profile.
  if (!value) return true
  if (value.length > 2048 || !/^https?:\/\/[^/]+/i.test(value) || /[\s\\?#@]/.test(value) || unsafeText(value)) {
    return false
  }
  try {
    const address = new url.URL(value)
    return !!address.hostname && address.port !== '0' && !address.username && !address.password
  } catch (_e) { return false }
}

export function makeRelayProfile(name: string, full: boolean, fields: ServerConfigModel): RelayProfile {
  return {
    name: name.trim(), full: full, relayServer: fields.relayServer.trim(),
    idServer: full ? fields.idServer.trim() : '', apiServer: full ? fields.apiServer.trim() : '',
    serverKey: full ? fields.serverKey.trim() : ''
  }
}

export function profileFields(profile: RelayProfile, current: ServerConfigModel): ServerConfigModel {
  return profile.full ?
    new ServerConfigModel(profile.idServer, profile.relayServer, profile.apiServer, profile.serverKey) :
    new ServerConfigModel(current.idServer, profile.relayServer, current.apiServer, current.serverKey)
}

export function matchingProfile(profiles: RelayProfile[], fields: ServerConfigModel): RelayProfile | undefined {
  // Never show a full profile as selected when even one of its other fields changed.
  const exact = profiles.find((p: RelayProfile) => p.full && fields.relayServer === p.relayServer &&
    fields.idServer === p.idServer && fields.apiServer === p.apiServer && fields.serverKey === p.serverKey)
  return exact ?? profiles.find((p: RelayProfile) => !p.full && fields.relayServer === p.relayServer)
}

export function profileError(candidate: RelayProfile, profiles: RelayProfile[], replacing: number): string {
  if (replacing < 0 && profiles.length >= RELAY_PROFILE_LIMIT) return '最多保存 32 个服务器方案'
  if (!candidate.name || candidate.name.length > RELAY_NAME_LIMIT || unsafeText(candidate.name)) {
    return '请输入有效的方案名称'
  }
  if ((!candidate.full || candidate.relayServer) && !endpointTarget(candidate.relayServer, RELAY_TCP_PORT)) {
    return '请检查中继服务器地址和端口'
  }
  if (candidate.full) {
    if (!endpointTarget(candidate.idServer, ID_TCP_PORT)) return '请检查 ID 服务器地址和端口'
    if (!validApi(candidate.apiServer)) return '请检查 API 地址，不能包含账号、密码或查询参数'
    if (candidate.serverKey && !/^[A-Za-z0-9+/]{43}=$/.test(candidate.serverKey)) return '请检查服务器公钥格式'
  } else if (candidate.idServer || candidate.apiServer || candidate.serverKey) {
    return '中继方案只能包含中继地址'
  }
  for (let i = 0; i < profiles.length; i++) {
    if (i === replacing) continue
    const existing = profiles[i]
    if (existing.name.toLowerCase() === candidate.name.toLowerCase()) return '方案名称已存在，请更换名称'
    if (existing.full === candidate.full && existing.relayServer.toLowerCase() === candidate.relayServer.toLowerCase() &&
      existing.idServer.toLowerCase() === candidate.idServer.toLowerCase() &&
      existing.apiServer === candidate.apiServer && existing.serverKey === candidate.serverKey) {
      return '相同的服务器方案已保存'
    }
  }
  return ''
}

// Invalid or newer data is read-only. Do not replace it with an empty list on save.
export function parseProfiles(raw: string): RelayProfile[] | undefined {
  if (!raw) return []
  if (raw.length > 128 * 1024) return undefined
  try {
    const data = JSON.parse(raw) as RelayProfile[]
    if (!Array.isArray(data) || data.length > RELAY_PROFILE_LIMIT) return undefined
    const result: RelayProfile[] = []
    for (const item of data) {
      if (!item || typeof item.name !== 'string' || typeof item.full !== 'boolean' ||
        typeof item.relayServer !== 'string' || typeof item.idServer !== 'string' ||
        typeof item.apiServer !== 'string' || typeof item.serverKey !== 'string' ||
        item.name !== item.name.trim() || profileError(item, result, -1)) return undefined
      result.push(makeRelayProfile(item.name, item.full,
        new ServerConfigModel(item.idServer, item.relayServer, item.apiServer, item.serverKey)))
    }
    return result
  } catch (_e) { return undefined }
}
