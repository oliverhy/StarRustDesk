import { connection, socket } from '@kit.NetworkKit'
import { systemDateTime } from '@kit.BasicServicesKit'
import { EndpointTarget, endpointTarget } from '../model/EndpointTarget'

export interface TcpTiming {
  ms: number
  error: string
}

export function timingText(timing: TcpTiming): string {
  if (timing.error) return timing.error
  return timing.ms === 0 ? '<1 ms' : timing.ms + ' ms'
}

function uptimeMs(): number {
  return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP)
}

function failedTiming(reason: string): TcpTiming {
  return { ms: -1, error: reason }
}

// No RustDesk messages or credentials. One end-to-end deadline includes DNS,
// but the displayed duration starts at the successful TCP attempt, not at DNS.
class TcpTrial {
  private stopped: boolean = false
  private abort?: () => void

  stop(): void {
    this.stopped = true
    this.abort?.()
  }

  private bounded<T>(operation: Promise<T>, ms: number): Promise<T> {
    return new Promise<T>((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('timeout')), ms)
      this.abort = () => {
        clearTimeout(timer)
        reject(new Error('cancelled'))
      }
      operation.then((value: T) => {
        clearTimeout(timer)
        resolve(value)
      }, () => {
        clearTimeout(timer)
        reject(new Error('failed'))
      })
    })
  }

  private async addresses(target: EndpointTarget): Promise<EndpointTarget[]> {
    if (target.family !== 0) return [target]
    const resolved = await this.bounded(connection.getAddressesByName(target.host), 1600)
    const choices: EndpointTarget[] = []
    for (const item of resolved) {
      const ip = endpointTarget(item.address, target.port)
      if (ip && ip.family !== 0 && ip.port === target.port &&
        !choices.some((other: EndpointTarget) => other.host === ip.host)) {
        choices.push(ip)
        if (choices.length >= 4) break
      }
    }
    // Try the other IP family before a second address from the same family.
    const alternate = choices.findIndex((ip: EndpointTarget) => ip.family !== choices[0].family)
    if (alternate > 1) {
      const other = choices.splice(alternate, 1)[0]
      choices.splice(1, 0, other)
    }
    return choices
  }

  async measure(target: EndpointTarget): Promise<TcpTiming> {
    const until = uptimeMs() + 4000
    let addresses: EndpointTarget[]
    try {
      addresses = await this.addresses(target)
    } catch (e) {
      return failedTiming((e as Error).message === 'timeout' ? '测试超时' : '解析失败')
    }
    if (!addresses.length) return failedTiming('解析失败')
    let failure = '无法连接'
    for (let i = 0; i < addresses.length; i++) {
      if (this.stopped || uptimeMs() >= until) return failedTiming('测试超时')
      const ip = addresses[i]
      const timeout = Math.min(until - uptimeMs(), i + 1 < addresses.length ? 1100 : 2200)
      let tcp: socket.TCPSocket | undefined = undefined
      try {
        tcp = socket.constructTCPSocketInstance()
        const start = uptimeMs()
        await this.bounded(tcp.connect({ address: { address: ip.host, family: ip.family, port: ip.port },
          timeout: timeout + 100 }), timeout)
        const end = uptimeMs()
        if (end <= until && end - start <= timeout) return { ms: Math.max(0, end - start), error: '' }
        failure = '测试超时'
      } catch (e) {
        if ((e as Error).message === 'timeout') failure = '测试超时'
      } finally {
        this.abort = undefined
        try { tcp?.close().catch(() => {}) } catch (_e) {}
      }
    }
    return failedTiming(failure)
  }
}

export function timingKey(target: EndpointTarget): string {
  return target.host + '|' + target.port
}

export class EndpointLatency {
  private generation: number = 0
  private active: TcpTrial[] = []

  stop(): void {
    this.generation++
    this.active.forEach((trial: TcpTrial) => trial.stop())
    this.active = []
  }

  async run(targets: EndpointTarget[], report: (key: string, timing: TcpTiming) => void): Promise<void> {
    this.stop()
    const generation = this.generation
    const queue: EndpointTarget[] = []
    const seen = new Set<string>()
    for (const target of targets) {
      const key = timingKey(target)
      if (!seen.has(key)) {
        seen.add(key)
        queue.push(target)
      }
    }
    const worker = async (): Promise<void> => {
      while (generation === this.generation && queue.length) {
        const target = queue.shift()
        if (!target) break
        const trial = new TcpTrial()
        this.active.push(trial)
        let timing: TcpTiming
        try { timing = await trial.measure(target) } catch (_e) { timing = failedTiming('无法连接') }
        if (generation !== this.generation) return
        this.active.splice(this.active.indexOf(trial), 1)
        report(timingKey(target), timing)
      }
    }
    const count = Math.min(3, queue.length)
    const workers: Promise<void>[] = []
    for (let i = 0; i < count; i++) workers.push(worker())
    await Promise.all(workers)
  }
}
