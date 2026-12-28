import { url } from '@kit.ArkTS'

export interface EndpointTarget {
  host: string
  port: number
  family: number // 0 = resolve name; NetworkKit uses 1/2 for IPv4/IPv6
}

export const ID_TCP_PORT: number = 21116
export const RELAY_TCP_PORT: number = 21117

// Preserve the wire spelling. A bare IPv6 address never has a port.
export function endpointTarget(value: string, defaultPort: number): EndpointTarget | undefined {
  if (!value || value.length > 260 || !/^[A-Za-z0-9.:[\]_-]+$/.test(value)) return undefined
  let host = value
  let port = ''
  if (value.startsWith('[')) {
    const parts = /^\[([0-9a-fA-F:.]+)\](?::([0-9]{1,5}))?$/.exec(value)
    if (!parts || !parts[1].includes(':')) return undefined
    host = parts[1]
    port = parts[2] || ''
  } else if (value.indexOf(':') === value.lastIndexOf(':') && value.includes(':')) {
    const parts = value.split(':')
    host = parts[0]
    port = parts[1]
    if (!/^[0-9]{1,5}$/.test(port)) return undefined
  }
  const portNumber = port ? Number(port) : defaultPort
  if (!Number.isInteger(portNumber) || portNumber < 1 || portNumber > 65535) return undefined
  if (host.includes(':')) {
    try { if (!new url.URL('https://[' + host + ']/').hostname) return undefined } catch (_e) { return undefined }
    return { host: host.toLowerCase(), port: portNumber, family: 2 }
  }
  if (/^[0-9.]+$/.test(host)) {
    const octets = host.split('.')
    if (octets.length !== 4 || !octets.every((s: string) => /^(0|[1-9][0-9]{0,2})$/.test(s) && Number(s) <= 255)) return undefined
    return { host: host, port: portNumber, family: 1 }
  }
  if (host.length > 253 || !host.split('.').every((s: string) =>
    /^[a-zA-Z0-9_](?:[a-zA-Z0-9_-]{0,61}[a-zA-Z0-9_])?$/.test(s))) return undefined
  return { host: host.toLowerCase(), port: portNumber, family: 0 }
}

// Match direct_peer_endpoint: custom IDs (including dotted names) must never go to DNS.
export function directDeviceTarget(value: string): EndpointTarget | undefined {
  const target = endpointTarget(value, RELAY_TCP_PORT + 1)
  if (!target) return undefined
  if (target.family === 0 && (!value.includes(':') || target.host.includes('_') ||
    !/[a-z]/.test(target.host))) return undefined
  return target
}
