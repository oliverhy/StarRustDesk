export const FEEDBACK_MIB: number = 1024 * 1024

export interface FeedbackFile {
  kind: string
  size: number
}
export interface FeedbackPayload {
  archive: string
  project: string
  category: string
  version: string
  device: string
  text: string
  consent: boolean
  ai: boolean
  draft: boolean
  files: FeedbackFile[]
}

export function attachmentLimit(files: FeedbackFile[]): boolean {
  let total: number = 0
  let pictures: number = 0
  let videos: number = 0
  let logs: number = 0
  for (let item of files) {
    if (!Number.isInteger(item.size) || item.size <= 0) return false
    total += item.size
    if (item.kind === 'image') {
      if (++pictures > 4 || item.size > 8 * FEEDBACK_MIB) return false
    } else if (item.kind === 'video') {
      if (++videos > 1 || item.size > 40 * FEEDBACK_MIB) return false
    } else if (item.kind === 'log') {
      if (++logs > 1 || item.size > FEEDBACK_MIB) return false
    } else {
      return false
    }
  }
  return total <= 48 * FEEDBACK_MIB
}

// Never copy a whole line from a log. Only reconstitute known counters, flags and enums.
export function safeFeedbackLog(raw: string): string {
  const lines: string[] = raw.slice(-300000).split('\n')
  const selected: string[] = []
  for (let i = lines.length - 1; i >= 0 && selected.length < 300; i--) {
    const fields: string[] = []
    const line: string = lines[i].slice(0, 1800)
    if (/(?:token|password|clipboard(?:_text)?=|secret|credential|bearer|cookie|address=|url=|path=|[?&]code=)/i.test(line)) continue
    for (const piece of line.split(/\s+/)) {
      if (/^(?:fps|frames|width|height|rtt|rtt_ms|delay_ms|duration_ms|elapsed_ms|dropped|bytes|size|count|attempt|retry|status|http|error_code|api_version)=[0-9]{1,5}$/.test(piece) ||
        /^(?:native_move|ark_move|touch_move|virtual_moves|physical_move_dispatch)=[1-9][0-9]{0,4}$/.test(piece) ||
        /^(?:wifi|cellular|ethernet)=true$/.test(piece) ||
        /^(?:encrypted|relay|direct|hardware|connected|ok|success|enabled|available|authenticated|timeout|secure)=(?:true|false|0|1)$/i.test(piece) ||
        /^(?:codec|decoder|network|transport|via|phase|state|outcome|platform|device_type)=(?:h264|h265|vp8|vp9|av1|hardware|software|tcp|udp|relay|direct|lan|wifi|cellular|start|ready|ok|connected|success|failed|timeout|closed|android|windows|macos|linux|phone|tablet|2in1|pc)$/i.test(piece)) {
        fields.push(piece)
      }
      if (fields.length >= 12) break
    }
    // The export always contains a device header, even with diagnostics off.
    // Metadata alone is not a recording of the issue.
    if (fields.some((field: string) => !field.startsWith('device_type=') && !field.startsWith('api_version='))) {
      selected.push(fields.join(' '))
    }
  }
  return selected.reverse().join('\n')
}

export function feedbackPayload(category: string, version: string, device: string, message: string,
  consent: boolean, ai: boolean, files: FeedbackFile[]): FeedbackPayload {
  const text: string = message.trim()
  if (text.length < 4 || text.length > 2400 || !consent || !attachmentLimit(files) ||
    ['bug', 'issue', 'idea'].indexOf(category) < 0) throw new Error('invalid')
  const safeFiles: FeedbackFile[] = []
  for (const item of files) safeFiles.push({ kind: item.kind, size: item.size })
  return { project: 'sesame', archive: 'private-github-v1', category: category, version: version, device: device,
    text: text, consent: consent, ai: ai, draft: false, files: safeFiles }
}
