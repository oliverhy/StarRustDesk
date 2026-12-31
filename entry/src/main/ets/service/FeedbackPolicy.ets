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

// Preserve fixed protocol event names, not message strings, session IDs or device data.
function connectionEvent(line: string): string {
  const registration = /(?:^|\s)rv_diag phase=peer_registration outcome=(notified|notify_failed|waiting|unavailable|retrying|verified|not_verified|cancelled)(?:\s|$)/.exec(line)
  if (registration) return 'phase=peer_registration outcome=' + registration[1]
  const saved = /(?:^|\s)scope_check=(blocked|legacy_confirmation|legacy_bound|legacy_aborted|fresh_prompt|fresh_aborted|fresh_connect|fresh_saved)(?:\s|$)/.exec(line)
  if (saved) return 'phase=saved_connection step=' + saved[1]
  const login = /(?:^|\s)peer-login: (transport_ready|first_packet|waiting|request_queued|request_write_start|request_written|request_write_failed|queue_failed|awaiting_remote_approval|password_retry_queued|password_wrong|password_required)(?:\s|$)/.exec(line)
  if (login) return 'phase=peer_login step=' + login[1]
  const rejected = /(?:^|\s)secure peer: rejected reason=(invalid_server_key|rendezvous_id_mismatch|invalid_rendezvous_signature|invalid_handshake_message|expected_signed_id|peer_id_mismatch|invalid_peer_signature)(?:\s|$)/.exec(line)
  if (rejected) return 'phase=peer_security outcome=rejected reason=' + rejected[1]
  const finished = /(?:^|\s)rust_connect_finished generation=\d+ result=(0|-[1-9]\d?)(?:\s|$)/.exec(line)
  if (finished) return 'phase=connect_finished result=' + finished[1]
  return ''
}

// Never copy a whole line from a log. Only reconstitute known counters, flags and enums.
export function safeFeedbackLog(raw: string): string {
  const lines: string[] = raw.slice(-300000).split('\n')
  const selected: string[] = []
  for (let i = lines.length - 1; i >= 0 && selected.length < 300; i--) {
    const fields: string[] = []
    const line: string = lines[i].slice(0, 1800)
    const event: string = connectionEvent(line)
    if (event.length > 0) fields.push(event)
    if (/(?:token|password|clipboard(?:_text)?=|secret|credential|bearer|cookie|address=|url=|path=|[?&]code=)/i.test(line)) {
      if (event.length > 0) selected.push(event)
      continue
    }
    const handshake: boolean = /(?:^|\s)rv_diag phase=peer_security(?:_retry)?(?:\s|$)/.test(line)
    for (const piece of line.split(/\s+/)) {
      if (handshake && /^(?:phase=peer_security(?:_retry)?|step=(?:wait_signed_id|send_client_key)|action=(?:handshake|request_relay|blocked|user_approved)|signature_present=(?:true|false)|(?:class|outcome)=(?:identity_or_protocol|receive_timeout|receive_closed|receive_error|send_timeout|send_error|received|stopped|secured|cancelled|unencrypted_blocked|signature_missing|relay_request_timeout|relay_request_failed|relay_requested)|io_kind=(?:connection_reset|connection_aborted|connection_refused|broken_pipe|timed_out|unexpected_eof|none|other))$/.test(piece)) {
        fields.push(piece)
        if (fields.length >= 12) break
        continue
      }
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
