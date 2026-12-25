import { router } from '@kit.ArkUI'

// The dial button, the status poll and the address book can all finish in
// the same turn. Share the transition (including its failure) across pages.
export class RemotePageRoute {
  private static opening: Promise<void> | undefined = undefined

  static async open(): Promise<void> {
    if (RemotePageRoute.opening) return RemotePageRoute.opening
    if (router.getState().name === 'RemotePage') return
    const opening = router.pushUrl({ url: 'pages/RemotePage' }, router.RouterMode.Single)
    RemotePageRoute.opening = opening
    try {
      await opening
    } finally {
      RemotePageRoute.opening = undefined
    }
  }
}
