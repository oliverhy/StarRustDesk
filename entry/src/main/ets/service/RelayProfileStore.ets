import { RelayProfile, parseProfiles } from '../model/RelayProfileModel'
import { RustDeskNapi } from './RustDeskNapi'

const OPTION: string = 'local-relay-profiles-v1'

export class RelayProfileStore {
  private original?: string

  load(): RelayProfile[] | undefined {
    this.original = undefined
    try {
      const raw = RustDeskNapi.getOption(OPTION)
      const profiles = parseProfiles(raw)
      if (profiles) this.original = raw
      return profiles
    } catch (_e) { return undefined }
  }

  // Library edits are local. They neither change the live server fields nor
  // invalidate an ongoing login, refresh the device list or schedule cloud sync.
  save(profiles: RelayProfile[]): string {
    try {
      const current = RustDeskNapi.getOption(OPTION)
      if (this.original === undefined || current !== this.original) return '服务器方案已变化，请返回后重新打开'
      const clean = parseProfiles(JSON.stringify(profiles))
      if (clean) {
        const next = JSON.stringify(clean)
        if (RustDeskNapi.setOption(OPTION, next) === 0) {
          this.original = next
          return ''
        }
      }
    } catch (_e) { /* Errors may contain the private server configuration. */ }
    return '方案保存失败，原列表未更改'
  }
}
