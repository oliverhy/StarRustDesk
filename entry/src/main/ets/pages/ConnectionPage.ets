import { desk, DeskButton, DeskIcon } from '../widget/PcDeskControls'
import { readableInputHeight } from '../theme/ReadableLayout'
import { ReadableButtonModifier } from '../theme/ReadableButtonModifier'
import { ButtonShapeModifier } from '../theme/ButtonShapeModifier'
import { common } from '@kit.AbilityKit'
import { promptAction, router } from '@kit.ArkUI'
import { fileIo, picker } from '@kit.CoreFileKit'
import { util } from '@kit.ArkTS'
import { deviceInfo } from '@kit.BasicServicesKit'
import { RustDeskTheme } from '../theme/RustDeskTheme'
import { translate } from '../utils/I18n'
import { ConnectionService } from '../service/ConnectionService'
import { RemotePageRoute } from '../service/RemotePageRoute'
import { ApiConnectionPolicy } from '../service/ApiConnectionPolicy'
import { AccountSession, ApiFailure } from '../service/RustDeskApiService'
import { ApiAccountDialog } from '../widget/ApiAccountDialog'
import { SETTINGS_DIALOG_OPEN, SETTINGS_DIALOG_CLOSE } from '../widget/SettingsControls'
import { SunshineExperiment } from '../service/SunshineExperiment'
import { RemoteSessionBackgroundTask } from '../service/RemoteSessionBackgroundTask'
import { ConnectionStatus } from '../model/ConnectionModel'
import { PerformanceSettings } from '../model/PerformanceSettings'
import { RemotePeerPreferences } from '../service/RemotePeerPreferences'
import { PeerOnlineResult, PeerOnlineState, RemoteSecurityOptions, RustDeskNapi } from '../service/RustDeskNapi'
import { CREDENTIAL_ALIASES_OPTION, CredentialStore } from '../service/CredentialStore'
import { RemoteSecurityStore } from '../service/RemoteSecurityStore'
import { LanDiscoveryPeer } from '../model/LanDiscoveryProtocol'
import { LanDiscoveryService, LanScanResult } from '../service/LanDiscoveryService'
import { CloudSyncService } from '../service/CloudSyncService'
import { ConnectionEditorGroup, ConnectionEditResult, SavedConnectionDraft, SavedConnectionEditing } from '../model/SavedConnectionEditing'
import { ImportPeer, LocalConnectionImport } from '../service/LocalConnectionImport'
import { SavedConnectionEditorDialog } from '../widget/SavedConnectionEditorDialog'
import { CompactConnectionModeMenu } from '../widget/CompactConnectionModeMenu'
import { FullTextDialog } from '../widget/FullTextDialog'
import { LatencySubject, SavedLatencyDialog } from '../widget/SavedLatencyDialog'
import { QuickRow, QuickSnapshot, SavedQuickCheck } from '../widget/SavedQuickCheck'
import { PeerLatency } from '../service/PeerLatency'
import { SavedConnectionRoutes } from '../model/SavedConnectionRoutes'
import { ServerConfigModel } from '../model/ServerConfigModel'
import { SavedRouteDirectory } from '../service/SavedRouteDirectory'
import { RelayProfileStore } from '../service/RelayProfileStore'
import { ServerConfigDialog } from '../widget/ServerConfigDialog'
import {
  ConnectionBackupGroup,
  ConnectionBackupItem,
  ConnectionBackupPayload,
  ConnectionBackupService
} from '../service/ConnectionBackupService'

interface SavedConnectionInfo extends ImportPeer {
  name: string
  performancePreset: string
  groupId: string
}

interface SavedConnectionRow {
  linkedDeviceId?: string
  id: string
  name: string
  remoteId: string
  credentialAlias: string
  performancePreset: string
  groupId: string
  serverScope?: string
}

interface SavedConnectionChoice {
  id: string
  label: string
  detail: string
}

interface SavedConnectionRequest {
  draft: SavedConnectionDraft
  savedId: string
  serverScope: string
  lanDiscovery?: boolean
  measureLatency?: boolean
  freshSource?: SavedConnectionSource
  routeAlias?: string
}

// Reference only the old row, never retain its credentials in a new login.
interface SavedConnectionSource {
  id: string
  scope?: string
  revision: number
  configVersion: number
  canSave: boolean
}

interface SavedConnectionGroup {
  id: string
  name: string
  expanded: boolean
}

interface NormalizedImportData {
  groups: SavedConnectionGroup[]
  connections: SavedConnectionInfo[]
  importedCount: number
}

const PEER_STATE_CHECKING: number = 0
const PEER_STATE_ONLINE: number = 1
const PEER_STATE_OFFLINE: number = 2
const PEER_STATE_UNKNOWN: number = 3
const PEER_STATE_REFRESH_MS: number = 30000
const PEER_STATE_QUERY_TIMEOUT_MS: number = 12000

class ConnectionSaveConflict extends Error {}

@Component
export struct ConnectionPage {
  @Prop pcPane: boolean = false
  @State private pcOptions: boolean = false
  @State private pcManage: boolean = false
  @Prop pcRelay: boolean = false
  @Prop pcWatch: boolean = false
  onPcOptions?: (watch: boolean, relay: boolean) => void
  pcDialTicket?: (target: string) => number
  beforeRemote?: (target: string, ticket: number) => boolean
  @StorageLink('sunshineTestAvailable') private sunshineAvailable: boolean = false
  @StorageLink('sunshineTestEnabled') private sunshineEnabled: boolean = false
  @Prop @Watch('onLanTabChanged') homeTabActive: boolean = true
  @StorageLink('uiLanguage') uiLanguage: string = 'zh-Hans'
  @StorageLink('roundedRectButtons') roundedRectButtons: boolean = true
  @StorageLink('uiFontScale') uiFontScale: number = 1
  @State connectionName: string = ''
  @State remoteId: string = ''
  @State focusedConnectionField: string = ''
  @State password: string = ''
  // Only newly typed text may enter the password TextInput. Saved secrets stay out of it.
  @State passwordEditMode: string = 'keep'
  @State lockAfterDisconnect: boolean = false
  @State privacyMode: boolean = false
  @State autoUnlock: boolean = false
  @State osPasswordDraft: string = ''
  @State hasStoredOsPassword: boolean = false
  @State clearOsPassword: boolean = false
  @State isIdEmpty: boolean = true
  @State isConnecting: boolean = false
  private preparingAccount: boolean = false
  @StorageLink('isDarkMode') isDarkMode: boolean = false
  @StorageLink('peerOnlineQueryEnabled') @Watch('onPeerOnlineQuerySettingChanged') peerOnlineQueryEnabled: boolean = true
  @StorageLink('serverConfigVersion') @Watch('onServerConfigVersionChanged') serverConfigVersion: number = 0
  @StorageLink('savedConnectionsCloudRevision') @Watch('onCloudConnectionsChanged')
  savedConnectionsCloudRevision: number = 0
  @State showUpdateBanner: boolean = false
  @StorageLink('showProConnectionNotice') showProConnectionNotice: boolean = false
  private proVerificationController: CustomDialogController = new CustomDialogController({
    builder: ApiAccountDialog({ verifyOnOpen: true }),
    autoCancel: false, customStyle: true,
    openAnimation: SETTINGS_DIALOG_OPEN, closeAnimation: SETTINGS_DIALOG_CLOSE
  })
  @State isUsingPublicServer: boolean = true
  @State customServerHint: string = ''
  @State connectionStatusText: string = ''
  @State connectionStatusColor: ResourceColor = Color.Transparent
  @State connectionStatusValue: number = 0
  @State performancePreset: string = 'smooth'
  @State hasOpenedRemotePage: boolean = false
  @State pageWidth: number = 0
  @State pageFullHeight: number = 0
  @State tabletEditorVisible: boolean = false
  @State savingConnection: boolean = false
  @State saveTipVisible: boolean = false
  @State saveTipOpacity: number = 1
  @State saveTipOffsetY: number = 0
  private saveTipTimer: number = -1
  private saveTipRemoveTimer: number = -1
  private saveTipGeneration: number = 0
  private savePageActive: boolean = false
  private routeLookup: number = 0
  @State @Watch('indexSavedRoutes') savedConnections: SavedConnectionInfo[] = []
  @State private routes: SavedConnectionRoutes = new SavedConnectionRoutes([], '')
  @State private expandedRouteId: string = ''
  @State private routeRevision: number = 0
  private routeDirectory: SavedRouteDirectory = new SavedRouteDirectory()
  private routeTimingRevision: number = 0
  private routeConfig?: CustomDialogController
  private savedConnectionsLoadGeneration: number = 0
  @State savedConnectionsLoadState: string = 'loading'
  private savedConnectionsBaseline: string = ''
  private savedGroupsBaseline: string = ''
  private savedGroupsInvalid: boolean = false
  private savedCredentialAliases: string = ''
  @State savedChoices: SavedConnectionChoice[] = []
  private savedChoiceRevision: number = -1
  private savedChoiceScope: string = ''
  private savedChoiceAction: string = ''
  @State selectedConnectionId: string = ''
  @State connectionEditorDraft: SavedConnectionDraft = SavedConnectionEditing.empty()
  @State connectionEditorGameMode: boolean = false
  @State connectionEditorGameServer: string = ''
  @State connectionEditorGroups: ConnectionEditorGroup[] = []
  @State creatingSavedConnection: boolean = false
  private lastSavedHomepageId: string = ''
  private editingConnectionId: string = ''
  private editingConnectionGeneration: number = 0
  private editingConnectionOriginal: SavedConnectionInfo | undefined = undefined
  private editingConnectionScope: string = ''
  @State lanExpanded: boolean = true
  @State lanScanning: boolean = false
  @State lanPeers: LanDiscoveryPeer[] = []
  @State lanStatus: string = 'ready'
  @StorageLink('appForegroundEpoch') @Watch('onLanForeground') appForegroundEpoch: number = 0
  private lanDiscovery: LanDiscoveryService = new LanDiscoveryService()
  private lanScanEpoch: number = 0
  private lanNetworkCheckBusy: boolean = false
  private lanNextNetworkCheck: number = 0
  @State fullTextContent: string = ''
  private fullTextController: CustomDialogController = new CustomDialogController({
    builder: FullTextDialog({ title: '完整信息', content: this.fullTextContent, language: this.uiLanguage,
      dark: this.isDarkMode, rectangular: this.roundedRectButtons }),
    autoCancel: true, customStyle: true
  })

  showFullText(content: string): void {
    this.fullTextContent = content
    this.fullTextController.open()
  }

  showSavedConnectionDetails(item: SavedConnectionInfo): void {
    this.showFullText(`${item.name.length > 0 ? item.name : item.remoteId}\n${item.remoteId}\n${this.peerOnlineQueryEnabled ? this.peerOnlineStateHint(item.remoteId, item.serverScope ?? '') : ''}`)
  }

  private indexSavedRoutes(): void {
    this.expandedRouteId = ''
    this.routes = new SavedConnectionRoutes(this.savedConnections, this.peerStateScope)
  }

  private refreshRouteDirectory(): void {
    try {
      const live = new ServerConfigModel(this.peerStateServer, RustDeskNapi.getOption('relay-server').trim(),
        RustDeskNapi.getOption('api-server').trim(), '')
      this.routeDirectory.refresh(new RelayProfileStore().load() ?? [], live, this.peerStateScope)
    } catch (_e) {
      this.routeDirectory = new SavedRouteDirectory()
    }
    this.routeRevision++
  }

  private routeMembers(item: SavedConnectionInfo): SavedConnectionInfo[] {
    return this.routes.indexes(item.id).map((i: number) => this.savedConnections[i])
  }

  private routeLabel(item: SavedConnectionInfo, index: number): string {
    const name = this.routeDirectory.name(item.serverScope ?? '')
    const active = SavedConnectionEditing.sameNetwork(item.serverScope, this.peerStateScope)
    const title = name || (active ? translate(this.peerStateServer ? '自建网络' : '公共网络', this.uiLanguage) :
      translate('其他入口', this.uiLanguage) + ' ' + (index + 1))
    return active ? translate('当前入口', this.uiLanguage) + ' · ' + title : title
  }

  private recentRouteText(item: SavedConnectionInfo): string {
    const timing = this.routeDirectory.timing(item.linkedDeviceId ?? item.remoteId, item.serverScope ?? '')
    if (!timing) return ''
    const when = new Date(timing.at)
    return timing.ms + ' ms · ' + translate(timing.route === 1 ? '直连' : '中继', this.uiLanguage) + ' · ' +
      String(when.getHours()).padStart(2, '0') + ':' + String(when.getMinutes()).padStart(2, '0')
  }

  private otherRouteAction(item: SavedConnectionInfo): string {
    if (item.serverScope === this.peerStateScope || item.linkedDeviceId !== undefined ||
      !SavedConnectionEditing.boundNetwork(item.serverScope) || !SavedConnectionEditing.validDeviceId(item.remoteId)) return ''
    const name = this.routeDirectory.name(item.serverScope ?? '')
    return translate('切换入口', this.uiLanguage) + (name ? ' · ' + name : '')
  }

  private openRouteConfig(id: string, scope: string): void {
    const revision = this.savedConnectionsVersion
    const version = this.serverConfigVersion
    const current = (): boolean => {
      if (!this.homeTabActive || !this.savePageActive || this.isConnecting || this.hasOpenedRemotePage ||
        this.preparingAccount || this.savingConnection || version !== this.serverConfigVersion ||
        revision !== this.savedConnectionsVersion) return false
      try {
        const status = RustDeskNapi.getConnectionStatus()
        return (status === ConnectionStatus.DISCONNECTED || status === ConnectionStatus.FAILED) &&
          this.savedConnectionsCurrent() && SavedConnectionEditing.sameNetwork(this.peerStateScope, this.currentConnectionScope()) &&
          this.savedConnections.some((row: SavedConnectionInfo) => row.id === id &&
            SavedConnectionEditing.sameNetwork(row.serverScope, scope))
      } catch (_e) { return false }
    }
    if (!current()) {
      promptAction.showToast({ message: translate('连接或服务器已改变，请重试', this.uiLanguage) })
      return
    }
    this.routeConfig = new CustomDialogController({
      builder: ServerConfigDialog({ targetScope: scope, targetCurrent: current }),
      autoCancel: false, customStyle: true,
      onDidDisappear: () => {
        if (this.savePageActive) this.refreshRouteDirectory()
      }
    })
    this.routeConfig.open()
  }

  private latencyOpened: boolean = false
  private quickDialog: CustomDialogController = new CustomDialogController({
    builder: SavedQuickCheck({
      snapshot: (refresh: boolean): QuickSnapshot | undefined => this.quickSnapshot(refresh)
    }),
    autoCancel: true, customStyle: true
  })

  private quickSnapshot(refresh: boolean): QuickSnapshot | undefined {
    if (!this.savePageActive || !this.homeTabActive || !this.savedConnectionsCurrent() ||
      !SavedConnectionEditing.sameNetwork(this.peerStateScope, this.currentConnectionScope()) ||
      this.peerStateServer !== RustDeskNapi.getOption('custom-rendezvous-server').trim()) return undefined
    if (refresh && this.peerOnlineQueryEnabled) this.refreshSavedConnectionOnlineStates(true)
    const relay = RustDeskNapi.getOption('relay-server').trim()
    const rows: QuickRow[] = []
    for (const item of this.savedConnections) {
      if (item.serverScope !== this.peerStateScope || this.isDirectPeerEndpoint(item.remoteId)) continue
      const state = this.peerOnlineStates[item.remoteId]
      const status = state === PEER_STATE_ONLINE ? '在线' : (state === PEER_STATE_OFFLINE ? '离线' : '待确认')
      const time = PeerLatency.latest(PeerLatency.key(item.remoteId, this.peerStateScope, relay))
      rows.push({ name: item.name || item.remoteId, status: status, recent: time ?
        time.ms + ' ms · ' + translate(time.route === 1 ? '直连' : '中继', this.uiLanguage) : '' })
    }
    return { rows: rows, server: this.peerStateServer, relay: relay, enabled: this.peerOnlineQueryEnabled,
      pending: this.peerOnlineQueryEnabled && this.peerOnlineQueryInFlight && rows.length > 0 }
  }

  private latencySubject: LatencySubject = { id: '', name: '', remoteId: '', key: '', version: -1 }
  private latencyDialog: CustomDialogController = new CustomDialogController({
    builder: SavedLatencyDialog({
      subject: this.latencySubject,
      current: (subject: LatencySubject): boolean => this.latencyItem(subject) !== undefined,
      connect: (subject: LatencySubject) => {
        const current = this.latencyItem(subject)
        if (!current) {
          promptAction.showToast({ message: translate('连接或服务器已改变，请重试', this.uiLanguage) })
          return
        }
        this.connectSavedConnection(current, false, true)
      }
    }),
    autoCancel: true, customStyle: true
  })

  private latencyItem(subject: LatencySubject): SavedConnectionInfo | undefined {
    if (!this.savePageActive || !this.homeTabActive || this.serverConfigVersion !== subject.version ||
      !!subject.relayOnly !== !!(this.pcPane && this.pcRelay) || this.preparingAccount ||
      !this.savedConnectionsCurrent() || !SavedConnectionEditing.sameNetwork(subject.serverScope, this.currentConnectionScope())) {
      return undefined
    }
    return this.savedConnections.find((entry: SavedConnectionInfo) => entry.id === subject.id &&
      entry.serverScope === subject.serverScope && entry.remoteId === subject.remoteId &&
      entry.linkedDeviceId === subject.linkedDeviceId)
  }

  showDeviceLatency(item: SavedConnectionInfo): void {
    const active = this.savedConnections.find((entry: SavedConnectionInfo) => entry.id === item.id &&
      entry.remoteId === item.remoteId && entry.linkedDeviceId === item.linkedDeviceId && entry.serverScope === item.serverScope)
    if (!active || !this.ensureSavedNetwork(active, (bound: SavedConnectionInfo) => this.showDeviceLatency(bound))) return
    const key = PeerLatency.key(active.linkedDeviceId ?? active.remoteId, active.serverScope ?? '',
      RustDeskNapi.getOption('relay-server'))
    this.latencySubject = { id: active.id, name: active.name, remoteId: active.remoteId, serverScope: active.serverScope,
      linkedDeviceId: active.linkedDeviceId, key: key, version: this.serverConfigVersion,
      relayOnly: this.pcPane && this.pcRelay }
    this.latencyOpened = true
    this.latencyDialog.open()
  }

  private connectionEditorController: CustomDialogController = new CustomDialogController({
    builder: SavedConnectionEditorDialog({
      initial: this.connectionEditorDraft,
      groups: this.connectionEditorGroups,
      createNew: this.creatingSavedConnection,
      initialGameMode: this.connectionEditorGameMode,
      gameModeServer: this.connectionEditorGameServer,
      onSave: (draft: SavedConnectionDraft, action: string, gameMode: boolean, changed: boolean): Promise<ConnectionEditResult> => {
        return this.saveEditedConnection(draft, action, gameMode, changed)
      },
      onClose: () => { this.closeConnectionEditor() }
    }),
    autoCancel: false,
    cancel: () => {
      this.editingConnectionGeneration++
      this.editingConnectionId = ''
      this.editingConnectionOriginal = undefined
      this.creatingSavedConnection = false
      this.connectionEditorDraft = SavedConnectionEditing.empty()
    },
    customStyle: true
  })
  @State selectedGroupId: string = ''
  @State savedConnectionsVersion: number = 0
  @State peerOnlineStatesVersion: number = 0
  @State connectionGroups: SavedConnectionGroup[] = []
  @State savedConnectionsExpanded: boolean = true
  @State savedConnectionSort: string = 'id'
  @State savedConnectionSortAscending: boolean = true
  @State savedConnectionViewMode: string = 'normal'
  @State savedConnectionsContentWidth: number = 0
  @State savedConnectionSearch: string = ''
  @State savedConnectionSearchExpanded: boolean = false
  @State connectionFormExpanded: boolean = false
  @State ungroupedExpanded: boolean = true
  @State showGroupNameDialog: boolean = false
  @State editingGroupId: string = ''
  @State groupNameDraft: string = ''
  @State groupNameError: string = ''
  @State showRenameConnectionDialog: boolean = false
  @State renamingConnectionId: string = ''
  @State connectionNameDraft: string = ''
  @State connectionNameError: string = ''
  @State assignCreatedGroupToForm: boolean = false
  @State assignCreatedGroupConnectionId: string = ''
  @State showGroupPicker: boolean = false
  @State groupPickerConnectionId: string = ''
  @State groupPickerForForm: boolean = false
  @State showBackupPasswordDialog: boolean = false
  @State backupPasswordMode: string = ''
  @State backupPasswordDraft: string = ''
  @State backupPasswordConfirm: string = ''
  @State backupPasswordError: string = ''
  @State backupBusy: boolean = false
  @State showImportPreviewDialog: boolean = false
  @State importReplaceExisting: boolean = false
  @State importPreviewGroupCount: number = 0
  @State importPreviewConnectionCount: number = 0
  @State importPreviewIncludesPasswords: boolean = false
  private pendingEncryptedBackup: string = ''
  private pendingImportPayload: ConnectionBackupPayload | undefined = undefined
  private pendingImportVersion: number = -1
  private pendingImportGroups: string = ''
  private statusTimer: number = -1
  @State peerOnlineStates: Record<string, number> = {}
  private peerOnlineQueryInFlight: boolean = false
  private peerOnlineQueryStartedAt: number = 0
  private nextPeerOnlineRefreshAt: number = 0
  private peerStateServer: string = ''
  private peerStateScope: string = ''
  private queryingScope: string = ''

  aboutToAppear(): void {
    this.savePageActive = true
    this.checkServerConfig()
    this.loadConnectionFormState()
    this.loadSavedConnectionSort()
    this.loadSavedConnectionView()
    this.loadSavedConnections()
    this.syncConnectionState()
    this.startStatusPolling()
    this.refreshLanDiscovery()
  }

  aboutToDisappear(): void {
    this.savePageActive = false
    this.routeLookup++
    this.routeConfig?.close()
    this.stopLanDiscovery()
    this.clearSaveTip()
    this.fullTextController?.close()
    this.latencyDialog?.close()
    this.quickDialog?.close()
    this.closeConnectionEditor()
    if (this.preparingAccount) {
      ConnectionService.cancelPendingConnection()
      this.preparingAccount = false
    }
    if (this.statusTimer !== -1) {
      clearTimeout(this.statusTimer)
      this.statusTimer = -1
    }
  }

  checkServerConfig(): void {
    try {
      let idServer: string = RustDeskNapi.getOption('custom-rendezvous-server').trim()
      let relayServer: string = RustDeskNapi.getOption('relay-server').trim()
      this.isUsingPublicServer = idServer.length === 0 && relayServer.length === 0
      this.customServerHint = idServer.length > 0 ? idServer : relayServer
      this.peerStateServer = idServer
      this.peerStateScope = this.currentConnectionScope()
    } catch (error) {
      // Server status is informational and must never prevent app startup.
      this.isUsingPublicServer = true
      this.customServerHint = ''
      this.peerStateServer = ''
      this.peerStateScope = ''
    }
    this.indexSavedRoutes()
    this.refreshRouteDirectory()
  }

  onServerConfigVersionChanged(): void {
    this.latencyDialog?.close()
    this.quickDialog?.close()
    this.savedChoices = []
    this.showProConnectionNotice = false
    AccountSession.getApi().onNetworkChanged()
    this.closeConnectionEditor()
    this.selectedConnectionId = ''
    this.password = ''
    this.passwordEditMode = 'keep'
    this.osPasswordDraft = ''
    this.hasStoredOsPassword = false
    this.clearOsPassword = false
    this.checkServerConfig()
    this.markAllPeerStatesUnknown()
    this.nextPeerOnlineRefreshAt = 0
    if (!this.peerOnlineQueryInFlight) {
      this.refreshSavedConnectionOnlineStates(true)
    }
  }

  onPeerOnlineQuerySettingChanged(): void {
    this.quickDialog?.close()
    this.markAllPeerStatesUnknown()
    this.nextPeerOnlineRefreshAt = 0
    if (this.peerOnlineQueryEnabled && !this.peerOnlineQueryInFlight) {
      this.refreshSavedConnectionOnlineStates(true)
    }
  }

  onCloudConnectionsChanged(): void {
    this.latencyDialog?.close()
    this.quickDialog?.close()
    this.savedChoices = []
    this.closeConnectionEditor()
    this.loadSavedConnections()
  }

  startStatusPolling(): void {
    let poll = () => {
      if (RemoteSessionBackgroundTask.isAppBackground()) {
        if (this.latencyOpened) {
          this.latencyOpened = false
          this.latencyDialog?.close()
          this.quickDialog?.close()
        }
        if (this.lanScanning || this.lanPeers.length > 0) this.stopLanDiscovery()
      } else if (!this.lanScanning && this.lanPeers.length > 0 && !this.lanNetworkCheckBusy &&
        Date.now() >= this.lanNextNetworkCheck) {
        this.checkLanNetwork()
      }
      this.pollPeerOnlineStates()
      if (this.homeTabActive && !this.hasOpenedRemotePage && !RemoteSessionBackgroundTask.isAppBackground()) {
        const revision = PeerLatency.listRevision()
        if (revision !== this.routeTimingRevision) {
          this.routeTimingRevision = revision
          this.routeRevision++
        }
      }
      if (this.peerOnlineQueryEnabled && Date.now() >= this.nextPeerOnlineRefreshAt) {
        this.refreshSavedConnectionOnlineStates()
      }
      let status: ConnectionStatus = this.syncConnectionState()
      if (status === ConnectionStatus.CONNECTED || status === ConnectionStatus.WAITING_2FA ||
        status === ConnectionStatus.WAITING_PASSWORD || status === ConnectionStatus.WAITING_PEER_APPROVAL) {
        if (this.savePageActive && this.homeTabActive && !this.hasOpenedRemotePage &&
          !RemoteSessionBackgroundTask.isAppBackground()) {
          this.openRemotePage()
        }
      }
      this.statusTimer = setTimeout(poll, 1000)
    }
    poll()
  }

  async openRemotePage(): Promise<void> {
    this.hasOpenedRemotePage = true
    try {
      await RemotePageRoute.open()
    } catch (_error) {
      RustDeskNapi.appendDiagnosticLog('remote-page', 'open=failed')
      if (!this.savePageActive) return
      this.isConnecting = false
      this.connectionStatusText = '无法打开远控页面，请重新点击连接'
      this.connectionStatusColor = RustDeskTheme.ERROR
    }
  }

  syncConnectionState(): ConnectionStatus {
    if (this.preparingAccount) return ConnectionStatus.CONNECTING
    let status: ConnectionStatus = RustDeskNapi.getConnectionStatus() as ConnectionStatus
    RemoteSessionBackgroundTask.syncForConnectionStatus(status)
    this.connectionStatusValue = status
    if (status === ConnectionStatus.CONNECTING) {
      this.connectionStatusText = translate('Connecting...', this.uiLanguage)
      this.connectionStatusColor = RustDeskTheme.WARNING
      this.isConnecting = true
    } else if (status === ConnectionStatus.CONNECTED) {
      this.connectionStatusText = translate('Connected', this.uiLanguage)
      this.connectionStatusColor = RustDeskTheme.SUCCESS
      this.isConnecting = false
    } else if (status === ConnectionStatus.WAITING_2FA) {
      this.connectionStatusText = '需要二次验证'
      this.connectionStatusColor = RustDeskTheme.WARNING
      this.isConnecting = false
    } else if (status === ConnectionStatus.WAITING_PASSWORD || status === ConnectionStatus.WAITING_PEER_APPROVAL) {
      this.connectionStatusText = status === ConnectionStatus.WAITING_PASSWORD ? '需要设备密码' : '等待被控端确认连接'
      this.connectionStatusColor = RustDeskTheme.WARNING
      this.isConnecting = true
    } else if (status === ConnectionStatus.FAILED) {
      let error: string = ConnectionService.getLastConnectionError()
      this.connectionStatusText = error.length > 0 ? error : translate('Connection failed', this.uiLanguage)
      this.connectionStatusColor = RustDeskTheme.ERROR
      this.isConnecting = false
      this.hasOpenedRemotePage = false
    } else {
      this.connectionStatusText = ''
      this.connectionStatusColor = Color.Transparent
      this.isConnecting = false
      this.hasOpenedRemotePage = false
    }
    return status
  }

  @Builder
  buildSunshineEntry() {
    if (this.sunshineAvailable && this.sunshineEnabled) {
      Button() {
        Row({ space: 12 }) {
          Column({ space: 5 }) {
            Text(this.uiLanguage === 'en' ? 'Game streaming · Experiment' : '游戏串流 · 实验')
              .fontSize(17).fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
              .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
              .width('100%').textAlign(TextAlign.Start)
            Text(this.uiLanguage === 'en' ? 'Sunshine · Direct UDP preferred' : 'Sunshine · UDP 直连优先')
              .fontSize(14).fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
              .width('100%').textAlign(TextAlign.Start)
          }
          .layoutWeight(1)
          Text('›').fontSize(25).fontColor(this.isDarkMode ? '#91BDFF' : '#2062CE').accessibilityText('')
        }
        .width('100%').padding({ left: 16, right: 16, top: 12, bottom: 12 })
      }
      .id('sunshine-experiment-entry')
      .width('100%').constraintSize({ minHeight: 64 }).padding(0)
      .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_CARD_DARK : RustDeskTheme.HOME_CARD)
      .border({ width: 1, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
      .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, RustDeskTheme.HOME_CARD_RADIUS, ButtonType.Capsule))
      .onClick(() => {
        const info = (getContext(this) as common.UIAbilityContext).applicationInfo
        if (SunshineExperiment.mayOpen(info.name, info.debug)) {
          router.pushUrl({ url: 'pages/SunshineStreamPage' }).catch(() => {})
        }
      })
    }
  }

  @Builder
  pcSaved(item: SavedConnectionInfo, index: number) {
    Row({ space: 12 }) {
      Image('resource://RAWFILE/pc/device' + (index % 3) + '.svg')
        .width(65).height(49).objectFit(ImageFit.Contain).draggable(false)
      Column({ space: 6 }) {
        Text(this.savedCompactDisplayName(item)).fontSize(15).fontWeight(600).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor(desk(this.isDarkMode).ink)
        Row({ space: 7 }) {
          Row().width(7).height(7).borderRadius(4).backgroundColor(this.peerOnlineStateColor(item.remoteId, item.serverScope ?? ''))
          Text(item.remoteId.replace(/^(\d{3})(\d{3})(\d{3})$/, '$1 $2 $3')).fontSize(13)
            .fontColor(desk(this.isDarkMode).dim).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        this.buildRecentRoute(item)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      DeskButton({ label: '连接', extent: 36, active: !this.isConnecting, action: () => { this.connectSavedConnection(item) } })
      this.buildSavedConnectionMoreButton(item, true)
    }.width('100%').constraintSize({ minHeight: 80 })
      .border({ width: { top: index === 0 ? 0 : 1 }, color: desk(this.isDarkMode).rule })
  }

  @Builder
  pcConnection() {
    Scroll() {
      Column({ space: 18 }) {
        if (this.showUpdateBanner) { this.buildUpdateBanner() }
        if (this.homeTabActive && this.showProConnectionNotice && !this.isUsingPublicServer) {
          this.buildProConnectionNotice()
        }
        Column({ space: 16 }) {
          Row() {
            Text('连接远端').fontSize(19).fontWeight(700).fontColor(desk(this.isDarkMode).ink)
            Blank()
            Row({ space: 6 }) {
              DeskIcon({ name: 'controls', tint: desk(this.isDarkMode).dim, extent: 16 })
              Text('连接选项').fontSize(13).fontWeight(500).fontColor(desk(this.isDarkMode).dim)
              DeskIcon({ name: this.pcOptions ? 'close' : 'down', tint: desk(this.isDarkMode).dim, extent: 14 })
            }.height(32).borderRadius(10).padding({ left: 6, right: 6 }).hoverEffect(HoverEffect.Highlight)
              .onClick(() => { this.getUIContext().animateTo({ duration: 265, curve: Curve.FastOutSlowIn }, () => {
                this.pcOptions = !this.pcOptions
              }) })
          }.width('100%')
          Row({ space: 10 }) {
            Row() {
              DeskIcon({ name: 'pc', tint: desk(this.isDarkMode).dim, extent: 19 })
              TextInput({ text: this.remoteId, placeholder: '输入远端 ID / IP' }).layoutWeight(1)
                .backgroundColor(Color.Transparent).fontSize(15).fontColor(desk(this.isDarkMode).ink)
                .placeholderColor(desk(this.isDarkMode).dim).height(46).maxLength(64)
                .padding({ left: 11, right: 6 }).enterKeyType(EnterKeyType.Go)
                .onChange((value: string) => { this.onRemoteIdChanged(value) })
                .onSubmit(() => { this.onConnect() })
            }.layoutWeight(1).padding({ left: 15 }).height(48).borderRadius(14)
              .border({ width: 1, color: desk(this.isDarkMode).rule }).backgroundColor(desk(this.isDarkMode).well)
            DeskButton({ label: this.isConnecting ? '连接中' : '连接', icon: 'go', tone: 'main', extent: 48,
              active: !this.isConnecting, action: () => { this.onConnect() } })
          }.width('100%')
          if (!this.pcOptions && (this.pcWatch || this.pcRelay)) {
            Text((this.pcWatch ? '仅观看' : '远程控制') + ' · ' + (this.pcRelay ? '强制中继' : '自动选路'))
              .fontSize(13).fontColor(desk(this.isDarkMode).blue).width('100%')
          }
          if (this.pcOptions) {
            this.pcOption('操作方式', 'mouse', '远程控制', '仅观看', this.pcWatch)
            this.pcOption('连接路径', 'wifi', '自动', '强制中继', this.pcRelay)
            Row() {
              DeskButton({ label: '管理连接', extent: 34, icon: 'devices', action: () => { this.pcManage = !this.pcManage } })
              Blank()
              this.buildQuickConnectionMenu()
            }.width('100%')
          }
          if (this.connectionStatusText || this.isConnecting) { this.buildConnectionStatus() }
        }.width('100%').padding(22).borderRadius(21).backgroundColor(desk(this.isDarkMode).paper)
          .border({ width: 1, color: desk(this.isDarkMode).rule })
        if (this.pcManage) {
          DeskButton({ label: '返回精简列表', icon: 'back', action: () => { this.pcManage = false } })
          this.buildSavedConnections()
          this.buildLanDiscovery()
          this.buildSunshineEntry()
        } else {
          Column() {
            Row({ space: 7 }) {
              Text('已保存连接').fontSize(19).fontWeight(700).fontColor(desk(this.isDarkMode).ink)
              Text(this.pcSavedRows().length.toString()).fontSize(13).fontWeight(600)
                .padding({ left: 9, right: 9, top: 3, bottom: 3 }).borderRadius(14)
                .fontColor(desk(this.isDarkMode).blue).backgroundColor(desk(this.isDarkMode).soft)
              Blank()
              DeskButton({ icon: this.savedConnectionSearchExpanded ? 'close' : 'search', tone: 'plain', extent: 34,
                hint: '搜索已保存连接', action: () => { this.toggleSavedConnectionSearch() } })
              DeskButton({ icon: 'plus', tone: 'plain', extent: 34, hint: '添加连接',
                action: () => { this.openNewSavedConnection() } })
            }.width('100%').margin({ bottom: 8 })
            if (this.savedConnectionSearchExpanded) { this.buildSavedConnectionSearchField() }
            if (this.filteredSavedConnectionCount() === 0) {
              Text(this.savedConnectionSearch ? '没有匹配的设备' : '暂无已保存连接')
                .fontSize(14).fontColor(desk(this.isDarkMode).dim).margin({ top: 35, bottom: 25 })
              DeskButton({ label: '查找局域网设备', icon: 'wifi', action: () => { this.pcManage = true } })
            } else {
              ForEach(this.pcSavedRows(), (item: SavedConnectionInfo, i: number) => {
                if (this.routes.multiple(item.id)) {
                  this.buildRouteCard(item, true)
                } else {
                  this.pcSaved(item, i)
                }
              }, (item: SavedConnectionInfo, i: number) =>
                `${item.id}:${i}:${this.savedConnectionsVersion}:${this.peerOnlineStatesVersion}:${this.routeRevision}`)
            }
          }.width('100%').constraintSize({ minHeight: 300 }).padding({ left: 22, right: 22, top: 16, bottom: 10 })
            .backgroundColor(desk(this.isDarkMode).paper).borderRadius(21)
            .border({ width: 1, color: desk(this.isDarkMode).rule })
        }
      }.width('100%').padding({ bottom: 14 })
    }.align(Alignment.Top).height('100%').width('100%').scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  pcOption(title: string, icon: string, first: string, second: string, chosen: boolean) {
    Row({ space: 8 }) {
      DeskIcon({ name: icon, tint: desk(this.isDarkMode).blue })
      Text(title).fontSize(14).fontColor(desk(this.isDarkMode).ink).layoutWeight(1)
      Row() {
        ForEach([first, second], (label: string, i: number) => {
          Text(label).fontSize(13).height(30).padding({ left: 12, right: 12 }).borderRadius(10)
            .fontColor((i === 1) === chosen ? desk(this.isDarkMode).blue : desk(this.isDarkMode).dim)
            .backgroundColor((i === 1) === chosen ? desk(this.isDarkMode).paper : Color.Transparent)
            .onClick(() => {
              if (this.isConnecting || this.preparingAccount) return
              if (this.onPcOptions) this.onPcOptions(icon === 'wifi' ? this.pcWatch : i === 1,
                icon === 'wifi' ? i === 1 : this.pcRelay)
            })
        }, (label: string) => label + chosen.toString())
      }.padding(4).borderRadius(12).backgroundColor(desk(this.isDarkMode).well)
    }.width('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.pcPane) {
        this.pcConnection()
      } else {
      Column() {
        if (this.showUpdateBanner) {
          this.buildUpdateBanner()
        }
        this.buildPageHeader()
        if (this.homeTabActive && this.showProConnectionNotice && !this.isUsingPublicServer) {
          this.buildProConnectionNotice()
        }
        if (this.isWideDeviceLayout()) {
          Column({ space: 14 }) {
            this.buildWideQuickConnect()
            Scroll() {
              Column() {
                this.buildSunshineEntry()
                this.buildSavedConnections()
                this.buildLanDiscovery()
              }
              .width('100%')
              .padding({ bottom: 94 })
            }
            .width('100%')
            .layoutWeight(1)
            .align(Alignment.Top)
            .scrollBar(BarState.Auto)
            .edgeEffect(EdgeEffect.Spring)
          }
          .width('100%')
          .layoutWeight(1)
        } else if (this.pageWidth >= 820 && deviceInfo.deviceType !== 'tablet') {
          Row({ space: 18 }) {
            Scroll() {
              Column() {
                this.buildConnectionForm()
                this.buildSunshineEntry()
              }
              .width('100%')
              .padding({ bottom: 94 })
            }
            .layoutWeight(0.9)
            .height('100%')
            .align(Alignment.Top)
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)

            Scroll() {
              Column() {
                this.buildSavedConnections()
                this.buildLanDiscovery()
              }
              .width('100%')
              .padding({ bottom: 94 })
            }
            .layoutWeight(1.3)
            .height('100%')
            .align(Alignment.Top)
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
          }
          .width('100%')
          .layoutWeight(1)
          .alignItems(VerticalAlign.Top)
        } else {
          Scroll() {
            Column({ space: 14 }) {
              this.buildConnectionForm()
              this.buildSunshineEntry()
              this.buildSavedConnections()
              this.buildLanDiscovery()
            }
            .width('100%')
            .padding({ bottom: 94 })
          }
          .width('100%')
          .layoutWeight(1)
          .align(Alignment.Top)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: this.pageWidth >= 820 ? 32 : RustDeskTheme.PAGE_PADDING, right: this.pageWidth >= 820 ? 32 : RustDeskTheme.PAGE_PADDING })
      .alignItems(HorizontalAlign.Center)

      }
      if (this.isWideDeviceLayout() && this.tabletEditorVisible) {
        Row() {
          Column()
            .layoutWeight(1)
            .height('100%')
            .backgroundColor('#44000000')
            .onClick(() => { this.setTabletEditorVisible(false) })
          Scroll() {
            Column() {
              this.buildConnectionForm()
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 20, bottom: 94 })
          }
          .width(Math.min(440, this.pageWidth * (this.pcPane ? 0.96 : 0.48)))
          .height('100%')
          .align(Alignment.Top)
          .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
          .scrollBar(BarState.Auto)
        }
        .width('100%')
        .height('100%')
        .zIndex(8)
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: 40 }))
          .animation({ duration: 240, curve: Curve.EaseInOut }))
      }

      if (this.saveTipVisible) {
        Text(translate('已保存', this.uiLanguage))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.isDarkMode ? '#DCEBFF' : '#215FAE')
          .padding({ left: 24, right: 24, top: 12, bottom: 12 })
          .backgroundColor(this.isDarkMode ? '#EE243448' : '#F2E5F0FF')
          .border({ width: 1, color: this.isDarkMode ? '#557B9BC1' : '#AAC7DFFF' })
          .borderRadius(22)
          .shadow({ radius: 12, color: '#18000000', offsetY: 3 })
          .opacity(this.saveTipOpacity)
          .translate({ y: this.saveTipOffsetY })
          .zIndex(30)
          .hitTestBehavior(HitTestMode.None)
          .accessibilityText(translate('连接已保存', this.uiLanguage))
      }

      if (this.savedChoices.length > 0 || this.showRenameConnectionDialog || this.showGroupNameDialog || this.showGroupPicker ||
        this.showBackupPasswordDialog || this.showImportPreviewDialog) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#66000000')
          .onClick(() => {
            this.closeAllDialogs()
          })
          .zIndex(10)

        if (this.savedChoices.length > 0) {
          this.buildSavedChoiceDialog()
        } else if (this.showRenameConnectionDialog) {
          this.buildRenameConnectionDialog()
        } else if (this.showGroupNameDialog) {
          this.buildGroupNameDialog()
        } else if (this.showGroupPicker) {
          this.buildGroupPickerDialog()
        } else if (this.showBackupPasswordDialog) {
          this.buildBackupPasswordDialog()
        } else if (this.showImportPreviewDialog) {
          this.buildImportPreviewDialog()
        }
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((oldValue: Area, newValue: Area) => {
      // IME resizing must not turn a portrait tablet into the landscape layout.
      const nextWidth: number = newValue.width as number
      const nextHeight: number = newValue.height as number
      this.pageFullHeight = Math.abs(nextWidth - this.pageWidth) > 32 ?
        nextHeight : Math.max(this.pageFullHeight, nextHeight)
      this.pageWidth = newValue.width as number
    })
  }

  isWideDeviceLayout(): boolean {
    if (this.pcPane) return true
    if (this.pageWidth < 820) return false
    return deviceInfo.deviceType === '2in1' || deviceInfo.deviceType === 'pc' ||
      deviceInfo.deviceType === 'desktop' ||
      (deviceInfo.deviceType === 'tablet' && this.pageWidth > this.pageFullHeight)
  }

  savedDeviceCardWidth(): string {
    if (!this.isWideDeviceLayout()) return '100%'
    return this.pageWidth >= 1440 ? '32%' : '49%'
  }

  setTabletEditorVisible(visible: boolean): void {
    if (visible) this.connectionFormExpanded = true
    this.getUIContext().animateTo({ duration: 240, curve: Curve.EaseInOut }, () => {
      this.tabletEditorVisible = visible
    })
  }

  @Builder
  buildWideQuickConnect() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text(translate('连接远端', this.uiLanguage))
          .fontSize(20)
          .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
          .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
        Blank()
        this.buildQuickConnectionMenu()
      }
      .width('100%')
      .constraintSize({ minHeight: 38 })
      this.buildRemoteIdInput()
      this.buildQuickConnectionToggle()
      if (this.connectionFormExpanded) {
        Column() { this.buildPerformancePresetSelector() }
          .width(Math.min(360, this.pageWidth * 0.45)).align(Alignment.Start)
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -8 }))
            .animation({ duration: 220, curve: Curve.EaseInOut }))
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_CARD_DARK : RustDeskTheme.HOME_CARD)
    .border({ width: 1, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
    .borderRadius(RustDeskTheme.HOME_CARD_RADIUS)
  }

  @Builder
  buildPageHeader() {
    Row() {
      Column({ space: 4 }) {
        Text(translate('App Name', this.uiLanguage))
          .fontSize(this.pageWidth >= 820 ? 34 : 30)
          .wordBreak(WordBreak.BREAK_ALL)
          .fontWeight(RustDeskTheme.FONT_WEIGHT_BOLD)
          .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
          .width('100%')
        Text(translate('轻松连接并控制你的远端设备', this.uiLanguage))
          .fontSize(14)
          .fontColor(this.isDarkMode ? '#B7C0CF' : RustDeskTheme.TEXT_SECONDARY)
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Row({ space: 7 }) {
        Circle()
          .width(8)
          .height(8)
          .fill(this.isUsingPublicServer || this.customServerHint.length > 0 ? RustDeskTheme.SUCCESS : RustDeskTheme.WARNING)
        Text(translate(this.isUsingPublicServer ? '公共网络' : '自建网络', this.uiLanguage))
          .fontSize(12)
          .fontColor(this.isDarkMode ? '#D6DCE7' : RustDeskTheme.TEXT_SECONDARY)
      }
      .constraintSize({ minHeight: 34 }).padding({ top: 6, bottom: 6 })
      .padding({ left: 12, right: 12 })
      .backgroundColor(this.isDarkMode ? '#263142' : '#F7FAFF')
      .border({ width: 1, color: this.isDarkMode ? '#364256' : '#DFE7F2' })
      .borderRadius(12)
    }
    .width('100%')
    .constraintSize({ minHeight: this.pageWidth >= 820 ? 116 : 112 })
    .padding({ top: 28, bottom: 16 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  buildConnectionForm() {
    Column({ space: 10 }) {
      Row() {
        Text(translate('连接远端', this.uiLanguage))
          .fontSize(20)
          .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
          .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
        Blank()
        if (this.isWideDeviceLayout()) {
          Button(translate('关闭 ×', this.uiLanguage))
            .constraintSize({ minHeight: 34 }).fontSize(14).backgroundColor(Color.Transparent)
            .fontColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
            .onClick(() => { this.setTabletEditorVisible(false) })
            .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
        } else {
          this.buildQuickConnectionMenu()
        }
      }
      .width('100%')
      .constraintSize({ minHeight: 38 })

      this.buildRemoteIdInput()
      this.buildQuickConnectionToggle()
      if (this.connectionFormExpanded) {
        Column({ space: 10 }) {
          this.buildPerformancePresetSelector()
          this.buildPasswordInput()
          this.buildRemoteSecurityOptions()
          if (this.connectionStatusText.length > 0) {
            this.buildConnectionStatus()
          }
          if (!this.isUsingPublicServer && this.customServerHint.length > 0) {
            this.buildCustomServerIndicator()
          }
        }
        .width('100%')
        .transition(TransitionEffect.OPACITY
          .combine(TransitionEffect.translate({ y: -8 }))
          .animation({ duration: 220, curve: Curve.EaseInOut }))
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_CARD_DARK : RustDeskTheme.HOME_CARD)
    .border({ width: 1, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
    .borderRadius(RustDeskTheme.HOME_CARD_RADIUS)
    .shadow({ radius: 18, color: this.isDarkMode ? RustDeskTheme.HOME_SHADOW_DARK : RustDeskTheme.HOME_SHADOW, offsetX: 0, offsetY: 5 })
    .margin({ bottom: 4 })
  }

  @Builder
  buildQuickConnectionToggle() {
    Row({ space: 8 }) {
    Button() {
      Image(this.connectionFormExpanded ? $r('app.media.group_chevron_up') : $r('app.media.group_chevron_down'))
        .width(12).height(12).objectFit(ImageFit.Contain)
    }.width(this.savedHeaderButtonSize()).height(this.savedHeaderButtonSize()).padding(0)
      .backgroundColor(this.selectedControlBackground())
      .responseRegion({ x: -(this.savedHeaderHitSize() - this.savedHeaderButtonSize()) / 2,
        y: -(this.savedHeaderHitSize() - this.savedHeaderButtonSize()) / 2,
        width: this.savedHeaderHitSize(), height: this.savedHeaderHitSize() })
      .accessibilityText(translate(this.connectionFormExpanded ? '收起连接选项' : '连接选项', this.uiLanguage))
      .onClick(() => { this.setConnectionFormExpanded(!this.connectionFormExpanded) })
      .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
      Text(translate(this.connectionFormExpanded ? '收起连接选项' : '连接选项', this.uiLanguage))
        .fontSize(12).fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
        .layoutWeight(1).wordBreak(WordBreak.BREAK_ALL)
        .onClick(() => { this.setConnectionFormExpanded(!this.connectionFormExpanded) })
    }.width('100%').constraintSize({ minHeight: 32 }).alignItems(VerticalAlign.Center)
  }

  @Builder
  buildQuickConnectionMenu() {
    Button('⋯')
      .width(44).height(40).fontSize(24).padding(0)
      .fontColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
      .backgroundColor(Color.Transparent)
      .bindMenu([
        { value: translate('添加到已保存连接', this.uiLanguage),
          action: () => { this.openNewSavedConnection(true) } },
        { value: translate(this.connectionFormExpanded && !this.isWideDeviceLayout() ? '收起连接选项' : '连接选项', this.uiLanguage),
          action: () => {
            if (this.isWideDeviceLayout()) this.setTabletEditorVisible(true)
            else this.setConnectionFormExpanded(!this.connectionFormExpanded)
          } },
        { value: translate('文件传输', this.uiLanguage), action: () => { this.onConnect(true) } }
      ], { placement: Placement.BottomRight, enableArrow: true })
      .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
  }

  @Builder
  buildProConnectionNotice() {
    Column({ space: 6 }) {
      Text(translate('当前 Server Pro 账号仅用于地址簿。重新登录并勾选连接认证后，才能用账号申请连接权限。', this.uiLanguage))
        .width('100%')
        .fontSize(13)
        .fontColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
      Row({ space: 8 }) {
        Button(translate('保持现状', this.uiLanguage))
          .fontSize(13)
          .fontColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
          .backgroundColor(Color.Transparent)
          .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
          .onClick(() => {
            ApiConnectionPolicy.noticeShown()
            this.showProConnectionNotice = false
          })
        Button(translate('前往验证', this.uiLanguage))
          .fontSize(13).fontColor(Color.White).backgroundColor(RustDeskTheme.ACCENT)
          .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
          .enabled(!this.isConnecting && !this.preparingAccount)
          .onClick(() => {
            ApiConnectionPolicy.noticeShown()
            this.showProConnectionNotice = false
            this.proVerificationController.open()
          })
      }.width('100%').justifyContent(FlexAlign.End)
    }
    .width('100%')
    .padding({ left: 12, right: 6, top: 8, bottom: 8 })
    .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT)
    .borderRadius(12)
    .margin({ bottom: 8 })
    .onVisibleAreaChange([0.5], (visible: boolean, ratio: number) => {
      if (visible && ratio >= 0.5) ApiConnectionPolicy.noticeShown()
    })
  }

  @Builder
  buildUpdateBanner() {
    Row() {
      Text(translate('Download new version', this.uiLanguage))
        .fontSize(RustDeskTheme.FONT_SIZE_SMALL)
        .fontColor(Color.White)
        .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
    }
    .width('100%')
    .padding(12)
    .backgroundColor('#FF4081')
    .alignItems(VerticalAlign.Center)
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      router.pushUrl({ url: 'pages/SettingsPage' })
    })
  }

  @Builder
  buildConnectionStatus() {
    Row() {
      Circle()
        .width(8)
        .height(8)
        .fill(this.connectionStatusColor)
      Text(translate(this.connectionStatusText, this.uiLanguage))
        .fontSize(14)
        .fontColor(this.connectionStatusColor)
        .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
        .margin({ left: 6 })

      if (this.connectionStatusValue === ConnectionStatus.FAILED) {
        Button(translate('Retry', this.uiLanguage))
          .fontSize(12)
          .fontColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
          .backgroundColor(Color.Transparent)
          .margin({ left: 12 })
          .onClick(() => {
            this.onConnect()
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
      }

      if (this.connectionStatusValue === ConnectionStatus.CONNECTED) {
        Button(translate('Disconnect', this.uiLanguage))
          .fontSize(12)
          .fontColor(RustDeskTheme.ERROR)
          .backgroundColor(Color.Transparent)
          .margin({ left: 12 })
          .onClick(() => {
            ConnectionService.disconnect()
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 38 })
    .padding({ left: 12, right: 8 })
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
    .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
  }

  @Builder
  buildRemoteIdInput() {
    Column() {
      Row() {
        Stack({ alignContent: Alignment.End }) {
          TextInput({ placeholder: translate('远端 ID / IP', this.uiLanguage), text: this.remoteId })
            .type(InputType.Normal)
            .enterKeyType(EnterKeyType.Go)
            .onSubmit(() => { this.onConnect() })
            .fontSize(18)
            .fontWeight(RustDeskTheme.FONT_WEIGHT_BOLD)
            .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_PRIMARY_DARK : RustDeskTheme.ID_COLOR)
            .placeholderColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
            .width('100%')
            .height(this.connectionEditButtonHeight())
            .padding({ left: 10, right: 44 })
            .backgroundColor(Color.Transparent)
            .onFocus(() => { this.focusedConnectionField = 'id' })
            .onBlur(() => { this.focusedConnectionField = '' })
            .onChange((value: string) => {
              this.onRemoteIdChanged(value)
            })

          if (!this.isIdEmpty) {
            Button({ type: ButtonType.Circle }) {
              Text('✕')
                .fontSize(14)
                .fontColor(Color.White)
            }
            .width(24)
            .height(24)
            .responseRegion({ x: -10, y: -10, width: 44, height: 44 })
            .margin({ right: 10 })
            .backgroundColor(RustDeskTheme.DARK_GRAY)
            .onClick(() => {
                this.onRemoteIdChanged('')
            })
            .transition(TransitionEffect.OPACITY)
        .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 12, ButtonType.Circle))
          }
        }
        .layoutWeight(1)
        .height(this.connectionEditButtonHeight())

        Button() {
          Image($r('app.media.connect_arrow'))
            .width(22)
            .height(22)
            .objectFit(ImageFit.Contain)
        }
        .width(this.connectionEditButtonHeight())
        .height(this.connectionEditButtonHeight())
        .responseRegion({ x: -2, y: -2, width: this.connectionEditButtonHeight() + 4,
          height: this.connectionEditButtonHeight() + 4 })
        .padding(0)
        .borderRadius(12)
        .backgroundColor(RustDeskTheme.ACCENT)
        .onClick(() => {
          this.onConnect()
        })
        .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
      }
      .padding({ left: 6, right: 4 })
      .height(this.connectionEditButtonHeight() + 8)
      .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
      .border({ width: 1, color: this.connectionInputBorder('id') })
      .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
      .alignItems(VerticalAlign.Center)
      .shadow({
        radius: 8,
        color: this.isDarkMode ? '#00000030' : '#10345A84',
        offsetX: 0,
        offsetY: 2
      })
    }
    .width('100%')
  }

  @Builder
  buildConnectionNameInput() {
    TextInput({ placeholder: translate('连接名称（可选）', this.uiLanguage), text: this.connectionName })
      .type(InputType.Normal)
      .fontSize(RustDeskTheme.FONT_SIZE_BODY)
      .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
      .placeholderColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
      .width('100%')
      .height(readableInputHeight(48, this.uiFontScale, 18))
      .padding({ left: 16, right: 16 })
      .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
      .border({ width: 1, color: this.connectionInputBorder('name') })
      .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
      .onFocus(() => { this.focusedConnectionField = 'name' })
      .onBlur(() => { this.focusedConnectionField = '' })
      .onChange((value: string) => {
        this.connectionName = value
      })
  }

  @Builder
  buildConnectionGroupSelector() {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(translate('保存到分组', this.uiLanguage))
          .fontSize(12)
          .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
        Text(this.selectedGroupId.length === 0 ? translate('未分组', this.uiLanguage) : this.groupNameForId(this.selectedGroupId))
          .fontSize(14)
          .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
          .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
          .wordBreak(WordBreak.BREAK_ALL)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Button(translate('选择', this.uiLanguage))
        .constraintSize({ minHeight: 32 })
        .fontSize(12)
        .fontColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
        .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT)
        .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
        .onClick(() => {
          this.openGroupPickerForForm()
        })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))

      Button(translate('+ 分组', this.uiLanguage))
        .constraintSize({ minHeight: 32 })
        .fontSize(12)
        .fontColor(Color.White)
        .backgroundColor(RustDeskTheme.ACCENT)
        .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
        .onClick(() => {
          this.openNewGroupDialog(true)
        })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 14, right: 8 })
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
    .border({ width: 1, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
    .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  buildPasswordInput() {
    Column({ space: 8 }) {
      if (this.hasSavedConnectionPassword()) {
        Text(translate('密码已保存', this.uiLanguage)).fontSize(14)
          .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY).width('100%')
      }
      TextInput({ placeholder: translate(this.hasSavedConnectionPassword() ?
        '本次连接密码（留空使用已保存密码）' : 'Password', this.uiLanguage), text: this.password })
        .type(InputType.Password).showPasswordIcon(true).fontSize(RustDeskTheme.FONT_SIZE_BODY)
        .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
        .placeholderColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
        .width('100%').height(readableInputHeight(48, this.uiFontScale, 18)).padding({ left: 16, right: 16 })
        .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
        .border({ width: 1, color: this.connectionInputBorder('password') }).borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
        .onFocus(() => { this.focusedConnectionField = 'password' }).onBlur(() => { this.focusedConnectionField = '' })
        .onChange((value: string) => { this.password = value; this.passwordEditMode = value.length > 0 ? 'replace' : 'keep' })
      if (this.hasSavedConnectionPassword()) {
        Text(translate('已保存密码不会回填；更换或清除请在“更多 → 修改连接”中操作。', this.uiLanguage))
          .fontSize(12).fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY).width('100%')
      }
    }.width('100%')
  }

  onLanForeground(): void {
    if (this.savePageActive && this.homeTabActive && this.lanExpanded && !RemoteSessionBackgroundTask.isAppBackground()) {
      this.refreshLanDiscovery()
    }
  }

  onLanTabChanged(): void {
    if (this.homeTabActive) this.refreshRouteDirectory()
    else this.routeConfig?.close()
    if (!this.homeTabActive) this.latencyDialog?.close()
    if (!this.homeTabActive) this.quickDialog?.close()
    if (!this.homeTabActive) this.stopLanDiscovery()
    else if (this.savePageActive && this.lanExpanded && !RemoteSessionBackgroundTask.isAppBackground()) {
      this.refreshLanDiscovery()
    }
  }

  stopLanDiscovery(): void {
    this.lanScanEpoch++
    this.lanDiscovery.cancel()
    this.lanScanning = false
    this.lanPeers = []
    this.lanStatus = 'ready'
  }

  async refreshLanDiscovery(): Promise<void> {
    if (!this.savePageActive || !this.homeTabActive || !this.lanExpanded || RemoteSessionBackgroundTask.isAppBackground()) return
    const epoch: number = ++this.lanScanEpoch
    this.lanPeers = []
    this.lanStatus = 'scanning'
    this.lanScanning = true
    const result: LanScanResult = await this.lanDiscovery.scan((peers: LanDiscoveryPeer[]) => {
      if (epoch === this.lanScanEpoch && this.savePageActive && this.homeTabActive && !RemoteSessionBackgroundTask.isAppBackground()) {
        this.lanPeers = peers
      }
    })
    if (epoch !== this.lanScanEpoch || !this.savePageActive) return
    this.lanScanning = false
    this.lanPeers = result.peers
    this.lanStatus = result.status
    this.lanNextNetworkCheck = Date.now() + 5000
  }

  async checkLanNetwork(): Promise<void> {
    this.lanNetworkCheckBusy = true
    const epoch: number = this.lanScanEpoch
    const current: boolean = await this.lanDiscovery.isCurrentNetwork()
    this.lanNetworkCheckBusy = false
    this.lanNextNetworkCheck = Date.now() + 5000
    if (epoch === this.lanScanEpoch && this.savePageActive && !current) {
      this.lanDiscovery.cancel()
      this.lanPeers = []
      this.lanStatus = 'network_changed'
      RustDeskNapi.appendDiagnosticLog('lan-discovery', 'results_cleared reason=network_changed')
    }
  }

  lanStatusText(): string {
    if (this.lanStatus === 'scanning') return '正在搜索局域网设备…'
    if (this.lanStatus === 'no_network') return '请连接 Wi-Fi 或有线局域网后刷新'
    if (this.lanStatus === 'network_changed') return '网络已变化，请重新搜索'
    if (this.lanStatus === 'error') return '搜索失败，请检查网络后重试'
    if (this.lanStatus === 'cancelled') return '搜索已停止，请重新搜索'
    if (this.lanStatus === 'complete') return '未发现设备，请确认远端已开启局域网发现'
    return '点击刷新以搜索局域网设备'
  }

  async connectLanPeer(peer: LanDiscoveryPeer, direct: boolean): Promise<void> {
    if (!this.savePageActive || !this.homeTabActive || !await this.lanDiscovery.isCurrentNetwork()) {
      this.lanDiscovery.cancel()
      this.lanPeers = []
      this.lanStatus = 'network_changed'
      RustDeskNapi.appendDiagnosticLog('lan-discovery', 'connect_blocked reason=network_changed')
      return
    }
    // Never associate a broadcast result with a stored password or security policy.
    const draft: SavedConnectionDraft = SavedConnectionEditing.empty()
    draft.remoteId = direct ? peer.address : peer.id
    draft.name = peer.hostname
    const request: SavedConnectionRequest = { draft: draft, savedId: '', serverScope: this.currentConnectionScope(),
      lanDiscovery: true }
    RustDeskNapi.appendDiagnosticLog('lan-discovery', direct ? 'connect_requested mode=direct_ip' : 'connect_requested mode=peer_id')
    this.onConnect(false, request)
  }

  @Builder
  buildLanDiscovery() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Button() {
          Image(this.lanExpanded ? $r('app.media.group_chevron_up') : $r('app.media.group_chevron_down'))
            .width(12).height(12).objectFit(ImageFit.Contain)
        }
        .width(this.savedHeaderButtonSize()).height(this.savedHeaderButtonSize()).padding(0)
        .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT)
        .borderRadius(8)
        .accessibilityText(translate(this.lanExpanded ? '收起局域网设备' : '展开局域网设备', this.uiLanguage))
        .onClick(() => {
          this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseInOut }, () => {
            this.lanExpanded = !this.lanExpanded
          })
          if (this.lanExpanded) this.refreshLanDiscovery()
          else this.stopLanDiscovery()
        })
        .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
        Text(translate('局域网设备', this.uiLanguage))
          .fontSize(20).fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
          .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY).layoutWeight(1)
        Text(`${this.lanPeers.length}`).fontSize(12)
          .fontColor(this.selectedControlText()).padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .backgroundColor(this.selectedControlBackground()).borderRadius(9)
        Button(translate(this.lanScanning ? '搜索中' : '刷新', this.uiLanguage))
          .fontSize(14).fontColor(this.selectedControlText())
          .backgroundColor(this.selectedControlBackground()).borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
          .constraintSize({ minHeight: 40 }).enabled(!this.lanScanning && this.lanExpanded)
          .onClick(() => { this.refreshLanDiscovery() })
          .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
      }.width('100%').alignItems(VerticalAlign.Center)
      if (this.lanExpanded) {
        Column({ space: 8 }) {
          Text(translate('发现设备不代表已验证身份，请确认设备后再连接', this.uiLanguage))
            .fontSize(12).fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
            .width('100%')
          if (this.lanPeers.length === 0) {
            Text(translate(this.lanStatusText(), this.uiLanguage)).fontSize(13)
              .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
              .width('100%').padding({ top: 12, bottom: 12 })
          } else {
            ForEach(this.lanPeers, (peer: LanDiscoveryPeer) => {
              this.buildLanPeer(peer)
            }, (peer: LanDiscoveryPeer) => `${peer.id}|${peer.address}`)
          }
        }
        .width('100%')
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -8 }))
          .animation({ duration: 240, curve: Curve.EaseInOut }))
      }
    }
    .width('100%').padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_CARD_DARK : RustDeskTheme.HOME_CARD)
    .border({ width: 1, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
    .borderRadius(RustDeskTheme.HOME_CARD_RADIUS)
    .shadow({ radius: 18, color: this.isDarkMode ? RustDeskTheme.HOME_SHADOW_DARK : RustDeskTheme.HOME_SHADOW, offsetX: 0, offsetY: 5 })
    .margin({ bottom: 8 })
  }

  @Builder
  buildLanPeer(peer: LanDiscoveryPeer) {
    Row({ space: 8 }) {
      Column() {
        Image($r('app.media.remote_menu_screens')).width(20).height(20)
          .fillColor(this.selectedControlText()).objectFit(ImageFit.Contain)
      }
      .width(36).height(36).justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      .backgroundColor(this.selectedControlBackground()).borderRadius(10)
      Column({ space: 3 }) {
        Text(peer.hostname.length > 0 ? peer.hostname : peer.id).fontSize(15)
          .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
          .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY).width('100%')
          .wordBreak(WordBreak.BREAK_ALL)
        Text(`${peer.id} · ${peer.address}${peer.platform.length > 0 ? ' · ' + peer.platform : ''} · ${translate('本次搜索发现', this.uiLanguage)}`)
          .fontSize(12).fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
          .width('100%').wordBreak(WordBreak.BREAK_ALL)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Button(translate('连接', this.uiLanguage)).fontSize(14).fontColor(this.selectedControlText())
        .backgroundColor(this.selectedControlBackground()).borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
        .constraintSize({ minHeight: 40 }).onClick(() => { this.connectLanPeer(peer, false) })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
      Button('⋯').fontSize(22).fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_SECONDARY)
        .width(40).height(40).padding(0).backgroundColor(Color.Transparent)
        .accessibilityText(translate('更多选项', this.uiLanguage))
        .bindMenu([
          { value: translate('IP 直连（需远端开启直接 IP 访问）', this.uiLanguage), action: () => { this.connectLanPeer(peer, true) } },
          { value: translate('查看完整信息', this.uiLanguage), action: () => {
            this.showFullText(`${peer.hostname}\n${peer.id}\n${peer.address}\n${peer.platform}`)
          } }
        ])
    }
    .width('100%').padding({ top: 8, bottom: 8 })
    .border({ width: { bottom: 1 }, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
  }

  @Builder
  buildSavedConnections() {
    Column({ space: this.savedConnectionViewMode === 'compact' ? 6 : 8 }) {
      Flex({ direction: FlexDirection.Row, wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
      Row() {
        Button() {
          Image(this.savedConnectionsExpanded ?
            $r('app.media.group_chevron_up') : $r('app.media.group_chevron_down'))
            .width(12)
            .height(12)
            .objectFit(ImageFit.Contain)
        }
          .width(this.savedHeaderButtonSize())
          .height(this.savedHeaderButtonSize())
          .responseRegion({ x: -(this.savedHeaderHitSize() - this.savedHeaderButtonSize()) / 2,
            y: -(this.savedHeaderHitSize() - this.savedHeaderButtonSize()) / 2,
            width: this.savedHeaderHitSize(), height: this.savedHeaderHitSize() })
          .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT)
          .borderRadius(8)
          .padding(0)
          .onClick(() => {
            this.toggleSavedConnectionsExpanded()
          })
        .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
        Flex({ direction: FlexDirection.Row, alignItems: ItemAlign.Center }) {
          Text(translate('已保存连接', this.uiLanguage))
            .fontSize(20)
            .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
            .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
            .wordBreak(WordBreak.BREAK_ALL)
            .flexShrink(1)
          Text(translate(`${this.savedCardCount()}`, this.uiLanguage))
            .fontSize(12)
            .fontColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT)
            .borderRadius(9)
            .margin({ left: 8 })
            .flexShrink(0)
        }
        .layoutWeight(1)
        .margin({ left: 8, right: 16 })
        this.buildSavedConnectionViewSelector()
        Button() {
          Stack({ alignContent: Alignment.Center }) {
            Row().width(12).height(2).borderRadius(1).backgroundColor(this.selectedControlText())
            Row().width(2).height(12).borderRadius(1).backgroundColor(this.selectedControlText())
          }.width(16).height(16)
        }
          .width(this.savedHeaderButtonSize()).height(this.savedHeaderButtonSize()).padding(0).margin({ left: 8 })
          .responseRegion({ x: -(this.savedHeaderHitSize() - this.savedHeaderButtonSize()) / 2,
            y: -(this.savedHeaderHitSize() - this.savedHeaderButtonSize()) / 2,
            width: this.savedHeaderHitSize(), height: this.savedHeaderHitSize() })
          .enabled(!this.savingConnection)
          .fontColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
          .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT)
          .accessibilityText(translate('新增连接', this.uiLanguage))
          .onClick(() => { this.openNewSavedConnection() })
          .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
      }
      .width(this.isWideDeviceLayout() ? '35%' : '100%')
      .flexShrink(0)
      .constraintSize({ minHeight: this.savedHeaderRowMinHeight() })

      Column({ space: 8 }) {
        Row({ space: 8 }) {
          if (this.savedConnectionSearchExpanded) {
            Row() {
              this.buildSavedConnectionSearchField()
            }
            .layoutWeight(1)
          } else {
            Row() {
              this.buildSavedConnectionSort()
            }
            .layoutWeight(1)
          }
          if (!this.savedToolbarStacked()) {
            if (!this.savedConnectionSearchExpanded) {
              this.buildSavedConnectionSearchToggle()
            }
            this.buildSavedConnectionManagementActions()
          }
        }
        .width('100%')
        if (this.savedToolbarStacked()) {
          Row({ space: 8 }) {
            if (!this.savedConnectionSearchExpanded) {
              this.buildSavedConnectionSearchToggle()
            }
            this.buildSavedConnectionManagementActions()
          }
          .width('100%')
          .justifyContent(FlexAlign.End)
        }
      }
      .width(this.isWideDeviceLayout() ? '65%' : '100%')
      .flexShrink(0)
      .margin({ top: 4, bottom: 2 })
      }
      .width('100%')

      if (this.savedConnectionsExpanded) {
        Column({ space: this.savedConnectionViewMode === 'compact' ? 4 : 8 }) {
          if (this.savedConnectionsLoadState !== 'ready') {
            Column({ space: 8 }) {
              Text(translate(this.savedConnectionsLoadState === 'failed' ?
                '连接列表读取失败，原数据已保留' : '正在读取已保存的连接…', this.uiLanguage))
                .fontSize(14)
                .fontColor(this.isDarkMode ? '#D6DCE7' : RustDeskTheme.TEXT_PRIMARY)
              if (this.savedConnectionsLoadState === 'failed') {
                Text(translate('重试', this.uiLanguage))
                  .fontColor(RustDeskTheme.ACCENT)
                  .padding(8)
                  .onClick(() => { this.loadSavedConnections() })
              }
            }
            .width('100%')
            .height(112)
            .justifyContent(FlexAlign.Center)
          } else if (this.savedConnections.length === 0 && this.connectionGroups.length === 0) {
            Column({ space: 8 }) {
              Text(translate('暂无保存的连接', this.uiLanguage))
                .fontSize(15)
                .fontColor(this.isDarkMode ? '#D6DCE7' : RustDeskTheme.TEXT_PRIMARY)
              Text(translate('可先创建分组，再保存连接', this.uiLanguage))
                .fontSize(12)
                .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
            }
            .width('100%')
            .height(112)
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
            .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
            .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
          } else if (this.filteredSavedConnectionCount() === 0) {
            Column({ space: 6 }) {
              Text(translate('未找到匹配的设备', this.uiLanguage))
                .fontSize(15)
                .fontColor(this.isDarkMode ? '#D6DCE7' : RustDeskTheme.TEXT_PRIMARY)
              Text(translate('可按设备名称或远端 ID 搜索', this.uiLanguage))
                .fontSize(12)
                .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
            }
            .width('100%')
            .height(88)
            .justifyContent(FlexAlign.Center)
            .alignItems(HorizontalAlign.Center)
            .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
            .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
          } else {
            if (this.savedConnections.length > 0) {
              Row({ space: 8 }) {
                Text(translate('服务器延迟与设备状态', this.uiLanguage)).layoutWeight(1).fontSize(13)
                  .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
                Button(translate('快速检测', this.uiLanguage)).id('saved-quick-check')
                  .fontSize(14).height(this.savedToolbarButtonHeight()).fontColor(this.selectedControlText())
                  .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT)
                  .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
                  .onClick(() => {
                    this.latencyOpened = true
                    this.quickDialog.open()
                  })
              }.width('100%')
            }
            if (this.connectionsForGroup('').length > 0) {
              this.buildSavedConnectionGroup('', '未分组', this.ungroupedExpanded, false)
            }

            ForEach(this.connectionGroups, (group: SavedConnectionGroup) => {
              if (this.shouldShowSavedConnectionGroup(group.id)) {
                this.buildSavedConnectionGroup(group.id, group.name, group.expanded, true)
              }
            }, (group: SavedConnectionGroup) =>
              `${group.id}-${this.savedConnectionsVersion}-${this.savedConnectionSearch}`)
          }
          if (this.peerOnlineQueryEnabled && this.savedConnections.length > 0 &&
            this.filteredSavedConnectionCount() > 0) {
            this.buildConnectionStatusLegend()
          }
        }
        .width('100%')
        .transition(TransitionEffect.OPACITY
          .combine(TransitionEffect.translate({ y: -8 }))
          .animation({ duration: 240, curve: Curve.EaseInOut }))
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: this.savedConnectionViewMode === 'compact' ? 10 : 12,
      bottom: this.savedConnectionViewMode === 'compact' ? 8 : 12 })
    .onAreaChange((_oldArea: Area, area: Area) => {
      this.savedConnectionsContentWidth = Math.max(0, (area.width as number) - 28)
    })
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_CARD_DARK : RustDeskTheme.HOME_CARD)
    .border({ width: 1, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
    .borderRadius(RustDeskTheme.HOME_CARD_RADIUS)
    .shadow({ radius: 18, color: this.isDarkMode ? RustDeskTheme.HOME_SHADOW_DARK : RustDeskTheme.HOME_SHADOW, offsetX: 0, offsetY: 5 })
    .margin({ bottom: 8 })
  }

  @Builder
  buildSavedConnectionSearchField() {
    Row({ space: 0 }) {
      Search({ value: this.savedConnectionSearch, placeholder: translate('搜索名称或远端 ID', this.uiLanguage) })
        .layoutWeight(1)
        .height(this.savedToolbarButtonHeight())
        .textFont({ size: 14 })
        .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
        .placeholderColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
        .backgroundColor(Color.Transparent)
        .onChange((value: string) => { this.savedConnectionSearch = value })
      Button() {
        Image($r('app.media.glass_chevron')).width(14).height(14)
          .rotate({ angle: 180 })
          .fillColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
      }
      .width(36).height(this.savedToolbarButtonHeight()).padding(0)
      .responseRegion({ x: -4, y: 0, width: 44, height: this.savedToolbarButtonHeight() })
      .backgroundColor(Color.Transparent)
      .accessibilityText(translate('收起', this.uiLanguage) + ' ' + translate('搜索', this.uiLanguage))
      .onClick(() => { this.toggleSavedConnectionSearch() })
      .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
    }
    .width('100%')
    .height(this.savedToolbarButtonHeight())
    .padding({ right: 4 })
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
    .border({ width: 1, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
    .borderRadius(this.roundedRectButtons ? 12 : this.savedToolbarButtonHeight() / 2)
    .transition(TransitionEffect.OPACITY
      .combine(TransitionEffect.translate({ x: -8 }))
      .animation({ duration: 200, curve: Curve.EaseInOut }))
  }

  @Builder
  buildSavedConnectionSearchToggle() {
    Button(translate('搜索', this.uiLanguage))
      .width(this.savedToolbarSearchButtonWidth())
      .constraintSize({ minHeight: this.savedToolbarButtonHeight() })
      .fontSize(13)
      .fontColor(this.isDarkMode ? '#AFCBFF' : RustDeskTheme.ACCENT)
      .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT)
      .padding(0).flexShrink(0)
      .enabled(this.savedConnections.length > 0)
      .opacity(this.savedConnections.length > 0 ? 1 : 0.45)
      .onClick(() => { this.toggleSavedConnectionSearch() })
      .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
  }

  @Builder
  buildSavedConnectionSort() {
    Row() {
      Button(translate(`排序：${this.savedConnectionSort === 'name' ? '名称' :
        this.savedConnectionSort === 'online' ? '在线' : 'ID'}`, this.uiLanguage))
        .constraintSize({ minHeight: this.savedToolbarButtonHeight() })
        .fontSize(13)
        .fontColor(this.isDarkMode ? '#AFCBFF' : RustDeskTheme.TEXT_SECONDARY)
        .backgroundColor(Color.Transparent)
        .padding({ left: 0, right: 2 }).flexShrink(1)
        .bindMenu([
          { value: translate('远端 ID', this.uiLanguage) + (this.savedConnectionSort === 'id' ? '  ✓' : ''),
            action: () => { this.setSavedConnectionSort('id') } },
          { value: translate('设备名称', this.uiLanguage) + (this.savedConnectionSort === 'name' ? '  ✓' : ''),
            action: () => { this.setSavedConnectionSort('name') } },
          { value: translate('在线优先', this.uiLanguage) + (this.savedConnectionSort === 'online' ? '  ✓' : ''),
            action: () => { this.setSavedConnectionSort('online') } }
        ], { placement: Placement.BottomLeft, enableArrow: true })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
      Button() {
        Text(translate(this.savedConnectionSortAscending ? '▲' : '▼', this.uiLanguage))
          .fontSize(10)
          .fontColor(this.isDarkMode ? '#AFCBFF' : RustDeskTheme.TEXT_SECONDARY)
      }
      .width(28).height(this.savedToolbarButtonHeight()).padding(0).flexShrink(0)
      .backgroundColor(Color.Transparent)
      .onClick(() => { this.toggleSavedConnectionSortDirection() })
      .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
    }
    .constraintSize({ maxWidth: this.savedToolbarSortWidth() })
  }

  @Builder
  buildSavedConnectionManagementActions() {
    Row({ space: 8 }) {
      Button(translate('+ 分组', this.uiLanguage))
        .width(this.savedToolbarManagementButtonWidth(56, '+ 分组'))
        .constraintSize({ minHeight: this.savedToolbarButtonHeight() })
        .fontSize(13)
        .fontColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
        .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT)
        .padding(0)
        .onClick(() => { this.openNewGroupDialog() })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
      Button(translate('备份', this.uiLanguage))
        .width(this.savedToolbarManagementButtonWidth(48, '备份'))
        .constraintSize({ minHeight: this.savedToolbarButtonHeight() })
        .fontSize(13)
        .fontColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
        .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT)
        .padding(0)
        .bindMenu([
          { value: translate('普通导出（不含密码）', this.uiLanguage), action: () => { this.exportPlainBackup() } },
          { value: translate('加密导出（包含密码）', this.uiLanguage), action: () => { this.openEncryptedExportDialog() } },
          { value: translate('导入备份', this.uiLanguage), action: () => { this.selectBackupForImport() } }
        ], { placement: Placement.BottomRight, enableArrow: true })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
    }
    .width(this.savedToolbarManagementWidth())
    .flexShrink(0)
  }

  @Builder
  buildSavedConnectionViewSelector() {
    Button() {
      if (this.savedConnectionViewMode === 'compact') {
        Column({ space: 3 }) {
          ForEach([0, 1, 2], (_index: number) => {
            Row({ space: 2 }) {
              Row().width(2).height(2).borderRadius(1)
                .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
              Row().width(10).height(2).borderRadius(1)
                .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
            }
          }, (index: number) => `${index}`)
        }
      } else {
        Column({ space: 2 }) {
          ForEach([0, 1], (_index: number) => {
            Row({ space: 2 }) {
              Row().width(6).height(6).borderRadius(2)
                .border({ width: 1, color: this.isDarkMode ? '#AFCBFF' : RustDeskTheme.TEXT_SECONDARY })
              Row().width(6).height(6).borderRadius(2)
                .border({ width: 1, color: this.isDarkMode ? '#AFCBFF' : RustDeskTheme.TEXT_SECONDARY })
            }
          }, (index: number) => `${index}`)
        }
      }
    }
    .id('saved-connection-view-selector')
    .width(this.savedHeaderButtonSize())
    .height(this.savedHeaderButtonSize())
    .responseRegion({ x: -(this.savedHeaderHitSize() - this.savedHeaderButtonSize()) / 2,
      y: -(this.savedHeaderHitSize() - this.savedHeaderButtonSize()) / 2,
      width: this.savedHeaderHitSize(), height: this.savedHeaderHitSize() })
    .padding(0)
    .margin({ right: 8 })
    .backgroundColor(this.savedConnectionViewMode === 'compact' ?
      (this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT) : Color.Transparent)
    .accessibilityText(translate('连接显示方式', this.uiLanguage))
    .accessibilityDescription(translate(this.savedConnectionViewMode === 'compact' ? '精简列表' : '现有布局', this.uiLanguage))
    .bindMenu([
      { value: this.savedConnectionViewMenuLabel('normal'), action: () => { this.setSavedConnectionView('normal') } },
      { value: this.savedConnectionViewMenuLabel('compact'), action: () => { this.setSavedConnectionView('compact') } }
    ], { placement: Placement.BottomLeft, enableArrow: true })
    .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
  }

  @Builder
  buildRemoteSecurityOptions() {
    Column({ space: 8 }) {
      Text(translate('远端安全选项（仅对此设备生效）', this.uiLanguage))
        .fontSize(15)
        .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
        .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
      Row() {
        Text(translate('断开连接后锁定远端', this.uiLanguage))
          .fontSize(14)
          .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.lockAfterDisconnect })
          .onChange((value: boolean) => {
            this.lockAfterDisconnect = value
            if (!value) this.autoUnlock = false
          })
      }.width('100%')
      Row() {
        Text(translate('隐私屏幕（需被控端支持并允许）', this.uiLanguage))
          .fontSize(14)
          .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.privacyMode })
          .onChange((value: boolean) => { this.privacyMode = value })
      }.width('100%')
      Row() {
        Text(translate('自动解锁远端系统（需开启断开锁屏）', this.uiLanguage))
          .fontSize(14)
          .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.autoUnlock })
          .enabled(this.lockAfterDisconnect)
          .onChange((value: boolean) => { this.autoUnlock = value })
      }.width('100%')
      if (this.autoUnlock) {
        Text(translate('仅在端到端加密连接中发送系统密码；密码与连接密码不同。若远端已解锁，可能输入到当前窗口。', this.uiLanguage))
          .fontSize(12)
          .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
        TextInput({ placeholder: translate(this.hasStoredOsPassword && !this.clearOsPassword ?
          '系统密码已安全保存；输入可更换' : '输入远端系统密码', this.uiLanguage), text: this.osPasswordDraft })
          .type(InputType.Password)
          .maxLength(240)
          .showPasswordIcon(false)
          .width('100%')
          .height(readableInputHeight(44, this.uiFontScale, 18))
          .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
          .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
          .onChange((value: string) => { this.osPasswordDraft = value })
        if (this.hasStoredOsPassword && !this.clearOsPassword) {
          Button(translate('清除已保存的系统密码', this.uiLanguage))
            .fontSize(12)
            .backgroundColor(Color.Transparent)
            .fontColor(RustDeskTheme.ERROR)
            .onClick(() => {
              this.clearOsPassword = true
              this.hasStoredOsPassword = false
              this.osPasswordDraft = ''
            })
      .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
        }
      }
    }
    .width('100%')
    .padding(12)
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
    .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
  }

  @Builder
  buildConnectionStatusLegend() {
    Row({ space: 14 }) {
      Row({ space: 5 }) {
        Circle().width(8).height(8).fill(RustDeskTheme.SUCCESS)
        Text(translate('在线', this.uiLanguage))
          .fontSize(11)
          .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
      }
      Row({ space: 5 }) {
        Circle().width(8).height(8).fill(this.isDarkMode ? '#697386' : '#A5ADBA')
        Text(translate('离线', this.uiLanguage))
          .fontSize(11)
          .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
      }
      Row({ space: 5 }) {
        Circle().width(8).height(8).fill(RustDeskTheme.WARNING)
        Text(translate('待确认', this.uiLanguage))
          .fontSize(11)
          .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
      }
    }
    .width('100%')
    .height(28)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  buildGroupFolderIcon() {
    Stack({ alignContent: Alignment.TopStart }) {
      Row()
        .width(10)
        .height(6)
        .border({ width: 2, color: this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.ACCENT })
        .borderRadius(2)
        .position({ x: 2, y: 1 })
      Row()
        .width(24)
        .height(16)
        .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
        .border({ width: 2, color: this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.ACCENT })
        .borderRadius(3)
        .position({ x: 0, y: 5 })
    }
    .width(24)
    .height(22)
  }

  @Builder
  buildSavedConnectionGroup(groupId: string, groupName: string, expanded: boolean, canRename: boolean) {
    Column() {
      Row({ space: 6 }) {
        this.buildGroupFolderIcon()
        Text(groupId.length === 0 ? translate('未分组', this.uiLanguage) : groupName)
          .fontSize(14)
          .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
          .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
          .accessibilityDescription(translate('长按查看完整内容', this.uiLanguage))
          .gesture(LongPressGesture().onAction(() => {
            this.showFullText(groupId.length === 0 ? translate('未分组', this.uiLanguage) : groupName)
          }))
        Text(translate(`${this.groupSavedRows(groupId).length}`, this.uiLanguage))
          .fontSize(11)
          .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
          .padding({ left: 7, right: 7, top: 2, bottom: 2 })
          .backgroundColor(this.isDarkMode ? '#29364A' : '#E7EEF9')
          .borderRadius(8)
        Blank()
        if (canRename) {
          Button('⋯')
            .width(34)
            .height(28)
            .enabled(!this.savingConnection)
            .fontSize(14)
            .fontColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
            .backgroundColor(Color.Transparent)
            .padding(0)
            .bindMenu([
              { value: translate('查看完整信息', this.uiLanguage), action: () => { this.showFullText(groupName) } },
              { value: translate('重命名分组', this.uiLanguage), action: () => { this.openRenameGroupDialog(groupId) } },
              { value: translate('删除分组', this.uiLanguage), action: () => { this.requestDeleteConnectionGroup(groupId) } }
            ],
              { placement: Placement.BottomRight, enableArrow: true })
        .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
        }
        Button() {
          Image((groupId.length <= 0 ? this.ungroupedExpanded : expanded) ?
            $r('app.media.group_chevron_up') : $r('app.media.group_chevron_down'))
            .width(11)
            .height(11)
            .objectFit(ImageFit.Contain)
        }
          .width(32)
          .height(30)
          .backgroundColor(Color.Transparent)
          .padding(0)
          .onClick(() => {
            this.toggleConnectionGroup(groupId)
          })
        .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
      }
      .width('100%')
      .constraintSize({ minHeight: this.savedConnectionViewMode === 'compact' ? Math.ceil(30 + Math.max(0, this.uiFontScale - 1) * 12) : 38 })
      .padding({ left: 4, right: 4 })
      .alignItems(VerticalAlign.Center)

      if (groupId.length <= 0 ? this.ungroupedExpanded : expanded) {
        Flex({ direction: FlexDirection.Row, wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          ForEach(this.groupSavedRows(groupId), (item: SavedConnectionInfo) => {
            if (this.routes.multiple(item.id)) {
              this.buildRouteCard(item, false)
            } else if (this.savedConnectionViewMode === 'compact') {
              this.buildCompactSavedConnectionItem(item)
            } else {
            Row({ space: 8 }) {
            Stack() {
              Column() {
                Text(item.name.length > 0 ? item.name.substring(0, 1).toUpperCase() : 'R')
                  .fontSize(15)
                  .fontWeight(RustDeskTheme.FONT_WEIGHT_BOLD)
                  .fontColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
              }
              .width(36)
              .height(36)
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Center)
              .backgroundColor(this.isDarkMode ? '#26364E' : RustDeskTheme.ACCENT_SOFT)
              .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)

              if (this.peerOnlineQueryEnabled) {
                Row()
                  .width(10)
                  .height(10)
                  .backgroundColor(this.peerOnlineStateColor(item.remoteId, item.serverScope ?? ''))
                  .border({ width: 2, color: this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE })
                  .borderRadius(5)
                  .position({ x: 27, y: 27 })
              }
            }
            .width(38)
            .height(38)

            Column({ space: 3 }) {
              Text(item.name.length > 0 ? item.name : item.remoteId)
                .fontSize(14)
                .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
                .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
                .width('100%')
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .maxLines(1)
                .accessibilityDescription(translate('长按查看完整内容', this.uiLanguage))
                .gesture(LongPressGesture().onAction(() => { this.showSavedConnectionDetails(item) }))
              Text(item.remoteId)
                .fontSize(12)
                .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
                .width('100%')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .gesture(LongPressGesture().onAction(() => { this.showSavedConnectionDetails(item) }))
              this.buildRecentRoute(item)
            }
            .layoutWeight(1)

            this.buildSavedConnectionConnectButton(item, false)
            this.buildSavedConnectionMoreButton(item, false)
            }
            .width(this.savedDeviceCardWidth())
            .constraintSize({ minHeight: Math.ceil((this.isWideDeviceLayout() ? 64 : 58) + Math.max(0, this.uiFontScale - 1) * 36) })
            .padding({ left: 8, right: 4 })
            .border({ width: { bottom: 1 }, color: this.isDarkMode ? '#303B4D' : RustDeskTheme.DIVIDER })
            }
          }, (item: SavedConnectionInfo) =>
            `${item.id}-${this.savedConnectionsVersion}-${this.peerOnlineStatesVersion}-${this.savedConnectionViewMode}-${this.routeRevision}`)
        }
        .width('100%')
        .transition(TransitionEffect.OPACITY
          .combine(TransitionEffect.translate({ y: -6 }))
          .animation({ duration: 210, curve: Curve.EaseInOut }))
      }
    }
    .width('100%')
    .margin({ top: this.savedConnectionViewMode === 'compact' ? 0 : 4 })
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
    .border({ width: 1, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
    .borderRadius(12)
  }

  @Builder
  private buildRouteCard(item: SavedConnectionInfo, desktop: boolean) {
    Column({ space: 5 }) {
      Row({ space: 8 }) {
        this.buildCompactSavedConnectionStatus(item)
        Column({ space: 2 }) {
          Text(this.savedCompactDisplayName(item))
            .fontSize(desktop ? 15 : 14).fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
            .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(item.remoteId).fontSize(12).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          .gesture(LongPressGesture().onAction(() => { this.showSavedConnectionDetails(item) }))
        if (item.serverScope === this.peerStateScope) {
          this.buildSavedConnectionConnectButton(item, !desktop && this.savedConnectionViewMode === 'compact')
        }
      }.width('100%').constraintSize({ minHeight: 44 })
      Button() {
        Row({ space: 6 }) {
          Text(translate('连接入口', this.uiLanguage) + ' · ' + this.routes.indexes(item.id).length)
            .fontSize(12).fontWeight(600).fontColor(this.selectedControlText())
          Text(item.serverScope === this.peerStateScope ? this.routeLabel(item, 0) :
            translate('当前网络未保存', this.uiLanguage))
            .fontSize(12).fontColor(this.selectedControlText()).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.End)
          Image(this.expandedRouteId === item.id ? $r('app.media.group_chevron_up') : $r('app.media.group_chevron_down'))
            .width(11).height(11).objectFit(ImageFit.Contain)
        }.width('100%')
      }
      .type(ButtonType.Normal).borderRadius(10).width('100%').constraintSize({ minHeight: 38 })
      .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT)
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .onClick(() => {
        this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseInOut }, () => {
          this.expandedRouteId = this.expandedRouteId === item.id ? '' : item.id
        })
      })
      if (this.expandedRouteId === item.id) {
        ForEach(this.routeMembers(item), (entry: SavedConnectionInfo, index: number) => {
          this.buildRouteLine(entry, index)
        }, (entry: SavedConnectionInfo) => entry.id)
        if (item.serverScope !== this.peerStateScope) {
          Button(translate('仅用 ID 连接', this.uiLanguage)).width('100%').fontSize(13)
            .fontColor(this.selectedControlText()).backgroundColor(Color.Transparent)
            .onClick(() => { this.connectSavedConnection(item) })
        }
      } else if (item.serverScope === this.peerStateScope) {
        this.buildRecentRoute(item)
      }
    }
    .width(desktop || this.savedConnectionViewMode === 'compact' ? '100%' : this.savedDeviceCardWidth())
    .padding({ left: 8, right: 8, top: 6, bottom: 8 })
    .border({ width: { bottom: 1 }, color: this.isDarkMode ? '#303B4D' : RustDeskTheme.DIVIDER })
  }

  @Builder
  private buildRouteLine(item: SavedConnectionInfo, index: number) {
    Row({ space: 4 }) {
      Column({ space: 3 }) {
        Text(this.routeLabel(item, index)).fontSize(13).fontWeight(500)
          .fontColor(item.serverScope === this.peerStateScope ? this.selectedControlText() :
            (this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)).wordBreak(WordBreak.BREAK_WORD)
        Text(this.recentRouteText(item) || translate('暂无近期实测', this.uiLanguage))
          .fontSize(12).fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      if (item.serverScope !== this.peerStateScope) {
        Button(translate('切换入口', this.uiLanguage)).fontSize(12).fontColor(this.selectedControlText())
          .constraintSize({ minHeight: 36 }).padding({ left: 8, right: 8 })
          .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT)
          .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
          .onClick(() => { this.openRouteConfig(item.id, item.serverScope ?? '') })
      }
      this.buildSavedConnectionMoreButton(item, true)
    }.width('100%').constraintSize({ minHeight: this.savedCompactRowMinHeight() })
      .padding({ top: 4, bottom: 4 })
  }

  @Builder
  private buildRecentRoute(item: SavedConnectionInfo) {
    if (this.otherRouteAction(item)) {
      Button(this.otherRouteAction(item)).fontSize(12).fontColor(this.selectedControlText())
        .backgroundColor(Color.Transparent).height(36).constraintSize({ maxWidth: '100%' })
        .padding({ left: 0, right: 4 })
        .onClick(() => { this.openRouteConfig(item.id, item.serverScope ?? '') })
    }
    if (this.recentRouteText(item).length > 0) {
      Text(this.recentRouteText(item)).fontSize(12).fontColor(this.selectedControlText())
        .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }
  }

  @Builder
  buildCompactSavedConnectionItem(item: SavedConnectionInfo) {
    Column({ space: 4 }) {
      if (this.savedCompactStackActions()) {
        Row({ space: 8 }) {
          this.buildCompactSavedConnectionStatus(item)
          this.buildCompactSavedConnectionIdentity(item)
        }
        .width('100%')
        Row({ space: 6 }) {
          Blank()
          this.buildSavedConnectionConnectButton(item, true)
          this.buildSavedConnectionMoreButton(item, true)
        }
        .width('100%')
      } else {
        Row({ space: 6 }) {
          this.buildCompactSavedConnectionStatus(item)
          this.buildCompactSavedConnectionIdentity(item)
          this.buildSavedConnectionConnectButton(item, true)
          this.buildSavedConnectionMoreButton(item, true)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      this.buildRecentRoute(item)
    }
    .width('100%')
    .constraintSize({ minHeight: this.savedCompactRowMinHeight() })
    .justifyContent(FlexAlign.Center)
    .padding({ left: 6, right: 4, top: 0, bottom: 0 })
    .border({ width: { bottom: 1 }, color: this.isDarkMode ? '#303B4D' : RustDeskTheme.DIVIDER })
  }

  @Builder
  buildCompactSavedConnectionStatus(item: SavedConnectionInfo) {
    if (this.peerOnlineQueryEnabled) {
      Row()
        .width(8)
        .height(8)
        .borderRadius(4)
        .backgroundColor(this.peerOnlineStateColor(item.remoteId, item.serverScope ?? ''))
        .accessibilityText(this.peerOnlineStateHint(item.remoteId, item.serverScope ?? ''))
    }
  }

  @Builder
  buildCompactSavedConnectionIdentity(item: SavedConnectionInfo) {
    Text(this.savedCompactDisplayName(item))
      .fontSize(14)
      .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
      .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
      .layoutWeight(1)
      .accessibilityDescription(translate('长按查看完整内容', this.uiLanguage))
      .gesture(LongPressGesture().onAction(() => { this.showSavedConnectionDetails(item) }))
  }

  @Builder
  buildSavedConnectionConnectButton(item: SavedConnectionInfo, compact: boolean) {
    Button(translate('连接', this.uiLanguage))
      .width(compact ? this.savedCompactConnectWidth() : 68)
      .constraintSize({ minHeight: compact ? this.savedCompactConnectVisualHeight() : 32 })
      .responseRegion({ x: 0, y: compact ? -(this.savedCompactActionHeight() - this.savedCompactConnectVisualHeight()) / 2 : 0,
        width: '100%', height: compact ? this.savedCompactActionHeight() : '100%' })
      .padding(0)
      .fontSize(12)
      .fontWeight(compact ? FontWeight.Medium : RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
      .fontColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
      .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.CONTROL_SELECTED_BG)
      .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
      .onClick(() => { this.connectSavedConnection(item) })
      .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
  }

  @Builder
  buildSavedConnectionMoreButton(item: SavedConnectionInfo, compact: boolean) {
    Button('⋯')
      .width(compact ? 44 : 42)
      .height(compact ? this.savedCompactMoreVisualHeight() : 32)
      .responseRegion({ x: 0, y: compact ? -(this.savedCompactActionHeight() - this.savedCompactMoreVisualHeight()) / 2 : 0,
        width: '100%', height: compact ? this.savedCompactActionHeight() : '100%' })
      .fontSize(15)
      .fontColor(this.isDarkMode ? '#D6DCE7' : RustDeskTheme.TEXT_SECONDARY)
      .backgroundColor(Color.Transparent)
      .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
      .padding(0)
      .bindMenu([
        { value: translate('查看完整信息', this.uiLanguage), action: () => { this.showSavedConnectionDetails(item) } },
        { value: translate('测试延迟', this.uiLanguage), action: () => { this.showDeviceLatency(item) } },
        { value: translate('文件传输（不打开画面）', this.uiLanguage), action: () => {
          this.connectSavedConnection(item, true)
        } },
        { value: translate('移动到分组', this.uiLanguage), action: () => { this.openGroupPickerForConnection(item.id) } },
        { value: translate('重命名', this.uiLanguage), action: () => { this.openRenameConnectionDialog(item.id) } },
        { value: translate('修改连接', this.uiLanguage), action: () => { this.editSavedConnection(item) } },
        { value: translate('删除连接', this.uiLanguage), action: () => { this.deleteSavedConnection(item.id) } }
      ], { placement: Placement.BottomRight, enableArrow: true })
      .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
  }

  @Builder
  buildRenameConnectionDialog() {
    Column({ space: 14 }) {
      Text(translate('重命名连接', this.uiLanguage))
        .fontSize(19)
        .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
        .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
        .width('100%')

      TextInput({ placeholder: translate('输入连接名称', this.uiLanguage), text: this.connectionNameDraft })
        .width('100%')
        .height(readableInputHeight(48, this.uiFontScale, 18))
        .fontSize(15)
        .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
        .placeholderColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
        .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
        .border({ width: 1, color: this.connectionNameError.length > 0 ? RustDeskTheme.ERROR :
          (this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER) })
        .borderRadius(12)
        .padding({ left: 12, right: 12 })
        .onChange((value: string) => {
          this.connectionNameDraft = value
          this.connectionNameError = ''
        })

      if (this.connectionNameError.length > 0) {
        Text(translate(this.connectionNameError, this.uiLanguage))
          .fontSize(12)
          .fontColor(RustDeskTheme.ERROR)
          .width('100%')
      }

      Row({ space: 10 }) {
        Button(translate('取消', this.uiLanguage))
          .layoutWeight(1)
          .constraintSize({ minHeight: 40 })
          .fontSize(14)
          .fontColor(this.isDarkMode ? '#D6DCE7' : RustDeskTheme.TEXT_SECONDARY)
          .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
          .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
          .onClick(() => { this.closeRenameConnectionDialog() })
          .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
        Button(translate('保存名称', this.uiLanguage))
          .layoutWeight(1)
          .constraintSize({ minHeight: 40 })
          .fontSize(14)
          .fontColor(Color.White)
          .backgroundColor(RustDeskTheme.ACCENT)
          .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
          .onClick(() => { this.saveConnectionName() })
          .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
      }
      .width('100%')
    }
    .width(this.pageWidth >= 820 ? 420 : '88%')
    .padding(20)
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_CARD_DARK : RustDeskTheme.HOME_CARD)
    .border({ width: 1, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
    .borderRadius(10)
    .shadow({ radius: 24, color: '#55000000', offsetX: 0, offsetY: 8 })
    .zIndex(11)
  }

  @Builder
  buildGroupNameDialog() {
    Column({ space: 14 }) {
      Text(translate(this.editingGroupId.length > 0 ? '重命名分组' : '新建分组', this.uiLanguage))
        .fontSize(19)
        .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
        .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
        .width('100%')

      TextInput({ placeholder: translate('输入分组名称', this.uiLanguage), text: this.groupNameDraft })
        .width('100%')
        .height(readableInputHeight(48, this.uiFontScale, 18))
        .fontSize(15)
        .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
        .placeholderColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
        .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
        .border({ width: 1, color: this.groupNameError.length > 0 ? RustDeskTheme.ERROR : (this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER) })
        .borderRadius(12)
        .padding({ left: 12, right: 12 })
        .onChange((value: string) => {
          this.groupNameDraft = value
          this.groupNameError = ''
        })

      if (this.groupNameError.length > 0) {
        Text(translate(this.groupNameError, this.uiLanguage))
          .fontSize(12)
          .fontColor(RustDeskTheme.ERROR)
          .width('100%')
      }

      Row({ space: 10 }) {
        Button(translate('取消', this.uiLanguage))
          .layoutWeight(1)
          .constraintSize({ minHeight: 40 })
          .fontColor(this.isDarkMode ? '#D6DCE7' : RustDeskTheme.TEXT_SECONDARY)
          .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
          .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
          .onClick(() => {
            this.closeGroupDialogs()
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
        Button(translate(this.editingGroupId.length > 0 ? '保存名称' : '创建', this.uiLanguage))
          .layoutWeight(1)
          .constraintSize({ minHeight: 40 })
          .fontColor(Color.White)
          .backgroundColor(RustDeskTheme.ACCENT)
          .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
          .onClick(() => {
            this.saveGroupName()
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
      }
      .width('100%')
    }
    .width(this.pageWidth >= 820 ? 420 : '88%')
    .padding(20)
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_CARD_DARK : RustDeskTheme.HOME_CARD)
    .border({ width: 1, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
    .borderRadius(10)
    .shadow({ radius: 24, color: '#55000000', offsetX: 0, offsetY: 8 })
    .zIndex(11)
  }

  @Builder
  buildSavedChoiceDialog() {
    Column({ space: 12 }) {
      Text(translate('请选择已保存的连接', this.uiLanguage))
        .fontSize(19).fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
        .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
      Text(translate('同一地址有多条记录，请核对设备和分组。不会自动合并或删除。', this.uiLanguage))
        .fontSize(13).fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
      List({ space: 8 }) {
        ForEach(this.savedChoices, (choice: SavedConnectionChoice) => {
          ListItem() {
            Column({ space: 4 }) {
              Text(choice.label).fontSize(16).fontWeight(FontWeight.Medium).width('100%')
                .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
              Text(choice.detail).fontSize(13).width('100%')
                .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
            }
            .padding(12).width('100%').borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
            .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
            .onClick(() => { this.chooseSavedConnection(choice.id) })
          }
        }, (choice: SavedConnectionChoice) => choice.id)
      }
      .width('100%').constraintSize({ maxHeight: Math.min(360, this.pageFullHeight * 0.42) })
      Button(translate('取消', this.uiLanguage)).width('100%')
        .fontColor(this.selectedControlText())
        .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT)
        .onClick(() => { this.savedChoices = [] })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
    }
    .width(this.pageWidth >= 820 ? 420 : '88%').padding(20)
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_CARD_DARK : RustDeskTheme.HOME_CARD)
    .borderRadius(12).shadow({ radius: 24, color: '#55000000', offsetY: 8 }).zIndex(11)
  }

  @Builder
  buildGroupPickerDialog() {
    Column({ space: 12 }) {
      Row() {
        Text(translate(this.groupPickerForForm ? '选择保存分组' : '移动连接到分组', this.uiLanguage))
          .fontSize(19)
          .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
          .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
        Blank()
        Button(translate('关闭', this.uiLanguage))
          .constraintSize({ minHeight: 30 })
          .fontSize(12)
          .fontColor(this.isDarkMode ? '#D6DCE7' : RustDeskTheme.TEXT_SECONDARY)
          .backgroundColor(Color.Transparent)
          .onClick(() => {
            this.closeGroupDialogs()
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
      }
      .width('100%')

      Scroll() {
        Column({ space: 7 }) {
          this.buildGroupPickerOption('', '未分组')
          ForEach(this.connectionGroups, (group: SavedConnectionGroup) => {
            this.buildGroupPickerOption(group.id, group.name)
          }, (group: SavedConnectionGroup) => group.id)
        }
        .width('100%')
      }
      .width('100%')
      .height(Math.min(320, 58 + this.connectionGroups.length * 48))

      Button(translate('+ 新建分组', this.uiLanguage))
        .width('100%')
        .constraintSize({ minHeight: 40 })
        .fontColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT)
        .backgroundColor(this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.ACCENT_SOFT)
        .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
        .onClick(() => {
          this.openNewGroupDialog(this.groupPickerForForm, this.groupPickerForForm ? '' : this.groupPickerConnectionId)
        })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
    }
    .width(this.pageWidth >= 820 ? 420 : '88%')
    .padding(20)
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_CARD_DARK : RustDeskTheme.HOME_CARD)
    .border({ width: 1, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
    .borderRadius(10)
    .shadow({ radius: 24, color: '#55000000', offsetX: 0, offsetY: 8 })
    .zIndex(11)
  }

  @Builder
  buildBackupPasswordDialog() {
    Column({ space: 12 }) {
      Text(translate(this.backupPasswordMode === 'export' ? '设置备份密码' : '输入备份密码', this.uiLanguage))
        .fontSize(19)
        .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
        .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
        .width('100%')

      Text(translate(this.backupPasswordMode === 'export' ?
        '连接密码将被加密写入备份。备份密码不会保存在应用中，忘记后无法恢复。' :
        '请输入创建该加密备份时设置的密码。', this.uiLanguage))
        .fontSize(13)
        .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
        .width('100%')

      TextInput({ placeholder: translate('至少 8 位备份密码', this.uiLanguage), text: this.backupPasswordDraft })
        .type(InputType.Password)
        .width('100%')
        .height(readableInputHeight(46, this.uiFontScale, 18))
        .fontSize(15)
        .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
        .placeholderColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
        .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
        .border({ width: 1, color: this.backupPasswordError.length > 0 ? RustDeskTheme.ERROR : (this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER) })
        .borderRadius(12)
        .padding({ left: 12, right: 12 })
        .onChange((value: string) => {
          this.backupPasswordDraft = value
          this.backupPasswordError = ''
        })

      if (this.backupPasswordMode === 'export') {
        TextInput({ placeholder: translate('再次输入备份密码', this.uiLanguage), text: this.backupPasswordConfirm })
          .type(InputType.Password)
          .width('100%')
          .height(readableInputHeight(46, this.uiFontScale, 18))
          .fontSize(15)
          .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
          .placeholderColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
          .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
          .border({ width: 1, color: this.backupPasswordError.length > 0 ? RustDeskTheme.ERROR : (this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER) })
          .borderRadius(12)
          .padding({ left: 12, right: 12 })
          .onChange((value: string) => {
            this.backupPasswordConfirm = value
            this.backupPasswordError = ''
          })
      }

      if (this.backupPasswordError.length > 0) {
        Text(translate(this.backupPasswordError, this.uiLanguage))
          .fontSize(12)
          .fontColor(RustDeskTheme.ERROR)
          .width('100%')
      }

      Row({ space: 10 }) {
        Button(translate('取消', this.uiLanguage))
          .layoutWeight(1)
          .constraintSize({ minHeight: 40 })
          .fontColor(this.isDarkMode ? '#D6DCE7' : RustDeskTheme.TEXT_SECONDARY)
          .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
          .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
          .onClick(() => {
            this.closeBackupDialogs()
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
        Button(translate(this.backupBusy ? '处理中…' : (this.backupPasswordMode === 'export' ? '加密并导出' : '解密'), this.uiLanguage))
          .layoutWeight(1)
          .constraintSize({ minHeight: 40 })
          .fontColor(Color.White)
          .backgroundColor(this.backupBusy ? RustDeskTheme.DARK_GRAY : RustDeskTheme.ACCENT)
          .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
          .onClick(() => {
            this.confirmBackupPassword()
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
      }
      .width('100%')
    }
    .width(this.pageWidth >= 820 ? 440 : '88%')
    .padding(20)
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_CARD_DARK : RustDeskTheme.HOME_CARD)
    .border({ width: 1, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
    .borderRadius(10)
    .shadow({ radius: 24, color: '#55000000', offsetX: 0, offsetY: 8 })
    .zIndex(11)
  }

  @Builder
  buildImportPreviewDialog() {
    Column({ space: 12 }) {
      Text(translate('确认导入连接', this.uiLanguage))
        .fontSize(19)
        .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
        .fontColor(this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY)
        .width('100%')

      Text(translate(`备份包含 ${this.importPreviewGroupCount} 个分组、${this.importPreviewConnectionCount} 个连接`, this.uiLanguage))
        .fontSize(14)
        .fontColor(this.isDarkMode ? '#D6DCE7' : RustDeskTheme.TEXT_PRIMARY)
        .width('100%')

      Text(translate(this.importPreviewIncludesPasswords ?
        '这是加密备份，连接密码将恢复到系统安全凭据库。' :
        '普通备份不包含密码；新增连接需要重新填写密码。', this.uiLanguage))
        .fontSize(12)
        .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
        .width('100%')

      Row({ space: 4 }) {
        Button(translate('合并导入', this.uiLanguage))
          .layoutWeight(1)
          .constraintSize({ minHeight: 38 })
          .fontSize(13)
          .fontColor(!this.importReplaceExisting ? this.selectedControlText() :
            (this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY))
          .backgroundColor(!this.importReplaceExisting ? this.selectedControlBackground() : Color.Transparent)
          .borderRadius(5)
          .onClick(() => {
            this.importReplaceExisting = false
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 5, ButtonType.Capsule))
        Button(translate('覆盖现有', this.uiLanguage))
          .layoutWeight(1)
          .constraintSize({ minHeight: 38 })
          .fontSize(13)
          .fontColor(this.importReplaceExisting ? this.selectedControlText() :
            (this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY))
          .backgroundColor(this.importReplaceExisting ? this.selectedControlBackground() : Color.Transparent)
          .borderRadius(5)
          .onClick(() => {
            this.importReplaceExisting = true
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 5, ButtonType.Capsule))
      }
      .width('100%')
      .padding(3)
      .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
      .borderRadius(12)

      if (this.importReplaceExisting) {
        Text(translate(this.importPreviewIncludesPasswords ? '覆盖后，当前已保存的连接、分组和连接密码将被替换。' :
          '覆盖后将替换连接和分组，保留匹配连接的本机密码。', this.uiLanguage))
          .fontSize(12)
          .fontColor(RustDeskTheme.ERROR)
          .width('100%')
      } else {
        Text(translate('相同远程 ID 会更新名称、分组和连接模式，并优先保留本机已有密码。', this.uiLanguage))
          .fontSize(12)
          .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
          .width('100%')
      }

      Row({ space: 10 }) {
        Button(translate('取消', this.uiLanguage))
          .layoutWeight(1)
          .constraintSize({ minHeight: 40 })
          .fontColor(this.isDarkMode ? '#D6DCE7' : RustDeskTheme.TEXT_SECONDARY)
          .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
          .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
          .onClick(() => {
            this.closeBackupDialogs()
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
        Button(translate(this.backupBusy ? '导入中…' : '开始导入', this.uiLanguage))
          .layoutWeight(1)
          .constraintSize({ minHeight: 40 })
          .fontColor(Color.White)
          .backgroundColor(this.backupBusy ? RustDeskTheme.DARK_GRAY : RustDeskTheme.ACCENT)
          .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
          .onClick(() => {
            this.importPreparedBackup()
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
      }
      .width('100%')
    }
    .width(this.pageWidth >= 820 ? 440 : '88%')
    .padding(20)
    .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_CARD_DARK : RustDeskTheme.HOME_CARD)
    .border({ width: 1, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
    .borderRadius(10)
    .shadow({ radius: 24, color: '#55000000', offsetX: 0, offsetY: 8 })
    .zIndex(11)
  }

  @Builder
  buildGroupPickerOption(groupId: string, groupName: string) {
    Button() {
      Row() {
        Text(groupId.length === 0 ? translate('未分组', this.uiLanguage) : groupName)
          .fontSize(14)
          .fontColor(this.groupPickerCurrentGroupId() === groupId ? this.selectedControlText() : (this.isDarkMode ? Color.White : RustDeskTheme.TEXT_PRIMARY))
          .layoutWeight(1).wordBreak(WordBreak.BREAK_ALL)
        Blank()
        Text(translate(this.groupPickerCurrentGroupId() === groupId ? '✓' : '', this.uiLanguage))
          .fontSize(16)
          .fontColor(this.selectedControlText())
      }
      .width('100%')
      .padding({ left: 12, right: 12 })
    }
    .width('100%')
    .constraintSize({ minHeight: 42 })
    .padding({ top: 8, bottom: 8 })
    .backgroundColor(this.groupPickerCurrentGroupId() === groupId ? this.selectedControlBackground() : (this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE))
    .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
    .onClick(() => {
      this.selectGroupFromPicker(groupId)
    })
        .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
  }

  @Builder
  buildConnectionEditActions() {
    Row({ space: 10 }) {
      Button(translate('保存新连接', this.uiLanguage))
        .enabled(!this.savingConnection && this.remoteId.trim().length > 0)
        .constraintSize({ minHeight: this.connectionEditButtonHeight() })
        .layoutWeight(1)
        .fontSize(14)
        .fontColor(Color.White)
        .backgroundColor(this.remoteId.trim().length > 0 ? RustDeskTheme.ACCENT : RustDeskTheme.DARK_GRAY)
        .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
        .onClick(() => {
          this.saveConnectionWithTip()
        })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))

      Button(translate('新建', this.uiLanguage))
        .constraintSize({ minHeight: this.connectionEditButtonHeight() })
        .fontSize(14)
        .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
        .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
        .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
        .onClick(() => {
          this.clearConnectionForm()
        })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, RustDeskTheme.HOME_CONTROL_RADIUS, ButtonType.Capsule))
    }
    .width('100%')
  }

  @Builder
  buildCustomServerIndicator() {
    Row() {
      Circle()
        .width(6)
        .height(6)
        .fill(RustDeskTheme.SUCCESS)
      Text(translate('Custom Server', this.uiLanguage) + ': ' + this.customServerHint)
        .fontSize(12)
        .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
        .margin({ left: 6 })
    }
    .width('100%')
    .padding({ left: 4, top: 4, bottom: 4 })
  }

  @Builder
  buildPerformancePresetSelector() {
    Column({ space: 8 }) {
      Text(translate('连接模式', this.uiLanguage))
        .fontSize(13)
        .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
        .width('100%')

      Select(this.connectionModeOptions())
        .menuItemContentModifier(new CompactConnectionModeMenu(this.isDarkMode, this.uiFontScale))
        .optionWidth(OptionWidthMode.FIT_TRIGGER)
        .selected(this.connectionModeIndex())
        .value(translate(['稳定', '高帧率', '高流畅', '高丝滑', '高清优先', '自定义'][this.connectionModeIndex()], this.uiLanguage))
        .font({ size: 14, weight: FontWeight.Medium })
        .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_PRIMARY_DARK : RustDeskTheme.TEXT_PRIMARY)
        .selectedOptionFontColor(this.selectedControlText())
        .selectedOptionBgColor(this.selectedControlBackground())
        .optionBgColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
        .width('100%')
        .constraintSize({ minHeight: this.connectionEditButtonHeight() })
        .backgroundColor(this.isDarkMode ? RustDeskTheme.HOME_SURFACE_DARK : RustDeskTheme.HOME_SURFACE)
        .border({ width: 1, color: this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER })
        .borderRadius(RustDeskTheme.HOME_CONTROL_RADIUS)
        .accessibilityText(translate('连接模式', this.uiLanguage))
        .onSelect((index: number) => { this.selectConnectionMode(index) })

      if (PerformanceSettings.isCustom(this.performancePreset)) {
        Text(translate(`码率比例：${PerformanceSettings.bitrate(this.performancePreset)}%`, this.uiLanguage))
          .fontSize(13)
          .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_PRIMARY_DARK : RustDeskTheme.TEXT_PRIMARY)
          .width('100%')
        Slider({ value: PerformanceSettings.bitrate(this.performancePreset), min: 10, max: 2000, step: 10 })
          .width('100%')
          .onChange((value: number) => {
            this.performancePreset = PerformanceSettings.custom(value, PerformanceSettings.fps(this.performancePreset))
          })
        Text(translate(`目标帧率：${PerformanceSettings.fps(this.performancePreset)} FPS`, this.uiLanguage))
          .fontSize(13)
          .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_PRIMARY_DARK : RustDeskTheme.TEXT_PRIMARY)
          .width('100%')
        Slider({ value: PerformanceSettings.fps(this.performancePreset), min: 5, max: 120, step: 1 })
          .width('100%')
          .onChange((value: number) => {
            this.performancePreset = PerformanceSettings.custom(PerformanceSettings.bitrate(this.performancePreset), value)
          })
        Text(translate('高码率会增加流量、耗电和延迟风险，百分比不等于固定 Mbps。公共中继下超过 100% 将按官方规则回退至 50%，帧率最高 30 FPS；自建服务器或直连可用更高设置。保存后下次连接生效。', this.uiLanguage))
          .fontSize(12)
          .fontColor(this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY)
          .width('100%')
      }
    }
    .width('100%')
  }

  savedToolbarLabelWidth(label: string): number {
    // Conservative width budget for translated labels and system font scaling.
    const text: string = translate(label, this.uiLanguage)
    let width: number = 0
    for (let index: number = 0; index < text.length; index++) {
      width += text.charCodeAt(index) <= 127 ? 8 : 14
    }
    return Math.ceil(width * Math.max(1, this.uiFontScale))
  }

  savedToolbarButtonWidth(baseWidth: number, label: string = ''): number {
    return Math.max(Math.ceil(baseWidth + Math.max(0, this.uiFontScale - 1) * baseWidth * 0.55),
      label.length > 0 ? this.savedToolbarLabelWidth(label) + 20 : baseWidth)
  }

  savedToolbarButtonHeight(): number {
    return Math.ceil(44 + Math.max(0, this.uiFontScale - 1) * 22)
  }

  savedToolbarManagementWidth(): number {
    return this.savedToolbarManagementButtonWidth(56, '+ 分组') + this.savedToolbarManagementButtonWidth(48, '备份') + 8
  }

  savedToolbarContentWidth(): number {
    return this.savedCompactContentWidth() * (this.isWideDeviceLayout() ? 0.65 : 1)
  }

  savedToolbarManagementButtonWidth(baseWidth: number, label: string): number {
    const reserve: number = this.savedConnectionSearchExpanded ? 8 : this.savedToolbarSearchButtonWidth() + 16
    return Math.min(this.savedToolbarButtonWidth(baseWidth, label),
      Math.max(44, (this.savedToolbarContentWidth() - reserve) / 2))
  }

  savedToolbarSearchButtonWidth(): number {
    return Math.min(this.savedToolbarButtonWidth(48, '搜索'),
      Math.max(44, (this.savedToolbarContentWidth() - 16) / 3))
  }

  savedToolbarSortWidth(): number {
    const label: string = `排序：${this.savedConnectionSort === 'name' ? '名称' :
      this.savedConnectionSort === 'online' ? '在线' : 'ID'}`
    return this.savedToolbarLabelWidth(label) + 32
  }

  savedToolbarStacked(): boolean {
    const available: number = this.savedToolbarContentWidth()
    const search: number = this.savedConnectionSearchExpanded ? 184 + Math.max(0, this.uiFontScale - 1) * 120 :
      this.savedToolbarSearchButtonWidth() + this.savedToolbarSortWidth() + 8
    return available < search + this.savedToolbarManagementWidth() + 8
  }

  toggleSavedConnectionSearch(): void {
    if (this.savedConnectionSearchExpanded) this.savedConnectionSearch = ''
    this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseInOut }, () => {
      this.savedConnectionSearchExpanded = !this.savedConnectionSearchExpanded
    })
  }

  connectionEditButtonHeight(): number {
    return Math.ceil(40 + Math.max(0, this.uiFontScale - 1) * 18)
  }

  connectionModeOptions(): SelectOption[] {
    return ['稳定', '高帧率', '高流畅', '高丝滑', '高清优先', '自定义'].map((label: string): SelectOption => {
      return { value: translate(label, this.uiLanguage) }
    })
  }

  connectionModeIndex(): number {
    const preset = PerformanceSettings.normalize(this.performancePreset)
    return PerformanceSettings.isCustom(preset) ? 5 : ['stable', 'high_fps', 'smooth', 'silky', 'best'].indexOf(preset)
  }

  selectConnectionMode(index: number): void {
    if (!Number.isInteger(index) || index < 0 || index > 5) return
    this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseInOut }, () => {
      this.performancePreset = index === 5 ? PerformanceSettings.custom(
        PerformanceSettings.bitrate(this.performancePreset), PerformanceSettings.fps(this.performancePreset)) :
        ['stable', 'high_fps', 'smooth', 'silky', 'best'][index]
    })
  }

  private selectedControlText(): ResourceColor {
    return this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT
  }

  private connectionInputBorder(field: string): ResourceColor {
    if (this.focusedConnectionField === field) {
      return this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BORDER_DARK : RustDeskTheme.CONTROL_SELECTED_BORDER
    }
    return this.isDarkMode ? RustDeskTheme.HOME_BORDER_DARK : RustDeskTheme.HOME_BORDER
  }

  private selectedControlBackground(): ResourceColor {
    return this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.CONTROL_SELECTED_BG
  }

  async onConnect(fileOnly: boolean = false, requested: SavedConnectionRequest | undefined = undefined): Promise<void> {
    if (this.preparingAccount) return
    this.routeLookup++
    if (!this.savedConnectionsCurrent()) {
      this.connectionStatusText = '连接列表尚未就绪，请刷新后重试'
      return
    }
    if (!requested && !this.quickEndpointReady(fileOnly)) return
    const pcPane = this.pcPane
    const watch = pcPane && this.pcWatch
    const relay = pcPane && this.pcRelay
    const request: SavedConnectionRequest = requested ?? this.requestForCurrentForm()
    let freshLogin = request.freshSource !== undefined
    let password: string = requested === undefined ? this.connectionPasswordForUse() : request.draft.password
    if (request.lanDiscovery === true && !await this.lanDiscovery.isCurrentNetwork()) {
      this.lanPeers = []
      this.lanStatus = 'network_changed'
      this.connectionStatusText = '网络已变化，请重新搜索'
      return
    }
    let peerId: string = this.normalizeRemoteId(request.draft.remoteId)
    const linked = request.draft.linkedDeviceId
    if (linked !== undefined && (!SavedConnectionEditing.addressEntry(peerId) || !SavedConnectionEditing.validDeviceId(linked))) {
      this.connectionStatusText = '关联设备 ID 无效，请修改连接'
      this.connectionStatusColor = RustDeskTheme.ERROR
      return
    }
    if (requested === undefined) {
      this.remoteId = peerId
      this.isIdEmpty = peerId.length === 0
    }
    if (request.serverScope !== this.currentConnectionScope() || (freshLogin && !this.freshSourceCurrent(request))) {
      RustDeskNapi.appendDiagnosticLog('saved-connection', 'scope_check=blocked phase=connect')
      this.connectionStatusText = '此连接属于其他网络，请切换服务器后重试'
      return
    }
    let nativeStatus: ConnectionStatus = this.syncConnectionState()
    if (request.measureLatency && nativeStatus !== ConnectionStatus.DISCONNECTED && nativeStatus !== ConnectionStatus.FAILED) {
      promptAction.showToast({ message: translate('请先结束当前连接，再测其他设备', this.uiLanguage) })
      return
    }
    if (nativeStatus === ConnectionStatus.CONNECTED || nativeStatus === ConnectionStatus.WAITING_2FA ||
      nativeStatus === ConnectionStatus.WAITING_PASSWORD || nativeStatus === ConnectionStatus.WAITING_PEER_APPROVAL) {
      // A user-triggered connect action means this page is currently visible.
      // Reopen an existing session instead of silently ignoring the tap when a
      // previous page transition left hasOpenedRemotePage set.
      await this.openRemotePage()
      return
    }
    if (peerId.length <= 0) {
      this.connectionStatusText = '请输入远程 ID'
      this.connectionStatusColor = RustDeskTheme.ERROR
      return
    }
    const target = linked ?? peerId
    let ticket = -1
    if (this.pcPane) {
      if (!RustDeskNapi.validPcTarget(target)) {
        this.connectionStatusText = '请输入有效的设备 ID 或直连地址'
        this.connectionStatusColor = RustDeskTheme.ERROR
        return
      }
      ticket = this.pcDialTicket ? this.pcDialTicket(target) : -1
      if (ticket < 0) {
        this.connectionStatusText = '请检查是否输入了本机 ID，或本机正有连接请求'
        this.connectionStatusColor = RustDeskTheme.ERROR
        return
      }
    }
    // The native session prompts only after the peer challenge and initial
    // login write. The same connection remains available for remote approval.
    if (peerId.length > 0 && !this.isConnecting) {
      this.isConnecting = true
      this.connectionStatusText = translate('Connecting...', this.uiLanguage)
      this.connectionStatusColor = RustDeskTheme.WARNING
      if (!this.pcPane) AppStorage.setOrCreate<string>('connectedPeerId', target)
      this.preparingAccount = true
      let status: ConnectionStatus
      try {
        const selectedMatchesPeer: boolean = this.savedConnections.some((item: SavedConnectionInfo) =>
          item.id === request.savedId && SavedConnectionEditing.sameEndpoint(item.remoteId, peerId))
        if (!watch && request.draft.autoUnlock && selectedMatchesPeer && request.draft.osPassword.length === 0 &&
          !RemoteSecurityStore.isCurrentServer(request.savedId)) {
          RustDeskNapi.appendDiagnosticLog('remote-security', 'auto_unlock_skipped server_configuration_changed')
        }
        const security: RemoteSecurityOptions = {
          lockAfterDisconnect: request.draft.lockAfterDisconnect,
          privacyMode: request.draft.privacyMode,
          autoUnlock: !watch && request.draft.autoUnlock && request.draft.lockAfterDisconnect && selectedMatchesPeer &&
            (request.draft.osPassword.length > 0 || RemoteSecurityStore.isCurrentServer(request.savedId))
        }
        const osPassword: string = security.autoUnlock ?
          (request.draft.osPassword.length > 0 ? request.draft.osPassword :
            (request.draft.clearOsPassword ? '' : await RemoteSecurityStore.loadOsPassword(request.savedId))) : ''
        if (!this.savedConnectionsCurrent() || request.serverScope !== this.currentConnectionScope()) throw new Error('Connection network changed')
        if (request.savedId && !this.savedConnections.some((item: SavedConnectionInfo) =>
          item.id === request.savedId && item.linkedDeviceId === linked && item.serverScope === request.serverScope &&
          SavedConnectionEditing.sameEndpoint(item.remoteId, peerId))) {
          throw new Error('Saved connection changed')
        }
        const original = this.savedConnections.find((item: SavedConnectionInfo) => item.id === request.savedId)
        const originalSnapshot = original === undefined ? undefined : this.cloneSavedConnections([original])[0]
        const usedSavedPassword: boolean = request.draft.passwordMode === 'keep' && password.length > 0 &&
          originalSnapshot !== undefined && originalSnapshot.password === password
        // A bare ID may resolve the same device on another address. Never
        // override an explicit edit, a local match, or OS unlock settings.
        if (!requested && !request.savedId && !password && request.draft.passwordMode === 'keep' &&
          !request.draft.osPassword && !request.draft.autoUnlock && !request.draft.privacyMode &&
          !request.draft.lockAfterDisconnect && !request.draft.clearOsPassword) {
          const source = SavedConnectionEditing.routeCandidate(this.savedConnections, peerId, request.serverScope,
            RustDeskNapi.getOption('custom-rendezvous-server'), RustDeskNapi.getOption('key'))
          if (source && source.password) {
            const revision = this.savedConnectionsVersion
            const configVersion = this.serverConfigVersion
            const alias = await CredentialStore.pinnedRouteAlias(source.id)
            if (alias) {
              request.freshSource = { id: source.id, scope: source.serverScope, revision: revision,
                configVersion: configVersion, canSave: true }
              request.routeAlias = alias
              freshLogin = true
            }
            if (!this.savePageActive || !this.homeTabActive || !this.preparingAccount ||
              this.normalizeRemoteId(this.remoteId) !== peerId || this.passwordEditMode !== 'keep' || this.password.trim() ||
              revision !== this.savedConnectionsVersion || configVersion !== this.serverConfigVersion ||
              !this.savedConnectionsCurrent() || this.currentConnectionScope() !== request.serverScope) {
              throw new ConnectionSaveConflict('连接或服务器已改变，请重试')
            }
          }
        }
        const beforeDial = (): boolean => {
          if (!this.savePageActive || !this.homeTabActive || !this.preparingAccount || pcPane !== this.pcPane ||
            (freshLogin && (this.savingConnection || !this.freshSourceCurrent(request)))) return false
          if (!pcPane) return true
          if (!this.beforeRemote ||
            this.pcWatch !== watch || this.pcRelay !== relay || !this.savedConnectionsCurrent() ||
            this.currentConnectionScope() !== request.serverScope ||
            (!requested && this.normalizeRemoteId(this.remoteId) !== peerId) || !this.beforeRemote(target, ticket)) return false
          AppStorage.setOrCreate<string>('connectedPeerId', target)
          return true
        }
        if (this.pcPane && (!this.savePageActive || !this.homeTabActive || !this.preparingAccount)) {
          this.isConnecting = false
          this.preparingAccount = false
          return
        }
        const remember = async (verified: string, proof: string = '', savedOnly: boolean = false): Promise<void> => {
          if (savedOnly) {
            if (proof && usedSavedPassword && originalSnapshot && originalSnapshot.password === verified &&
              originalSnapshot.linkedDeviceId === undefined && SavedConnectionEditing.validDeviceId(peerId) &&
              SavedConnectionEditing.sameNetwork(originalSnapshot.serverScope, this.currentConnectionScope()) &&
              !this.savingConnection && this.savedConnectionsCurrent() && this.savedConnections.some((row: SavedConnectionInfo) =>
                row.id === originalSnapshot.id && row.remoteId === originalSnapshot.remoteId &&
                row.serverScope === originalSnapshot.serverScope && row.password === verified)) {
              await CredentialStore.pinRoute(originalSnapshot.id, verified, proof)
            }
            return
          }
          await this.rememberVerifiedConnectionPassword(request, originalSnapshot, verified, proof)
        }
        status = await ConnectionService.connect(linked ?? peerId, password, request.draft.performancePreset, fileOnly,
          security, osPassword, request.lanDiscovery === true, undefined,
          freshLogin ? (requested ? 'fresh' : 'route') : linked !== undefined ? 'linked' : 'normal',
          request.freshSource?.canSave === false ? undefined : remember,
          usedSavedPassword, relay, watch, pcPane || freshLogin ? beforeDial : undefined, request.routeAlias ?? '')
      } catch (_error) {
        this.preparingAccount = false
        this.connectionStatusText = _error instanceof ApiFailure ? _error.message :
          '账号恢复失败或服务器配置已改变，请重试；必要时到设置中的 API 账号重新登录'
        this.connectionStatusColor = RustDeskTheme.ERROR
        this.isConnecting = false
        return
      }
      this.preparingAccount = false
      if (status !== ConnectionStatus.CONNECTING) {
        let error: string = ConnectionService.getLastConnectionError()
        this.connectionStatusText = error
        this.connectionStatusColor = RustDeskTheme.ERROR
        this.isConnecting = false
        this.hasOpenedRemotePage = false
        return
      }
      ConnectionService.latencyMonitorRequested = request.measureLatency === true
      await this.openRemotePage()
    }
  }

  loadConnectionFormState(): void {
    // Expansion is a session UI state, not a connection setting. Ignore the legacy saved flag.
    this.connectionFormExpanded = false
    this.tabletEditorVisible = false
  }

  setConnectionFormExpanded(expanded: boolean): void {
    this.getUIContext().animateTo({ duration: 220, curve: Curve.EaseInOut }, () => {
      this.connectionFormExpanded = expanded
    })
  }

  toggleSavedConnectionsExpanded(): void {
    const expanded: boolean = !this.savedConnectionsExpanded
    if (RustDeskNapi.setOption('saved-connections-expanded', expanded ? '1' : '0') !== 0) {
      promptAction.showToast({ message: translate('保存失败，请重试', this.uiLanguage) })
      return
    }
    this.getUIContext().animateTo({ duration: 240, curve: Curve.EaseInOut }, () => {
      this.savedConnectionsExpanded = expanded
    })
  }

  loadConnectionGroups(): void {
    this.savedGroupsInvalid = true
    try {
      this.savedConnectionsExpanded = RustDeskNapi.getOption('saved-connections-expanded') !== '0'
      this.ungroupedExpanded = RustDeskNapi.getOption('saved-connections-ungrouped-expanded') !== '0'
      let raw: string = RustDeskNapi.getOption('saved-connection-groups')
      this.savedGroupsBaseline = raw
      if (raw.length <= 0) {
        this.connectionGroups = []
        this.savedGroupsInvalid = false
        return
      }
      let rows: Record<string, string | boolean>[] = JSON.parse(raw) as Record<string, string | boolean>[]
      let groups: SavedConnectionGroup[] = []
      rows.forEach((row: Record<string, string | boolean>) => {
        let id: string = `${row['id'] ?? ''}`.trim()
        let name: string = `${row['name'] ?? ''}`.trim()
        if (id.length > 0 && name.length > 0 && !groups.some((group: SavedConnectionGroup) => group.id === id)) {
          groups.push({
            id: id,
            name: name,
            expanded: row['expanded'] !== false
          })
        }
      })
      this.connectionGroups = this.cloneConnectionGroups(groups)
      this.savedGroupsInvalid = false
    } catch (_e) {
      // A failed read must not turn every device into an ungrouped one.
      this.savedGroupsInvalid = true
    }
  }

  persistConnectionGroups(groups: SavedConnectionGroup[], markChanged: boolean = true, list?: SavedConnectionInfo[]): void {
    if (!this.savedConnectionsCurrent() || this.savedGroupsInvalid) throw new Error('Stale groups')
    const keys = ['saved-connections', 'saved-connection-groups', CREDENTIAL_ALIASES_OPTION]
    const before = [this.savedConnectionsBaseline, this.savedGroupsBaseline, this.savedCredentialAliases]
    const after = [list ? this.encodeSavedConnections(list) : before[0], JSON.stringify(this.cloneConnectionGroups(groups)), before[2]]
    if (RustDeskNapi.commitCloudRestore(keys, before, after) !== 0 ||
      !keys.every((key: string, i: number) => RustDeskNapi.getOption(key) === after[i])) {
      throw new Error('Group write not verified')
    }
    this.savedConnectionsBaseline = after[0]
    this.savedGroupsBaseline = after[1]
    if (markChanged) CloudSyncService.markLocalChanged()
  }

  cloneConnectionGroups(groups: SavedConnectionGroup[]): SavedConnectionGroup[] {
    let cloned: SavedConnectionGroup[] = []
    groups.forEach((group: SavedConnectionGroup) => {
      cloned.push({ id: group.id, name: group.name, expanded: group.expanded })
    })
    return cloned
  }

  loadSavedConnectionView(): void {
    try {
      this.savedConnectionViewMode = RustDeskNapi.getOption('saved-connections-view') === 'compact' ? 'compact' : 'normal'
    } catch (_error) {
      this.savedConnectionViewMode = 'normal'
    }
  }

  setSavedConnectionView(mode: string): boolean {
    if (mode !== 'normal' && mode !== 'compact') return false
    if (mode === this.savedConnectionViewMode) return true
    try {
      // Local appearance only: never rewrite connections, credentials or cloud data.
      RustDeskNapi.setOption('saved-connections-view', mode)
    } catch (_error) {
      promptAction.showToast({ message: translate('保存显示方式失败，请重试', this.uiLanguage) })
      RustDeskNapi.appendDiagnosticLog('saved-view', 'save_failed')
      return false
    }
    this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseInOut }, () => {
      this.savedConnectionViewMode = mode
    })
    RustDeskNapi.appendDiagnosticLog('saved-view', `mode_changed mode=${mode}`)
    return true
  }

  savedConnectionViewMenuLabel(mode: string): string {
    const label: string = translate(mode === 'compact' ? '精简列表' : '现有布局', this.uiLanguage)
    return label + (mode === this.savedConnectionViewMode ? '  ✓' : '')
  }

  savedCompactContentWidth(): number {
    return this.savedConnectionsContentWidth > 0 ? this.savedConnectionsContentWidth : Math.max(0, this.pageWidth - 60)
  }

  savedCompactStackActions(): boolean {
    return this.uiFontScale > 1.6 || this.savedCompactContentWidth() < 280
  }

  savedCompactDisplayName(item: SavedConnectionInfo): string {
    return item.name.trim() || item.remoteId
  }

  savedCompactRowMinHeight(): number {
    return Math.ceil(44 + Math.max(0, this.uiFontScale - 1) * 26)
  }

  savedCompactActionHeight(): number {
    return Math.ceil(44 + Math.max(0, this.uiFontScale - 1) * 16)
  }

  savedCompactMoreVisualHeight(): number {
    return Math.ceil(32 + Math.max(0, this.uiFontScale - 1) * 16)
  }

  savedHeaderButtonSize(): number {
    return Math.ceil(28 + Math.max(0, this.uiFontScale - 1) * 8)
  }

  savedHeaderHitSize(): number {
    return Math.max(44, this.savedHeaderButtonSize())
  }

  savedHeaderRowMinHeight(): number {
    return Math.max(this.savedHeaderHitSize(), Math.ceil(40 + Math.max(0, this.uiFontScale - 1) * 18))
  }

  savedCompactConnectWidth(): number {
    const longLabel: boolean = translate('连接', this.uiLanguage).length > 4
    return Math.ceil((longLabel ? 68 : 52) + Math.max(0, this.uiFontScale - 1) * (longLabel ? 42 : 22))
  }

  savedCompactConnectVisualHeight(): number {
    // Keep a 44vp hit region while making the compact visual less dominant.
    return Math.ceil(28 + Math.max(0, this.uiFontScale - 1) * 16)
  }

  loadSavedConnectionSort(): void {
    try {
      const mode: string = RustDeskNapi.getOption('saved-connections-sort')
      this.savedConnectionSort = mode === 'name' || mode === 'online' ? mode : 'id'
      this.savedConnectionSortAscending = RustDeskNapi.getOption('saved-connections-sort-direction') !== 'desc'
    } catch (_error) {
      this.savedConnectionSort = 'id'
      this.savedConnectionSortAscending = true
    }
  }

  setSavedConnectionSort(mode: string): void {
    this.savedConnectionSort = mode === 'name' || mode === 'online' ? mode : 'id'
    RustDeskNapi.setOption('saved-connections-sort', this.savedConnectionSort)
    this.savedConnectionsVersion++
  }

  toggleSavedConnectionSortDirection(): void {
    this.savedConnectionSortAscending = !this.savedConnectionSortAscending
    RustDeskNapi.setOption('saved-connections-sort-direction',
      this.savedConnectionSortAscending ? 'asc' : 'desc')
    this.savedConnectionsVersion++
  }

  compareSavedConnectionIds(left: string, right: string): number {
    // Match RustDesk's ID string ordering, including IDs of different lengths.
    return left < right ? -1 : left > right ? 1 : 0
  }

  savedConnectionOnlineRank(remoteId: string, scope?: string): number {
    if (!this.peerOnlineQueryEnabled || scope !== this.peerStateScope) return 2
    const state: number = this.peerOnlineStates[remoteId] ?? PEER_STATE_CHECKING
    return state === PEER_STATE_ONLINE ? 0 : state === PEER_STATE_OFFLINE ? 1 : 2
  }

  compareSavedConnections(left: SavedConnectionInfo, right: SavedConnectionInfo): number {
    let order: number = 0
    if (this.savedConnectionSort === 'online') {
      const rank: number = this.savedConnectionOnlineRank(left.remoteId, left.serverScope) -
        this.savedConnectionOnlineRank(right.remoteId, right.serverScope)
      if (rank !== 0) order = rank
    }
    if (order === 0 && (this.savedConnectionSort === 'name' || this.savedConnectionSort === 'online')) {
      const leftName: string = (left.name.trim() || left.remoteId).toLowerCase()
      const rightName: string = (right.name.trim() || right.remoteId).toLowerCase()
      const nameOrder: number = leftName.localeCompare(rightName, 'zh-CN')
      if (nameOrder !== 0) order = nameOrder
    }
    if (order === 0) {
      const idOrder: number = this.compareSavedConnectionIds(left.remoteId, right.remoteId)
      order = idOrder !== 0 ? idOrder : this.compareSavedConnectionIds(left.id, right.id)
    }
    return this.savedConnectionSortAscending ? order : -order
  }

  connectionsForGroup(groupId: string): SavedConnectionInfo[] {
    let result: SavedConnectionInfo[] = []
    this.savedConnections.forEach((item: SavedConnectionInfo) => {
      if (this.validGroupId(item.groupId) === groupId && this.matchesSavedConnectionSearch(item)) {
        result.push(item)
      }
    })
    // Sort only a display copy; keep groups, credentials and backup order intact.
    return result.sort((left: SavedConnectionInfo, right: SavedConnectionInfo) =>
      this.compareSavedConnections(left, right))
  }

  savedCardCount(): number {
    return this.savedConnections.filter((item: SavedConnectionInfo) => this.routes.visible(item.id)).length
  }

  pcSavedRows(): SavedConnectionInfo[] {
    return this.savedConnections.filter((it: SavedConnectionInfo) => this.routes.visible(it.id) &&
      this.matchesSavedConnectionSearch(it))
  }

  groupSavedRows(groupId: string): SavedConnectionInfo[] {
    return this.connectionsForGroup(groupId).filter((item: SavedConnectionInfo) => this.routes.visible(item.id))
  }

  matchesSavedConnectionSearch(item: SavedConnectionInfo): boolean {
    const query: string = (this.savedConnectionSearch ?? '').trim().toLowerCase()
    if (query.length === 0) {
      return true
    }
    const compactQuery: string = query.replace(/\s+/g, '')
    const compactRemoteId: string = item.remoteId.toLowerCase().replace(/\s+/g, '')
    return item.name.toLowerCase().includes(query) || compactRemoteId.includes(compactQuery) ||
      item.name.toLowerCase().replace(/\s+/g, ' ').includes(query.replace(/\s+/g, ' '))
  }

  filteredSavedConnectionCount(): number {
    let count: number = 0
    this.savedConnections.forEach((item: SavedConnectionInfo) => {
      if (this.matchesSavedConnectionSearch(item)) {
        count++
      }
    })
    return count
  }

  shouldShowSavedConnectionGroup(groupId: string): boolean {
    return (this.savedConnectionSearch ?? '').trim().length === 0 || this.connectionsForGroup(groupId).length > 0
  }

  validGroupId(groupId: string): string {
    return this.connectionGroups.some((group: SavedConnectionGroup) => group.id === groupId) ? groupId : ''
  }

  groupNameForId(groupId: string): string {
    let validId: string = this.validGroupId(groupId)
    if (validId.length <= 0) {
      return '未分组'
    }
    let found: SavedConnectionGroup | undefined = this.connectionGroups.find((group: SavedConnectionGroup) => group.id === validId)
    return found?.name ?? '未分组'
  }

  toggleConnectionGroup(groupId: string): void {
    if (this.savingConnection) return
    if (groupId.length <= 0) {
      const expanded: boolean = !this.ungroupedExpanded
      if (RustDeskNapi.setOption('saved-connections-ungrouped-expanded', expanded ? '1' : '0') !== 0) {
        promptAction.showToast({ message: translate('保存失败，请重试', this.uiLanguage) })
        return
      }
      this.getUIContext().animateTo({ duration: 210, curve: Curve.EaseInOut }, () => {
        this.ungroupedExpanded = expanded
      })
      return
    }
    let groups: SavedConnectionGroup[] = []
    this.connectionGroups.forEach((group: SavedConnectionGroup) => {
      groups.push({
        id: group.id,
        name: group.name,
        expanded: group.id === groupId ? !group.expanded : group.expanded
      })
    })
    try {
      this.persistConnectionGroups(groups)
    } catch (_error) {
      promptAction.showToast({ message: translate('保存失败，请重试', this.uiLanguage) })
      return
    }
    this.getUIContext().animateTo({ duration: 210, curve: Curve.EaseInOut }, () => {
      this.connectionGroups = groups
      this.savedConnectionsVersion++
    })
  }

  openRenameConnectionDialog(connectionId: string): void {
    if (this.savingConnection) return
    const connection: SavedConnectionInfo | undefined = this.savedConnections.find((item: SavedConnectionInfo) =>
      item.id === connectionId)
    if (connection === undefined) return
    this.closeAllDialogs()
    this.renamingConnectionId = connectionId
    this.connectionNameDraft = connection.name
    this.connectionNameError = ''
    this.showRenameConnectionDialog = true
  }

  saveConnectionName(): void {
    if (!this.showRenameConnectionDialog || this.savingConnection) return
    const name: string = this.connectionNameDraft.trim()
    if (name.length === 0) {
      this.connectionNameError = '连接名称不能为空'
      return
    }
    const connection: SavedConnectionInfo | undefined = this.savedConnections.find((item: SavedConnectionInfo) =>
      item.id === this.renamingConnectionId)
    if (connection === undefined) {
      this.connectionNameError = '此连接已不存在，请关闭后重试'
      return
    }
    if (name === connection.name) {
      this.closeRenameConnectionDialog()
      return
    }
    // Use the latest rows, preserving credentials, ID, group and performance settings.
    const list: SavedConnectionInfo[] = this.cloneSavedConnections(this.savedConnections)
    list.forEach((item: SavedConnectionInfo) => {
      if (item.id === connection.id) item.name = name
    })
    try {
      this.persistSavedConnections(list)
    } catch (_error) {
      this.connectionNameError = '保存失败，请重试'
      return
    }
    this.savedConnections = list
    this.savedConnectionsVersion++
    // Keep an untouched matching editor in sync, without overwriting a user's draft.
    if (this.selectedConnectionId === connection.id && this.connectionName === connection.name) {
      this.connectionName = name
    }
    this.closeRenameConnectionDialog()
    this.showSavedTip()
    RustDeskNapi.appendDiagnosticLog('connection', 'saved_connection_renamed')
  }

  closeRenameConnectionDialog(): void {
    this.showRenameConnectionDialog = false
    this.renamingConnectionId = ''
    this.connectionNameDraft = ''
    this.connectionNameError = ''
  }

  openNewGroupDialog(assignToForm: boolean = false, connectionId: string = ''): void {
    this.showGroupPicker = false
    this.showGroupNameDialog = true
    this.editingGroupId = ''
    this.groupNameDraft = ''
    this.groupNameError = ''
    this.assignCreatedGroupToForm = assignToForm
    this.assignCreatedGroupConnectionId = connectionId
  }

  requestDeleteConnectionGroup(groupId: string): void {
    if (!groupId || this.savingConnection) return
    const group: SavedConnectionGroup | undefined = this.connectionGroups.find((item: SavedConnectionGroup) => item.id === groupId)
    if (group === undefined) return
    this.closeAllDialogs()
    this.getUIContext().showAlertDialog({
      title: translate('删除分组', this.uiLanguage),
      message: `${group.name}\n\n${translate('删除后，该分组里的连接将移到“未分组”，连接和保存的密码不会删除。', this.uiLanguage)}`,
      autoCancel: true,
      primaryButton: { value: translate('取消', this.uiLanguage), action: () => {} },
      secondaryButton: {
        value: translate('删除分组', this.uiLanguage),
        fontColor: RustDeskTheme.ERROR,
        action: () => { this.deleteConnectionGroup(groupId) }
      }
    })
  }

  deleteConnectionGroup(groupId: string): boolean {
    // Never delete the built-in ungrouped bucket. Re-read the current lists at
    // confirmation time so cloud updates or edits cannot restore stale rows.
    if (!groupId || this.savingConnection ||
      !this.connectionGroups.some((group: SavedConnectionGroup) => group.id === groupId)) return false
    const groups: SavedConnectionGroup[] = this.cloneConnectionGroups(
      this.connectionGroups.filter((group: SavedConnectionGroup) => group.id !== groupId))
    const list: SavedConnectionInfo[] = this.cloneSavedConnections(this.savedConnections)
    let moved: number = 0
    list.forEach((item: SavedConnectionInfo) => {
      if (item.groupId === groupId) {
        item.groupId = ''
        moved++
      }
    })
    try {
      this.persistConnectionGroups(groups, false, moved > 0 ? list : undefined)
    } catch (_error) {
      promptAction.showToast({ message: translate('删除分组失败，请重试', this.uiLanguage) })
      RustDeskNapi.appendDiagnosticLog('connection-group', 'delete_failed')
      return false
    }
    this.savedConnections = list
    this.connectionGroups = groups
    if (this.selectedGroupId === groupId) this.selectedGroupId = ''
    this.savedConnectionsVersion++
    if (moved > 0) {
      this.ungroupedExpanded = true
      try {
        if (RustDeskNapi.setOption('saved-connections-ungrouped-expanded', '1') !== 0) {
          throw new Error('Expansion not saved')
        }
      } catch (_error) {
        RustDeskNapi.appendDiagnosticLog('connection-group', 'expanded_state_save_failed')
      }
    }
    CloudSyncService.markLocalChanged()
    promptAction.showToast({ message: translate(moved > 0 ?
      '分组已删除，连接已移到未分组' : '分组已删除', this.uiLanguage) })
    RustDeskNapi.appendDiagnosticLog('connection-group', `deleted connections_moved=${moved}`)
    return true
  }

  openRenameGroupDialog(groupId: string): void {
    let group: SavedConnectionGroup | undefined = this.connectionGroups.find((item: SavedConnectionGroup) => item.id === groupId)
    if (group === undefined) {
      return
    }
    this.showGroupPicker = false
    this.showGroupNameDialog = true
    this.editingGroupId = groupId
    this.groupNameDraft = group.name
    this.groupNameError = ''
    this.assignCreatedGroupToForm = false
    this.assignCreatedGroupConnectionId = ''
  }

  saveGroupName(): void {
    if (this.savingConnection) return
    let name: string = this.groupNameDraft.trim()
    if (name.length <= 0) {
      this.groupNameError = '分组名称不能为空'
      return
    }
    if (this.connectionGroups.some((group: SavedConnectionGroup) => group.id !== this.editingGroupId && group.name.toLowerCase() === name.toLowerCase())) {
      this.groupNameError = '已存在同名分组'
      return
    }

    const creating = !this.editingGroupId
    const groupId = this.editingGroupId || `group-${Date.now()}-${this.connectionGroups.length}`
    const groups = this.cloneConnectionGroups(this.connectionGroups)
    let updated: SavedConnectionInfo[] | undefined = undefined
    if (creating) {
      groups.push({ id: groupId, name: name, expanded: true })
      if (this.assignCreatedGroupConnectionId) {
        updated = this.cloneSavedConnections(this.savedConnections)
        const member = updated.find((row: SavedConnectionInfo) => row.id === this.assignCreatedGroupConnectionId)
        if (!member) {
          this.groupNameError = '连接已改变，请重新打开后修改'
          return
        }
        member.groupId = groupId
      }
    } else {
      const existing = groups.find((group: SavedConnectionGroup) => group.id === groupId)
      if (!existing) {
        this.groupNameError = '保存失败，请重试'
        return
      }
      existing.name = name
    }
    try {
      this.persistConnectionGroups(groups, true, updated)
    } catch (_error) {
      this.groupNameError = '保存失败，请重试'
      return
    }
    this.connectionGroups = groups
    if (updated) this.savedConnections = updated
    if (creating && (this.assignCreatedGroupToForm || (this.assignCreatedGroupConnectionId &&
      this.selectedConnectionId === this.assignCreatedGroupConnectionId))) this.selectedGroupId = groupId
    this.savedConnectionsVersion++
    this.closeGroupDialogs()
  }

  openGroupPickerForForm(): void {
    this.groupPickerForForm = true
    this.groupPickerConnectionId = ''
    this.showGroupNameDialog = false
    this.showGroupPicker = true
  }

  openGroupPickerForConnection(connectionId: string): void {
    this.groupPickerForForm = false
    this.groupPickerConnectionId = connectionId
    this.showGroupNameDialog = false
    this.showGroupPicker = true
  }

  groupPickerCurrentGroupId(): string {
    if (this.groupPickerForForm) {
      return this.validGroupId(this.selectedGroupId)
    }
    let found: SavedConnectionInfo | undefined = this.savedConnections.find((item: SavedConnectionInfo) => item.id === this.groupPickerConnectionId)
    return this.validGroupId(found?.groupId ?? '')
  }

  selectGroupFromPicker(groupId: string): void {
    let validId: string = this.validGroupId(groupId)
    if (this.groupPickerForForm) {
      this.selectedGroupId = validId
    } else if (this.groupPickerConnectionId.length > 0) {
      this.moveConnectionToGroup(this.groupPickerConnectionId, validId)
    }
    this.closeGroupDialogs()
  }

  moveConnectionToGroup(connectionId: string, groupId: string): void {
    if (this.savingConnection || !this.savedConnectionsCurrent()) return
    let validId: string = this.validGroupId(groupId)
    let list: SavedConnectionInfo[] = []
    this.savedConnections.forEach((item: SavedConnectionInfo) => {
      list.push({
        id: item.id,
        name: item.name,
        remoteId: item.remoteId,
        password: item.password,
        performancePreset: item.performancePreset,
        groupId: item.id === connectionId ? validId : item.groupId,
        linkedDeviceId: item.linkedDeviceId, serverScope: item.serverScope
      })
    })
    try {
      this.persistSavedConnections(list)
    } catch (_error) {
      promptAction.showToast({ message: translate('保存失败，请重试', this.uiLanguage) })
      return
    }
    this.savedConnections = list
    if (this.selectedConnectionId === connectionId) {
      this.selectedGroupId = validId
    }
    this.savedConnectionsVersion++
  }

  closeGroupDialogs(): void {
    this.showGroupNameDialog = false
    this.showGroupPicker = false
    this.editingGroupId = ''
    this.groupNameDraft = ''
    this.groupNameError = ''
    this.assignCreatedGroupToForm = false
    this.assignCreatedGroupConnectionId = ''
    this.groupPickerConnectionId = ''
    this.groupPickerForForm = false
  }

  closeAllDialogs(): void {
    this.closeRenameConnectionDialog()
    this.savedChoices = []
    this.closeGroupDialogs()
    this.closeBackupDialogs()
  }

  private async rememberVerifiedConnectionPassword(request: SavedConnectionRequest, original: SavedConnectionInfo | undefined,
    password: string, proof: string = ''): Promise<void> {
    try {
      if (request.serverScope !== this.currentConnectionScope() || this.savingConnection ||
        (request.savedId.length > 0 && original === undefined)) throw new ConnectionSaveConflict('连接或服务器已改变，请重试')
      if (request.lanDiscovery === true && !await this.lanDiscovery.isCurrentNetwork()) {
        throw new ConnectionSaveConflict('网络已变化，请重新搜索')
      }
      if (request.serverScope !== this.currentConnectionScope() || this.savingConnection) {
        throw new ConnectionSaveConflict('连接或服务器已改变，请重试')
      }
      if (request.freshSource && (!request.freshSource.canSave || !this.freshSourceCurrent(request) ||
        original !== undefined || this.findDuplicateConnection(request.draft.remoteId, request.serverScope, request.freshSource.id))) {
        throw new ConnectionSaveConflict('连接或服务器已改变，请重试')
      }
      if (original !== undefined && (!SavedConnectionEditing.sameEndpoint(original.remoteId, request.draft.remoteId) ||
        original.linkedDeviceId !== request.draft.linkedDeviceId)) throw new ConnectionSaveConflict('连接已改变，请重试')
      this.savingConnection = true
      try {
        const draft = original === undefined ? request.draft : this.requestForSavedConnection(original).draft
        draft.password = password
        draft.passwordMode = 'replace'
        const savedId = await this.saveConnectionDraft(draft, original?.id ?? '', original === undefined ? 'new' : 'update',
          original, request.serverScope, -1, request.freshSource?.id)
        if (proof && savedId && draft.linkedDeviceId === undefined && SavedConnectionEditing.validDeviceId(draft.remoteId) &&
          SavedConnectionEditing.sameNetwork(request.serverScope, this.currentConnectionScope())) {
          await CredentialStore.pinRoute(savedId, password, proof)
        }
        if (request.freshSource) RustDeskNapi.appendDiagnosticLog('saved-connection', 'scope_check=fresh_saved')
      } finally { this.savingConnection = false }
    } catch (_error) {
      promptAction.showToast({ message: translate('连接成功，但未能保存密码', this.uiLanguage) })
      throw new Error('Verified password could not be saved')
    }
  }

  closeBackupDialogs(): void {
    if (this.backupBusy) {
      return
    }
    this.showBackupPasswordDialog = false
    this.showImportPreviewDialog = false
    this.backupPasswordMode = ''
    this.backupPasswordDraft = ''
    this.backupPasswordConfirm = ''
    this.backupPasswordError = ''
    this.pendingEncryptedBackup = ''
    this.pendingImportPayload = undefined
    this.pendingImportVersion = -1
    this.pendingImportGroups = ''
    this.importReplaceExisting = false
  }

  openEncryptedExportDialog(): void {
    if (this.savedConnections.length <= 0 || this.backupBusy) {
      promptAction.showToast({ message: translate('暂无可导出的连接', this.uiLanguage) })
      return
    }
    this.closeGroupDialogs()
    this.backupPasswordMode = 'export'
    this.backupPasswordDraft = ''
    this.backupPasswordConfirm = ''
    this.backupPasswordError = ''
    this.showImportPreviewDialog = false
    this.showBackupPasswordDialog = true
  }

  async exportPlainBackup(): Promise<void> {
    if (this.savedConnections.length <= 0 || this.backupBusy) {
      promptAction.showToast({ message: translate('暂无可导出的连接', this.uiLanguage) })
      return
    }
    this.backupBusy = true
    try {
      let payload: ConnectionBackupPayload = this.buildBackupPayload(false)
      let content: string = ConnectionBackupService.createPlainText(payload)
      await this.saveBackupFile(content, `芝麻远控连接备份-${this.backupTimestamp()}.json`)
      promptAction.showToast({ message: translate('连接已导出，备份中不包含密码', this.uiLanguage) })
    } catch (_error) {
      promptAction.showToast({ message: translate('导出失败，请重新选择保存位置', this.uiLanguage) })
    } finally {
      this.backupBusy = false
    }
  }

  async confirmBackupPassword(): Promise<void> {
    if (this.backupBusy) {
      return
    }
    let password: string = this.backupPasswordDraft
    if (password.length < 8) {
      this.backupPasswordError = '备份密码至少需要 8 位'
      return
    }
    if (this.backupPasswordMode === 'export' && password !== this.backupPasswordConfirm) {
      this.backupPasswordError = '两次输入的备份密码不一致'
      return
    }

    this.backupBusy = true
    if (this.backupPasswordMode === 'export') {
      try {
        let payload: ConnectionBackupPayload = this.buildBackupPayload(true)
        let content: string = await ConnectionBackupService.encrypt(payload, password)
        await this.saveBackupFile(content, `芝麻远控加密备份-${this.backupTimestamp()}.srdbak`)
        this.backupBusy = false
        this.closeBackupDialogs()
        promptAction.showToast({ message: translate('加密备份导出成功，请妥善保管备份密码', this.uiLanguage) })
      } catch (_error) {
        this.backupBusy = false
        this.backupPasswordError = '加密导出失败，请重试'
      }
      return
    }

    try {
      let payload: ConnectionBackupPayload = await ConnectionBackupService.decrypt(
        this.pendingEncryptedBackup, password)
      this.backupBusy = false
      this.showBackupPasswordDialog = false
      this.backupPasswordDraft = ''
      this.backupPasswordConfirm = ''
      this.backupPasswordError = ''
      this.pendingEncryptedBackup = ''
      this.prepareImportPreview(payload)
    } catch (_error) {
      this.backupBusy = false
      this.backupPasswordError = '备份密码错误或文件已损坏'
    }
  }

  async selectBackupForImport(): Promise<void> {
    if (this.backupBusy) {
      return
    }
    this.backupBusy = true
    let source: fileIo.File | undefined = undefined
    try {
      let context = getContext(this) as common.UIAbilityContext
      let documentPicker = new picker.DocumentViewPicker(context)
      let options = new picker.DocumentSelectOptions()
      options.maxSelectNumber = 1
      options.fileSuffixFilters = [translate('芝麻远控备份文件', this.uiLanguage) + ' (*.json;*.srdbak)|.json,.srdbak']
      let uris: string[] = await documentPicker.select(options)
      if (uris.length <= 0) {
        return
      }
      source = fileIo.openSync(uris[0], fileIo.OpenMode.READ_ONLY)
      let fileSize: number = fileIo.statSync(source.fd).size
      if (fileSize <= 0 || fileSize > 5 * 1024 * 1024) {
        throw new Error('备份文件大小异常')
      }
      let buffer: ArrayBuffer = new ArrayBuffer(fileSize)
      let readSize: number = fileIo.readSync(source.fd, buffer)
      let raw: string = util.TextDecoder.create('utf-8', { ignoreBOM: true })
        .decodeToString(new Uint8Array(buffer, 0, readSize), { stream: false })
      if (ConnectionBackupService.isEncrypted(raw)) {
        this.pendingEncryptedBackup = raw
        this.backupPasswordMode = 'import'
        this.backupPasswordDraft = ''
        this.backupPasswordConfirm = ''
        this.backupPasswordError = ''
        this.showImportPreviewDialog = false
        this.showBackupPasswordDialog = true
      } else {
        this.prepareImportPreview(ConnectionBackupService.parsePlainText(raw))
      }
    } catch (_error) {
      promptAction.showToast({ message: translate('无法读取备份，请确认文件格式正确', this.uiLanguage) })
    } finally {
      if (source !== undefined) {
        try {
          fileIo.closeSync(source)
        } catch (_error) {
        }
      }
      this.backupBusy = false
    }
  }

  prepareImportPreview(payload: ConnectionBackupPayload): void {
    let validCount: number = 0
    payload.connections.forEach((item: ConnectionBackupItem) => {
      if (this.normalizeRemoteId(item.remoteId).length > 0) {
        validCount++
      }
    })
    if (validCount <= 0 || validCount !== payload.connections.length) {
      throw new Error('备份中没有有效连接')
    }
    if (!this.savedConnectionsCurrent()) throw new Error('Stale connection preview')
    this.pendingImportVersion = this.savedConnectionsVersion
    this.pendingImportGroups = this.savedGroupsBaseline
    this.pendingImportPayload = payload
    this.importPreviewGroupCount = payload.groups.length
    this.importPreviewConnectionCount = validCount
    this.importPreviewIncludesPasswords = payload.includesPasswords
    this.importReplaceExisting = false
    this.showBackupPasswordDialog = false
    this.showImportPreviewDialog = true
  }

  async importPreparedBackup(): Promise<void> {
    if (this.backupBusy || this.savingConnection || this.pendingImportPayload === undefined) {
      return
    }
    if (!this.savedConnectionsCurrent() || this.pendingImportVersion !== this.savedConnectionsVersion ||
      this.pendingImportGroups !== RustDeskNapi.getOption('saved-connection-groups')) {
      this.closeBackupDialogs()
      await this.loadSavedConnections()
      promptAction.showToast({ message: translate('账号或本地数据已变化，请重新预览', this.uiLanguage) })
      return
    }
    this.backupBusy = true
    this.savingConnection = true
    try {
      let importedCount: number = this.importReplaceExisting ?
        await this.replaceConnectionsFromBackup(this.pendingImportPayload) :
        await this.mergeConnectionsFromBackup(this.pendingImportPayload)
      this.backupBusy = false
      this.closeBackupDialogs()
      this.savedConnectionsVersion++
      this.nextPeerOnlineRefreshAt = 0
      try { this.refreshSavedConnectionOnlineStates(true) } catch (_refreshError) {}
      promptAction.showToast({ message: translate(`已导入 ${importedCount} 个连接`, this.uiLanguage) })
    } catch (_error) {
      this.backupBusy = false
      // The native commit may have succeeded even though readback failed.
      // Drop the stale preview and require a clean reload before another write.
      let stale = true
      try {
        stale = !this.savedConnectionsCurrent() ||
          this.pendingImportGroups !== RustDeskNapi.getOption('saved-connection-groups')
      } catch (_readError) {}
      if (stale) {
        this.closeBackupDialogs()
        if (this.savedConnectionsLoadState === 'ready') this.savedConnectionsLoadState = 'failed'
      }
      try { RustDeskNapi.appendDiagnosticLog('saved-connection', 'import_failed_or_stale') } catch (_logError) {}
      promptAction.showToast({ message: translate('导入失败，请检查备份后重试', this.uiLanguage) })
    } finally {
      this.savingConnection = false
    }
  }

  async replaceConnectionsFromBackup(payload: ConnectionBackupPayload): Promise<number> {
    const imported = this.normalizeImportedData(payload, [], [])
    const matched = new Set<string>()
    for (const item of imported.connections) {
      const old = SavedConnectionEditing.restoreMatch(this.savedConnections, item.id, item.remoteId, item.serverScope)
      if (this.savedConnections.some((row: SavedConnectionInfo) => row.id === item.id && row.id !== old?.id)) {
        throw new Error('Conflicting local identity')
      }
      if (!old) continue
      if (matched.has(old.id) || old.serverScope === 'network-invalid' ||
        (item.linkedDeviceId !== undefined && item.linkedDeviceId !== old.linkedDeviceId)) {
        throw new Error('Conflicting linked device')
      }
      matched.add(old.id)
      item.linkedDeviceId = old.linkedDeviceId
      // A metadata-only backup must not clear a matched local password or
      // transfer it to the server from which the backup was exported.
      if (!payload.includesPasswords) {
        item.password = old.password
        item.serverScope = old.serverScope
      }
      // OS credentials never leave this device. Retain their local record ID
      // only for the same verified server, endpoint and linked peer.
      if (SavedConnectionEditing.sameNetwork(old.serverScope, item.serverScope ?? '')) item.id = old.id
    }
    await this.commitImportedConnections(imported)
    this.clearConnectionForm()
    return imported.connections.length
  }

  async mergeConnectionsFromBackup(payload: ConnectionBackupPayload): Promise<number> {
    const imported = this.normalizeImportedData(payload, this.connectionGroups, this.savedConnections)
    await this.commitImportedConnections(imported)
    return imported.importedCount
  }

  async commitImportedConnections(imported: NormalizedImportData): Promise<void> {
    const generation = this.savedConnectionsLoadGeneration
    const revision = this.savedConnectionsVersion
    const rows = this.encodeSavedConnections(imported.connections)
    const groups = JSON.stringify(imported.groups)
    const aliases = await LocalConnectionImport.commit(this.cloneSavedConnections(this.savedConnections),
      imported.connections, rows, groups, (): boolean => this.savedConnectionsCurrent() &&
        generation === this.savedConnectionsLoadGeneration && revision === this.savedConnectionsVersion)
    CloudSyncService.markLocalChanged()
    if (generation !== this.savedConnectionsLoadGeneration ||
      RustDeskNapi.getOption('saved-connections') !== rows || RustDeskNapi.getOption('saved-connection-groups') !== groups ||
      RustDeskNapi.getOption(CREDENTIAL_ALIASES_OPTION) !== aliases) {
      await this.loadSavedConnections()
      return
    }
    this.savedConnectionsBaseline = rows
    this.savedGroupsBaseline = groups
    this.savedCredentialAliases = aliases
    this.connectionGroups = imported.groups
    this.savedConnections = imported.connections
  }

  normalizeImportedData(payload: ConnectionBackupPayload, baseGroups: SavedConnectionGroup[],
    baseConnections: SavedConnectionInfo[]): NormalizedImportData {
    let groups: SavedConnectionGroup[] = this.cloneConnectionGroups(baseGroups)
    const groupIdMap = new Map<string, string>()
    payload.groups.forEach((source: ConnectionBackupGroup) => {
      let name: string = source.name.trim().substring(0, 100)
      let sameName: SavedConnectionGroup | undefined = groups.find((group: SavedConnectionGroup) =>
        group.name.toLowerCase() === name.toLowerCase())
      if (sameName !== undefined) {
        groupIdMap.set(source.id, sameName.id)
        return
      }
      let id: string = source.id.trim()
      if (id.length === 0 || groups.some((group: SavedConnectionGroup) => group.id === id)) {
        id = `group-${Date.now()}-${groups.length}`
      }
      groups.push({ id: id, name: name, expanded: true })
      groupIdMap.set(source.id, id)
    })

    let connections: SavedConnectionInfo[] = this.cloneSavedConnections(baseConnections)
    // Match against the pre-import snapshot only. Separate records in the
    // same backup may share an endpoint after a relay migration.
    const localRows = connections.slice()
    const sourceIds = new Set<string>()
    const updated = new Set<string>()
    let importedCount: number = 0
    payload.connections.forEach((source: ConnectionBackupItem) => {
      let remoteId: string = this.normalizeRemoteId(source.remoteId)
      if (!remoteId || !CredentialStore.validConnectionId(source.id) || sourceIds.has(source.id)) {
        throw new Error('Invalid import endpoint')
      }
      sourceIds.add(source.id)
      const importedScope = SavedConnectionEditing.validScope(source.serverScope)
      if (importedScope === 'network-invalid') throw new Error('Invalid connection network')
      const existing = SavedConnectionEditing.restoreMatch(localRows, source.id, remoteId, importedScope)
      let groupId: string = groupIdMap.get(source.groupId) ?? ''
      let preset: string = this.normalizePerformancePreset(source.performancePreset)
      let name: string = source.name.trim().length > 0 ? source.name.trim().substring(0, 200) : remoteId
      if (existing) {
        if (updated.has(existing.id) || existing.serverScope === 'network-invalid') throw new Error('Ambiguous import')
        updated.add(existing.id)
        if (source.linkedDeviceId !== undefined && existing.linkedDeviceId !== source.linkedDeviceId) throw new Error('关联设备 ID 与本机记录不同，请先核对连接')
        const importPassword = !existing.password && payload.includesPasswords && source.password.length > 0
        connections[connections.indexOf(existing)] = {
          id: existing.id,
          name: name,
          remoteId: remoteId,
          password: importPassword ? source.password : existing.password,
          performancePreset: preset,
          groupId: groupId,
          serverScope: importPassword ? importedScope : existing.serverScope, linkedDeviceId: existing.linkedDeviceId
        }
      } else {
        let id: string = source.id
        if (id.length === 0 || connections.some((item: SavedConnectionInfo) => item.id === id)) {
          id = this.makeConnectionId(remoteId)
        }
        updated.add(id)
        connections.push({
          id: id,
          name: name,
          remoteId: remoteId,
          password: payload.includesPasswords ? source.password : '',
          performancePreset: preset,
          groupId: groupId,
          serverScope: importedScope, linkedDeviceId: source.linkedDeviceId
        })
      }
      importedCount++
    })
    let result: NormalizedImportData = {
      groups: groups,
      connections: connections,
      importedCount: importedCount
    }
    return result
  }

  normalizePerformancePreset(value: string): string {
    return PerformanceSettings.normalize(value)
  }

  buildBackupPayload(includesPasswords: boolean): ConnectionBackupPayload {
    if (!this.savedConnectionsCurrent()) throw new Error('Connections not loaded')
    let groups: ConnectionBackupGroup[] = []
    this.connectionGroups.forEach((group: SavedConnectionGroup) => {
      groups.push({ id: group.id, name: group.name })
    })
    let connections: ConnectionBackupItem[] = []
    this.savedConnections.forEach((item: SavedConnectionInfo) => {
      connections.push({
        id: item.id,
        name: item.name,
        remoteId: item.remoteId,
        password: includesPasswords ? item.password : '',
        performancePreset: item.performancePreset,
        groupId: item.groupId,
        serverScope: item.serverScope, linkedDeviceId: item.linkedDeviceId
      })
    })
    return ConnectionBackupService.createPayload(groups, connections, includesPasswords)
  }

  async saveBackupFile(content: string, fileName: string): Promise<void> {
    let outputFile: fileIo.File | undefined = undefined
    try {
      let context = getContext(this) as common.UIAbilityContext
      let documentPicker = new picker.DocumentViewPicker(context)
      let saveUris: string[] = await documentPicker.save({ newFileNames: [fileName] })
      if (saveUris.length <= 0) {
        throw new Error('未选择保存位置')
      }
      outputFile = fileIo.openSync(saveUris[0],
        fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC)
      fileIo.writeSync(outputFile.fd, content)
      fileIo.fsyncSync(outputFile.fd)
    } finally {
      if (outputFile !== undefined) {
        try {
          fileIo.closeSync(outputFile)
        } catch (_error) {
        }
      }
    }
  }

  backupTimestamp(): string {
    let now: Date = new Date()
    let pad: (value: number) => string = (value: number): string => value < 10 ? `0${value}` : value.toString()
    return `${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}-` +
      `${pad(now.getHours())}${pad(now.getMinutes())}${pad(now.getSeconds())}`
  }

  openNewSavedConnection(useQuickId: boolean = false): void {
    if (this.savingConnection || !this.savePageActive) return
    this.closeConnectionEditor()
    this.creatingSavedConnection = true
    this.editingConnectionScope = this.currentConnectionScope()
    this.connectionEditorDraft = SavedConnectionEditing.empty()
    this.connectionEditorGameServer = RustDeskNapi.getOption('custom-rendezvous-server').trim()
    // Only the ID is offered as a convenience. Quick-session secrets/settings stay separate.
    if (useQuickId) this.connectionEditorDraft.remoteId = this.normalizeRemoteId(this.remoteId)
    this.connectionEditorGameMode = this.readEditorGameMode(this.connectionEditorGameServer, this.connectionEditorDraft.remoteId)
    this.connectionEditorGroups = this.connectionGroups.map((group: SavedConnectionGroup): ConnectionEditorGroup => {
      return { id: group.id, name: group.name }
    })
    this.connectionEditorController.open()
  }

  async editSavedConnection(item: SavedConnectionInfo): Promise<void> {
    if (this.savingConnection) return
    this.closeConnectionEditor()
    const generation = this.editingConnectionGeneration
    const scope = this.currentConnectionScope()
    if (!this.ensureSavedNetwork(item, (bound: SavedConnectionInfo) => { this.editSavedConnection(bound) })) return
    this.editingConnectionId = item.id
    this.editingConnectionOriginal = this.cloneSavedConnections([item])[0]
    this.editingConnectionScope = scope
    this.connectionEditorGameServer = RustDeskNapi.getOption('custom-rendezvous-server').trim()
    this.connectionEditorGameMode = this.readEditorGameMode(this.connectionEditorGameServer, item.linkedDeviceId ?? item.remoteId)
    const options = RemoteSecurityStore.options(item.id)
    const hasOsPassword = (await RemoteSecurityStore.loadOsPassword(item.id)).length > 0
    if (!this.savePageActive || generation !== this.editingConnectionGeneration || scope !== this.currentConnectionScope() ||
      !this.savedConnections.some((entry: SavedConnectionInfo) => entry.id === item.id)) return
    this.connectionEditorDraft = {
      linkedDeviceId: item.linkedDeviceId, remoteId: item.remoteId, name: item.name, groupId: this.validGroupId(item.groupId), performancePreset: item.performancePreset,
      password: '', passwordMode: 'keep', lockAfterDisconnect: options.lockAfterDisconnect, privacyMode: options.privacyMode,
      autoUnlock: options.autoUnlock, osPassword: '', clearOsPassword: false, hasPassword: item.password.length > 0, hasOsPassword: hasOsPassword
    }
    this.connectionEditorGroups = this.connectionGroups.map((group: SavedConnectionGroup): ConnectionEditorGroup => {
      return { id: group.id, name: group.name }
    })
    this.connectionEditorController.open()
  }

  closeConnectionEditor(): void {
    this.editingConnectionGeneration++
    this.connectionEditorController.close()
    this.editingConnectionId = ''
    this.editingConnectionOriginal = undefined
    this.creatingSavedConnection = false
    this.connectionEditorDraft = SavedConnectionEditing.empty()
  }

  readEditorGameMode(server: string, peer: string): boolean {
    if (!peer) return false
    const preferences = new RemotePeerPreferences(server, peer)
    const enabled = preferences.get('game-mode') === '1'
    preferences.dispose()
    return enabled
  }

  async saveEditedConnection(draft: SavedConnectionDraft, action: string, gameMode: boolean, changed: boolean): Promise<ConnectionEditResult> {
    if (this.savingConnection || (!this.creatingSavedConnection && this.editingConnectionId.length === 0) || !this.savePageActive) {
      return { success: false, message: '编辑已过期，请重新打开连接' }
    }
    if (!this.creatingSavedConnection &&
      !SavedConnectionEditing.sameEndpoint(draft.remoteId, this.editingConnectionOriginal?.remoteId ?? '')) {
      return { success: false, message: '远端 ID 不能修改，请新增连接' }
    }
    this.savingConnection = true
    const generation = this.editingConnectionGeneration
    const gameServer = this.connectionEditorGameServer
    try {
      await this.saveConnectionDraft(draft, this.creatingSavedConnection ? '' : this.editingConnectionId,
        this.creatingSavedConnection ? 'new' : 'update',
        this.editingConnectionOriginal, this.editingConnectionScope, generation)
      let gameSaved = true
      if (changed) {
        const preferences = new RemotePeerPreferences(gameServer, this.normalizeRemoteId(draft.linkedDeviceId ?? draft.remoteId))
        gameSaved = preferences.set('game-mode', gameMode ? '1' : '0')
        if (gameSaved) gameSaved = preferences.flush()
        preferences.dispose()
      }
      if (generation === this.editingConnectionGeneration && this.savePageActive) {
        if (gameSaved) this.showSavedTip()
        else promptAction.showToast({ message: translate('连接已保存，但游戏模式设置未保存', this.uiLanguage) })
      }
      return { success: true, message: '已保存' }
    } catch (_error) {
      return { success: false, message: _error instanceof ConnectionSaveConflict ? _error.message : '保存失败，请重试' }
    } finally { this.savingConnection = false }
  }

  async loadSavedConnections(): Promise<void> {
    const generation = ++this.savedConnectionsLoadGeneration
    this.savedConnectionsLoadState = 'loading'
    const cloudRevision = this.savedConnectionsCloudRevision
    const parentOpId = CloudSyncService.getLastRestoreOperationId()
    CloudSyncService.recordUi('home_reload_start', { loadGeneration: generation, cloudRevision: cloudRevision, parentOpId: parentOpId })
    try {
      // A restore/import can change both lists. Never normalize a new list
      // against the group membership from the previous snapshot.
      this.loadConnectionGroups()
      if (this.savedGroupsInvalid) throw new Error('Groups not loaded')
      const raw = RustDeskNapi.getOption('saved-connections')
      const aliases = RustDeskNapi.getOption(CREDENTIAL_ALIASES_OPTION)
      const current = (): boolean => generation === this.savedConnectionsLoadGeneration &&
        this.savedGroupsBaseline === RustDeskNapi.getOption('saved-connection-groups') &&
        raw === RustDeskNapi.getOption('saved-connections') && aliases === RustDeskNapi.getOption(CREDENTIAL_ALIASES_OPTION)
      const rows = JSON.parse(raw || '[]') as Record<string, string>[]
      if (!Array.isArray(rows)) throw new Error('Invalid saved rows')
      const ids = new Set<string>()
      let list: SavedConnectionInfo[] = []
      for (let row of rows) {
        let remoteId: string = this.normalizeRemoteId(row['remoteId'] ?? '')
        if (!remoteId) throw new Error('Invalid saved endpoint')
        let id: string = row['id'] ?? this.makeConnectionId(remoteId)
        if (!CredentialStore.validConnectionId(id) || ids.has(id)) throw new Error('Invalid saved identity')
        ids.add(id)
        let savedPassword: string = await CredentialStore.loadStrict(id)
        if (generation !== this.savedConnectionsLoadGeneration) throw new Error('Stale list')
        let legacyPassword: string = row['passwordEnc'] ?? row['password'] ?? ''
        if (savedPassword.length === 0 && legacyPassword.length > 0) {
          if (!current()) throw new Error('Stale list')
          await CredentialStore.migrateInline(id, legacyPassword)
          savedPassword = await CredentialStore.loadStrict(id)
          if (!current() || savedPassword !== legacyPassword) {
            RustDeskNapi.appendDiagnosticLog('saved-connection', 'legacy_credential=deferred')
            throw new Error('Credential migration deferred')
          }
        }
        let scope = SavedConnectionEditing.validScope(row['serverScope'])
        if (scope !== undefined && SavedConnectionEditing.legacyScope(scope)) {
          const previous = RemoteSecurityStore.previousNetwork(RemoteSecurityStore.serverBinding(id), scope)
          if (previous) scope = previous
        }
        list.push({
          id: id,
          name: row['name'] ?? '',
          remoteId: remoteId,
          password: savedPassword, linkedDeviceId: row['linkedDeviceId'],
          performancePreset: PerformanceSettings.normalize(row['performancePreset'] ?? 'smooth'),
          groupId: this.validGroupId(row['groupId'] ?? ''),
          serverScope: scope
        })
      }
      if (!current()) throw new Error('Stale list')
      this.savedCredentialAliases = aliases
      if (raw.length > 0) this.persistSavedConnections(list, false, raw)
      else this.savedConnectionsBaseline = ''
      this.savedConnections = this.cloneSavedConnections(list)
      this.savedConnectionsVersion++
      this.savedConnectionsLoadState = 'ready'
      CloudSyncService.recordUi(raw.length > 0 ? 'home_reload_complete' : 'home_reload_empty', { loadGeneration: generation, cloudRevision: cloudRevision,
        parentOpId: parentOpId, connections: list.length })
      if (raw.length > 0 && RustDeskNapi.getOption('password')) RustDeskNapi.setOption('password', '')
    } catch (_e) {
      if (generation !== this.savedConnectionsLoadGeneration) {
        CloudSyncService.recordUi('home_reload_stale', { loadGeneration: generation, cloudRevision: cloudRevision, parentOpId: parentOpId })
        return
      }
      CloudSyncService.recordUi('home_reload_failed', { loadGeneration: generation, cloudRevision: cloudRevision,
        parentOpId: parentOpId }, _e as Object)
      this.savedConnectionsLoadState = 'failed'
      return
    }
    this.nextPeerOnlineRefreshAt = 0
    this.refreshSavedConnectionOnlineStates(true)
  }

  persistSavedConnections(list: SavedConnectionInfo[], markChanged: boolean = true, migrating?: string): void {
    if (migrating === undefined && !this.savedConnectionsCurrent()) {
      throw new ConnectionSaveConflict('连接列表尚未就绪，请刷新后重试')
    }
    const expected = migrating ?? this.savedConnectionsBaseline
    const encoded = this.encodeSavedConnections(list)
    if (encoded !== expected) {
      const aliases = this.savedCredentialAliases
      const groups = this.savedGroupsBaseline
      const result = RustDeskNapi.commitCloudRestore(['saved-connections', CREDENTIAL_ALIASES_OPTION, 'saved-connection-groups'],
        [expected, aliases, groups], [encoded, aliases, groups])
      if (result !== 0 || RustDeskNapi.getOption('saved-connections') !== encoded) throw new Error('Connection readback failed')
    }
    this.savedConnectionsBaseline = encoded
    if (markChanged) CloudSyncService.markLocalChanged()
  }

  savedConnectionsCurrent(): boolean {
    return this.savedConnectionsLoadState === 'ready' && !this.savedGroupsInvalid &&
      this.savedGroupsBaseline === RustDeskNapi.getOption('saved-connection-groups') &&
      this.savedConnectionsBaseline === RustDeskNapi.getOption('saved-connections') &&
      this.savedCredentialAliases === RustDeskNapi.getOption(CREDENTIAL_ALIASES_OPTION)
  }

  encodeSavedConnections(list: SavedConnectionInfo[]): string {
    let rows: SavedConnectionRow[] = []
    list.forEach((item: SavedConnectionInfo) => {
      rows.push({
        id: item.id,
        name: item.name,
        remoteId: item.remoteId,
        credentialAlias: item.id,
        performancePreset: item.performancePreset,
        groupId: item.groupId,
        serverScope: item.serverScope, linkedDeviceId: item.linkedDeviceId
      })
    })
    return JSON.stringify(rows)
  }

  refreshSavedConnectionOnlineStates(force: boolean = false): void {
    if (!this.peerOnlineQueryEnabled || this.peerOnlineQueryInFlight || this.savedConnections.length <= 0) {
      return
    }
    let peerIds: string[] = []
    this.savedConnections.forEach((item: SavedConnectionInfo) => {
      if (this.peerStateScope && item.serverScope === this.peerStateScope &&
        !this.isDirectPeerEndpoint(item.remoteId) && !peerIds.includes(item.remoteId)) {
        peerIds.push(item.remoteId)
      }
    })
    if (peerIds.length <= 0) {
      this.markAllPeerStatesUnknown()
      this.nextPeerOnlineRefreshAt = Date.now() + PEER_STATE_REFRESH_MS
      return
    }
    if (force || this.savedConnections.some((item: SavedConnectionInfo) => this.isDirectPeerEndpoint(item.remoteId))) {
      let checkingStates: Record<string, number> = {}
      this.savedConnections.forEach((item: SavedConnectionInfo) => {
        checkingStates[item.remoteId] = this.isDirectPeerEndpoint(item.remoteId) ? PEER_STATE_UNKNOWN :
          (this.peerOnlineStates[item.remoteId] ?? PEER_STATE_CHECKING)
      })
      this.peerOnlineStates = checkingStates
      this.peerOnlineStatesVersion++
    }
    let result: number = RustDeskNapi.queryPeerOnlineStates(peerIds, this.peerStateServer)
    if (result === 0) {
      this.queryingScope = this.peerStateScope
      // Diagnostic only: do not delay the query for the platform network snapshot.
      ConnectionService.recordNetworkSnapshot('online_state').catch(() => {})
    }
    if (result === 0 || result === 1) {
      this.peerOnlineQueryInFlight = true
      this.peerOnlineQueryStartedAt = Date.now()
      this.nextPeerOnlineRefreshAt = Date.now() + PEER_STATE_REFRESH_MS
      return
    }
    this.markAllPeerStatesUnknown()
    this.nextPeerOnlineRefreshAt = Date.now() + 10000
  }

  pollPeerOnlineStates(): void {
    if (!this.peerOnlineQueryEnabled) {
      if (this.peerOnlineQueryInFlight && RustDeskNapi.takePeerOnlineStates().length > 0) {
        this.peerOnlineQueryInFlight = false
      }
      return
    }
    // A timed-out UI request can still complete in the native worker.
    // Always drain its result before starting another query.
    let raw: string = RustDeskNapi.takePeerOnlineStates()
    if (raw.length <= 0) {
      if (this.peerOnlineQueryInFlight &&
        Date.now() - this.peerOnlineQueryStartedAt >= PEER_STATE_QUERY_TIMEOUT_MS) {
        this.peerOnlineQueryInFlight = false
        this.markAllPeerStatesUnknown()
        RustDeskNapi.appendDiagnosticLog('online-state', 'query_ui_timeout awaiting_late_result')
        this.nextPeerOnlineRefreshAt = Date.now() + 10000
      }
      return
    }
    this.peerOnlineQueryInFlight = false
    try {
      let result: PeerOnlineResult = JSON.parse(raw) as PeerOnlineResult
      if (result.server !== this.peerStateServer || this.queryingScope !== this.peerStateScope) {
        this.nextPeerOnlineRefreshAt = 0
        return
      }
      if (result.error.length > 0) {
        this.markAllPeerStatesUnknown()
        this.nextPeerOnlineRefreshAt = Date.now() + 10000
        return
      }
      let states: Record<string, number> = {}
      this.savedConnections.forEach((item: SavedConnectionInfo) => {
        states[item.remoteId] = PEER_STATE_UNKNOWN
      })
      result.peers.forEach((peer: PeerOnlineState) => {
        if (typeof peer.id === 'string' && !this.isDirectPeerEndpoint(peer.id) &&
          this.savedConnections.some((item: SavedConnectionInfo) => item.remoteId === peer.id &&
            item.serverScope === this.peerStateScope) &&
          typeof peer.online === 'boolean') {
          states[peer.id] = peer.online ? PEER_STATE_ONLINE : PEER_STATE_OFFLINE
        }
      })
      this.peerOnlineStates = states
      this.peerOnlineStatesVersion++
      RustDeskNapi.appendDiagnosticLog('online-state',
        `query_applied count=${Object.keys(states).length} ` +
        `online=${Object.keys(states).filter((id: string) => states[id] === PEER_STATE_ONLINE).length}`)
      this.nextPeerOnlineRefreshAt = Date.now() + PEER_STATE_REFRESH_MS
    } catch (_error) {
      this.markAllPeerStatesUnknown()
      this.nextPeerOnlineRefreshAt = Date.now() + 10000
    }
  }

  markAllPeerStatesUnknown(): void {
    let states: Record<string, number> = {}
    this.savedConnections.forEach((item: SavedConnectionInfo) => {
      states[item.remoteId] = PEER_STATE_UNKNOWN
    })
    this.peerOnlineStates = states
    this.peerOnlineStatesVersion++
  }

  isDirectPeerEndpoint(remoteId: string): boolean {
    const endpoint: string = remoteId.trim()
    // A query exclusion classifier, not an address validator or reachability
    // check. Native connection parsing validates ports and IPs. Keep malformed
    // endpoint-like inputs out of hbbs too; bare numeric RustDesk IDs stay IDs.
    return endpoint.includes(':') || endpoint.includes('[') || endpoint.includes(']') ||
      (endpoint.includes('.') && /^[\d.]+$/.test(endpoint))
  }

  peerOnlineStateColor(remoteId: string, scope: string = ''): ResourceColor {
    if (!this.peerOnlineQueryEnabled) return this.isDarkMode ? '#697386' : '#A5ADBA'
    if (scope !== this.peerStateScope) return RustDeskTheme.WARNING
    let state: number = this.isDirectPeerEndpoint(remoteId) ? PEER_STATE_UNKNOWN :
      (this.peerOnlineStates[remoteId] ?? PEER_STATE_CHECKING)
    if (state === PEER_STATE_ONLINE) {
      return RustDeskTheme.SUCCESS
    }
    if (state === PEER_STATE_OFFLINE) {
      return this.isDarkMode ? '#697386' : '#A5ADBA'
    }
    return RustDeskTheme.WARNING
  }

  peerOnlineStateHint(remoteId: string, scope: string = ''): string {
    if (!this.peerOnlineQueryEnabled) return '在线查询已关闭，仍可尝试连接'
    if (scope !== this.peerStateScope) return '待确认'
    if (this.isDirectPeerEndpoint(remoteId)) return '直连地址 · 状态未知，请尝试连接'
    const state: number = this.peerOnlineStates[remoteId] ?? PEER_STATE_CHECKING
    if (state === PEER_STATE_ONLINE) return '在线'
    if (state === PEER_STATE_OFFLINE) return '离线'
    if (state === PEER_STATE_CHECKING) return '正在查询在线状态…'
    return '状态未知 · 查询未确认，仍可尝试连接'
  }

  applySavedConnection(item: SavedConnectionInfo): void {
    this.selectedConnectionId = item.id
    this.connectionName = item.name
    this.remoteId = this.normalizeRemoteId(item.remoteId)
    this.password = ''
    this.passwordEditMode = 'keep'
    this.performancePreset = PerformanceSettings.normalize(item.performancePreset)
    this.selectedGroupId = this.validGroupId(item.groupId)
    this.isIdEmpty = this.remoteId.length === 0
    const security: RemoteSecurityOptions = RemoteSecurityStore.options(item.id)
    this.lockAfterDisconnect = security.lockAfterDisconnect
    this.privacyMode = security.privacyMode
    this.autoUnlock = security.autoUnlock && security.lockAfterDisconnect
    this.osPasswordDraft = ''
    this.clearOsPassword = false
    this.hasStoredOsPassword = false
    RemoteSecurityStore.loadOsPassword(item.id).then((secret: string) => {
      if (this.selectedConnectionId === item.id) this.hasStoredOsPassword = secret.length > 0
    })
  }

  offerSavedChoices(matches: SavedConnectionInfo[], action: string): void {
    this.savedChoiceRevision = this.savedConnectionsVersion
    this.savedChoiceScope = this.currentConnectionScope()
    this.savedChoiceAction = action
    this.savedChoices = matches.map((item: SavedConnectionInfo, index: number): SavedConnectionChoice => {
      const group = item.groupId ? this.groupNameForId(item.groupId) : translate('未分组', this.uiLanguage)
      const route = item.linkedDeviceId ? item.remoteId + ' → ' + item.linkedDeviceId : item.remoteId
      const pending = SavedConnectionEditing.legacyScope(item.serverScope) ? ' · ' + translate('待确认', this.uiLanguage) : ''
      return { id: item.id, label: (index + 1).toString() + '. ' + (item.name || item.remoteId),
        detail: group + ' · ' + route + pending }
    })
  }

  chooseSavedConnection(id: string): void {
    if (!this.savedChoices.some((choice: SavedConnectionChoice) => choice.id === id)) return
    this.savedChoices = []
    const item = this.savedConnections.find((entry: SavedConnectionInfo) => entry.id === id)
    if (!item || !this.savePageActive || this.savingConnection || !this.savedConnectionsCurrent() ||
      this.savedChoiceRevision !== this.savedConnectionsVersion || this.savedChoiceScope !== this.currentConnectionScope() ||
      !SavedConnectionEditing.sameEndpoint(item.remoteId, this.remoteId)) {
      promptAction.showToast({ message: translate('连接或服务器已改变，请重试', this.uiLanguage) })
      return
    }
    if (this.savedChoiceAction === 'save') this.showDuplicateConnection(item)
    else this.connectQuickChoice(item, this.savedChoiceAction === 'files')
  }

  connectQuickChoice(item: SavedConnectionInfo, fileOnly: boolean): void {
    const send = (selected: SavedConnectionInfo): void => {
      if (!SavedConnectionEditing.sameEndpoint(selected.remoteId, this.remoteId)) return
      const request = this.requestForSavedConnection(selected)
      if (this.passwordEditMode !== 'keep' || this.password.trim().length > 0) {
        request.draft.passwordMode = this.passwordEditMode
        request.draft.password = this.passwordEditMode === 'clear' ? '' : this.password.trim()
      }
      this.onConnect(fileOnly, request)
    }
    if (this.ensureSavedNetwork(item, send, false, fileOnly)) send(item)
  }

  quickEndpointReady(fileOnly: boolean): boolean {
    const peer = this.normalizeRemoteId(this.remoteId)
    const matches = SavedConnectionEditing.candidates(this.savedConnections, peer, this.currentConnectionScope())
    if (matches.length > 1) {
      this.offerSavedChoices(matches, fileOnly ? 'files' : 'connect')
      return false
    }
    if (matches.length === 1 && SavedConnectionEditing.legacyScope(matches[0].serverScope)) {
      this.connectQuickChoice(matches[0], fileOnly)
      return false
    }
    // Do not turn a linked address into an unverified IP request on a different server.
    if (!matches.length && this.savedConnections.some((entry: SavedConnectionInfo) =>
      entry.linkedDeviceId !== undefined && SavedConnectionEditing.sameEndpoint(entry.remoteId, peer))) {
      promptAction.showToast({ message: translate('此连接属于其他网络，请切换服务器后重试', this.uiLanguage) })
      return false
    }
    return true
  }

  ensureSavedNetwork(item: SavedConnectionInfo, ready: (entry: SavedConnectionInfo) => void,
    separate: boolean = false, dialFileOnly?: boolean): boolean {
    if (!this.savedConnectionsCurrent()) return false
    const scope = this.currentConnectionScope()
    if (SavedConnectionEditing.sameNetwork(item.serverScope, scope)) return true
    // Only an explicit dial of an unqualified ID may cross networks.
    const canDial = !separate && item.linkedDeviceId === undefined &&
      SavedConnectionEditing.validDeviceId(item.remoteId) &&
      SavedConnectionEditing.validScope(item.serverScope) !== 'network-invalid'
    if (!SavedConnectionEditing.legacyScope(item.serverScope) ||
      (RemoteSecurityStore.serverBinding(item.id) && !RemoteSecurityStore.isCurrentServer(item.id))) {
      if (canDial && dialFileOnly !== undefined) {
        this.offerCurrentServerConnection(item, dialFileOnly)
        return false
      }
      RustDeskNapi.appendDiagnosticLog('saved-connection', 'scope_check=blocked phase=select')
      promptAction.showToast({ message: translate('此连接属于其他网络，请切换服务器后重试', this.uiLanguage) })
      return false
    }
    const baseline = RustDeskNapi.getOption('saved-connections')
    const version = this.savedConnectionsVersion
    const configVersion = this.serverConfigVersion
    RustDeskNapi.appendDiagnosticLog('saved-connection', 'scope_check=legacy_confirmation')
    const confirmBinding = (): void => {
      try {
        if (!this.savePageActive || !this.homeTabActive || this.savingConnection || this.preparingAccount ||
          !this.savedConnectionsCurrent() ||
          (RemoteSecurityStore.serverBinding(item.id) && !RemoteSecurityStore.isCurrentServer(item.id)) ||
          configVersion !== this.serverConfigVersion || version !== this.savedConnectionsVersion ||
          scope !== this.currentConnectionScope() || baseline !== RustDeskNapi.getOption('saved-connections')) {
          throw new Error('stale')
        }
        const rows = JSON.parse(baseline) as SavedConnectionRow[]
        const matches = rows.filter((row: SavedConnectionRow) => row.id === item.id)
        if (matches.length !== 1 || matches[0].serverScope !== item.serverScope ||
          matches[0].remoteId !== item.remoteId || matches[0].linkedDeviceId !== item.linkedDeviceId) throw new Error('changed')
        if (!separate && this.findDuplicateConnection(item.remoteId, scope, item.id)) {
          this.ensureSavedNetwork(item, ready, true)
          return
        }
        const list = this.cloneSavedConnections(this.savedConnections)
        const bound = list.find((entry: SavedConnectionInfo) => entry.id === item.id)
        if (!bound || bound.serverScope !== item.serverScope) throw new Error('removed')
        bound.serverScope = scope
        this.persistSavedConnections(list, false)
        this.savedConnections = list
        this.savedConnectionsVersion++
        this.nextPeerOnlineRefreshAt = 0
        CloudSyncService.markLocalChanged()
        RustDeskNapi.appendDiagnosticLog('saved-connection', 'scope_check=legacy_bound')
        ready(bound)
      } catch (_error) {
        RustDeskNapi.appendDiagnosticLog('saved-connection', 'scope_check=legacy_aborted')
        promptAction.showToast({ message: translate('连接或服务器已改变，请重试', this.uiLanguage) })
      }
    }
    if (canDial && dialFileOnly !== undefined) {
      this.offerCurrentServerConnection(item, dialFileOnly, confirmBinding)
      return false
    }
    this.getUIContext().showAlertDialog({
      title: translate(separate ? '保留两条独立连接' : '确认旧连接的服务器', this.uiLanguage),
      message: item.remoteId + ' → ' + this.connectionServerLabel() + '\n' +
        translate(separate ? '当前网络已有同地址的连接。确认后两条记录分别保留，每次快捷连接时需要选择。' :
          '旧版未记录完整的服务器身份。仅在确认 ID 服务器和公钥未更换时，才绑定此连接并使用已保存的密码。取消将保留原记录。', this.uiLanguage),
      primaryButton: { value: translate('取消', this.uiLanguage), action: () => {} },
      secondaryButton: { value: translate('确认绑定', this.uiLanguage), action: confirmBinding }
    })
    return false
  }

  private freshSourceCurrent(request: SavedConnectionRequest): boolean {
    const source = request.freshSource
    if (!source || request.savedId !== '' || request.draft.linkedDeviceId !== undefined ||
      source.configVersion !== this.serverConfigVersion || source.revision !== this.savedConnectionsVersion ||
      !this.savedConnectionsCurrent() || request.serverScope !== this.currentConnectionScope() ||
      !SavedConnectionEditing.validDeviceId(request.draft.remoteId)) return false
    return this.savedConnections.some((entry: SavedConnectionInfo) => entry.id === source.id &&
      entry.serverScope === source.scope && entry.linkedDeviceId === undefined && entry.remoteId === request.draft.remoteId)
  }

  private connectionServerLabel(): string {
    return RustDeskNapi.getOption('custom-rendezvous-server').trim()
      .replace(/^[a-z]+:\/\//i, '').split(/[/?#]/)[0].replace(/^.*@/, '') || translate('公共网络', this.uiLanguage)
  }

  private offerCurrentServerConnection(item: SavedConnectionInfo, fileOnly: boolean, bindLegacy?: () => void,
    tryVerified: boolean = true): void {
    const lookup = ++this.routeLookup
    const scope = this.currentConnectionScope()
    const draft = SavedConnectionEditing.empty()
    draft.remoteId = item.remoteId
    draft.name = item.name
    draft.groupId = item.groupId
    draft.performancePreset = item.performancePreset
    const canSave = this.findDuplicateConnection(item.remoteId, scope, item.id) === undefined
    const request: SavedConnectionRequest = {
      draft: draft, savedId: '', serverScope: scope,
      freshSource: { id: item.id, scope: item.serverScope, revision: this.savedConnectionsVersion,
        configVersion: this.serverConfigVersion, canSave: canSave }
    }
    let handled = false
    const cancel = (): void => { handled = true }
    const dial = (): void => {
      if (handled) return
      handled = true
      if (!this.savePageActive || !this.homeTabActive || this.isConnecting || this.preparingAccount ||
        this.savingConnection || !this.freshSourceCurrent(request)) {
        RustDeskNapi.appendDiagnosticLog('saved-connection', 'scope_check=fresh_aborted')
        this.getUIContext().getPromptAction().showToast({ message: translate('连接或服务器已改变，请重试', this.uiLanguage) })
        return
      }
      RustDeskNapi.appendDiagnosticLog('saved-connection', 'scope_check=fresh_connect')
      this.onConnect(fileOnly, request)
    }
    if (tryVerified && !bindLegacy && canSave && item.password && CredentialStore.pinnedRouteAlias &&
      SavedConnectionEditing.routeCandidate(this.savedConnections, item.remoteId, scope,
        RustDeskNapi.getOption('custom-rendezvous-server'), RustDeskNapi.getOption('key'))?.id === item.id) {
      CredentialStore.pinnedRouteAlias(item.id).then((alias: string) => {
        if (lookup !== this.routeLookup || !this.savePageActive || !this.homeTabActive || this.isConnecting ||
          this.preparingAccount || this.savingConnection || !this.freshSourceCurrent(request)) return
        if (!alias) {
          this.offerCurrentServerConnection(item, fileOnly, undefined, false)
          return
        }
        request.routeAlias = alias
        dial()
      })
      return
    }
    RustDeskNapi.appendDiagnosticLog('saved-connection', 'scope_check=fresh_prompt')
    const target = draft.remoteId + ' → ' + this.connectionServerLabel() + '\n'
    const saveHint = translate(canSave ? '验证成功后，若勾选保存密码，将沿用备注和分组另存一条连接，原记录不变。' :
      '已有同 ID 的连接，本次不会修改任何记录。', this.uiLanguage)
    if (bindLegacy) {
      this.getUIContext().showAlertDialog({
        title: translate('确认旧连接的服务器', this.uiLanguage),
        message: target + translate('仅在确认 ID 服务器和公钥未变时，才可绑定并使用旧密码。不确定时请选择「仅用 ID 连接」，重新验证。', this.uiLanguage) + '\n' + saveHint,
        buttons: [
          { value: translate('取消', this.uiLanguage), action: cancel },
          { value: translate('仅用 ID 连接', this.uiLanguage), action: dial },
          { value: translate('确认绑定', this.uiLanguage), action: () => {
            if (handled) return
            handled = true
            bindLegacy()
          } }
        ]
      })
      return
    }
    this.getUIContext().showAlertDialog({
      title: translate('使用当前服务器连接？', this.uiLanguage),
      message: target + translate('不同服务器上的相同 ID 可能是不同设备。本次不使用已保存的密码或自动解锁。', this.uiLanguage) + '\n' + saveHint,
      primaryButton: { value: translate('取消', this.uiLanguage), action: cancel },
      secondaryButton: { value: translate('仅用 ID 连接', this.uiLanguage), action: dial }
    })
  }

  connectSavedConnection(item: SavedConnectionInfo, fileOnly: boolean = false, measureLatency: boolean = false): void {
    const current = this.savedConnections.find((entry: SavedConnectionInfo) => entry.id === item.id && entry.remoteId === item.remoteId &&
      entry.serverScope === item.serverScope && entry.linkedDeviceId === item.linkedDeviceId)
    if (current !== undefined && this.ensureSavedNetwork(current,
      (bound: SavedConnectionInfo) => { this.connectSavedConnection(bound, fileOnly, measureLatency) },
      false, measureLatency ? undefined : fileOnly)) {
      const request = this.requestForSavedConnection(current)
      request.measureLatency = measureLatency
      this.onConnect(fileOnly, request)
    }
  }

  savedConnectionForPassword(): SavedConnectionInfo | undefined {
    if (!this.savedConnectionsCurrent()) return undefined
    const peerId: string = this.normalizeRemoteId(this.remoteId)
    const scope = this.currentConnectionScope()
    const matches = SavedConnectionEditing.candidates(this.savedConnections, peerId, scope)
    return matches.length === 1 && SavedConnectionEditing.sameNetwork(matches[0].serverScope, scope) ?
      matches[0] : undefined
  }

  hasSavedConnectionPassword(): boolean {
    return (this.savedConnectionForPassword()?.password.length ?? 0) > 0
  }

  connectionPasswordForUse(): string {
    if (this.passwordEditMode === 'clear') return ''
    if (this.password.trim().length > 0) return this.password.trim()
    if (this.passwordEditMode !== 'keep') return ''
    // Only the matching saved device may supply an authentication secret.
    return this.savedConnectionForPassword()?.password.trim() ?? ''
  }

  startPasswordReplacement(): void {
    this.password = ''
    this.passwordEditMode = 'replace'
  }

  clearSavedPassword(): void {
    this.password = ''
    this.passwordEditMode = 'clear'
  }

  cancelPasswordChange(): void {
    this.password = ''
    this.passwordEditMode = 'keep'
  }

  clearSaveTip(): void {
    this.saveTipGeneration++
    if (this.saveTipTimer !== -1) clearTimeout(this.saveTipTimer)
    if (this.saveTipRemoveTimer !== -1) clearTimeout(this.saveTipRemoveTimer)
    this.saveTipTimer = -1
    this.saveTipRemoveTimer = -1
    this.saveTipVisible = false
  }

  showSavedTip(): void {
    this.clearSaveTip()
    const generation: number = this.saveTipGeneration
    this.saveTipOpacity = 1
    this.saveTipOffsetY = 0
    this.saveTipVisible = true
    this.saveTipTimer = setTimeout(() => {
      if (generation !== this.saveTipGeneration || !this.savePageActive) return
      this.saveTipTimer = -1
      this.getUIContext().animateTo({ duration: 420, curve: Curve.EaseOut }, () => {
        this.saveTipOffsetY = -32
        this.saveTipOpacity = 0
      })
      this.saveTipRemoveTimer = setTimeout(() => {
        if (generation !== this.saveTipGeneration) return
        this.saveTipRemoveTimer = -1
        this.saveTipVisible = false
      }, 440)
    }, 1200)
  }

  async saveConnectionWithTip(): Promise<void> {
    if (this.savingConnection || this.normalizeRemoteId(this.remoteId).length === 0) return
    if (this.passwordEditMode === 'replace' && this.password.trim().length === 0) {
      promptAction.showToast({ message: translate('请输入新密码，或取消更换后选择清除', this.uiLanguage) })
      return
    }
    this.savingConnection = true
    try {
      const saved = await this.saveCurrentConnection()
      if (!saved) return
      if (this.savePageActive) {
        if (this.tabletEditorVisible) this.setTabletEditorVisible(false)
        this.showSavedTip()
      }
    } catch (_e) {
      if (this.savePageActive) promptAction.showToast({ message: translate(
        _e instanceof ConnectionSaveConflict ? _e.message : '保存失败，请重试', this.uiLanguage) })
    } finally {
      this.savingConnection = false
    }
  }

  async saveCurrentConnection(): Promise<boolean> {
    if (!this.savedConnectionsCurrent()) throw new ConnectionSaveConflict('连接列表尚未就绪，请刷新后重试')
    const draft = this.requestForCurrentForm().draft
    const matches = SavedConnectionEditing.candidates(this.savedConnections, draft.remoteId, this.currentConnectionScope())
    if (matches.length > 1) {
      this.offerSavedChoices(matches, 'save')
      return false
    }
    const duplicate = this.findDuplicateConnection(draft.remoteId, this.currentConnectionScope())
    if (duplicate !== undefined) {
      this.showDuplicateConnection(duplicate)
      return false
    }
    const originalForm = this.connectionFormSignature()
    await this.saveConnectionDraft(draft)
    // Keep the ID useful for connecting, but never bind the homepage to editing a row.
    if (this.connectionFormSignature() === originalForm) {
      this.selectedConnectionId = ''
      this.lastSavedHomepageId = this.remoteId
      this.password = ''
      this.passwordEditMode = 'keep'
      this.osPasswordDraft = ''
      this.clearOsPassword = false
    }
    return true
  }

  currentConnectionScope(): string {
    return SavedConnectionEditing.network(RustDeskNapi.getOption('custom-rendezvous-server'),
      RustDeskNapi.getOption('key'))
  }

  connectionFormSignature(): string {
    // Memory-only change detection; never persisted or logged.
    return JSON.stringify([this.remoteId, this.connectionName, this.selectedGroupId, this.performancePreset,
      this.password, this.passwordEditMode, this.osPasswordDraft, this.clearOsPassword,
      this.lockAfterDisconnect, this.privacyMode, this.autoUnlock])
  }

  onRemoteIdChanged(value: string): void {
    this.savedChoices = []
    const normalized = this.normalizeRemoteId(value)
    if (!SavedConnectionEditing.sameEndpoint(normalized, this.remoteId)) {
      if (this.lastSavedHomepageId.length > 0 && this.remoteId === this.lastSavedHomepageId) this.connectionName = ''
      this.lastSavedHomepageId = ''
      this.selectedConnectionId = ''
      this.password = ''
      this.passwordEditMode = 'keep'
      this.osPasswordDraft = ''
      this.hasStoredOsPassword = false
      this.clearOsPassword = false
      this.lockAfterDisconnect = false
      this.privacyMode = false
      this.autoUnlock = false
    }
    this.remoteId = normalized
    this.isIdEmpty = normalized.length === 0
  }

  findDuplicateConnection(remoteId: string, scope: string, excludedId: string = ''): SavedConnectionInfo | undefined {
    const exact = this.savedConnections.find((entry: SavedConnectionInfo) => entry.id !== excludedId &&
      SavedConnectionEditing.sameNetwork(entry.serverScope, scope) &&
      SavedConnectionEditing.sameEndpoint(entry.remoteId, remoteId))
    if (exact || excludedId.length > 0) return exact
    return this.savedConnections.find((entry: SavedConnectionInfo) => SavedConnectionEditing.legacyScope(entry.serverScope) &&
      SavedConnectionEditing.sameEndpoint(entry.remoteId, remoteId) &&
      (!RemoteSecurityStore.serverBinding(entry.id) || RemoteSecurityStore.isCurrentServer(entry.id)))
  }

  showDuplicateConnection(item: SavedConnectionInfo): void {
    try { RustDeskNapi.appendDiagnosticLog('saved-connection', 'duplicate_blocked') } catch (_logError) {}
    this.getUIContext().showAlertDialog({
      title: translate('此连接已保存', this.uiLanguage),
      message: translate('不会覆盖已有记录。请选择直接连接，或修改已有连接。', this.uiLanguage),
      buttons: [
        { value: translate('连接', this.uiLanguage), action: () => { this.connectSavedConnection(item) } },
        { value: translate('修改已有', this.uiLanguage), action: () => { this.editSavedConnection(item) } },
        { value: translate('取消', this.uiLanguage), action: () => {} }
      ]
    })
  }

  requestForCurrentForm(): SavedConnectionRequest {
    const saved = this.savedConnectionForPassword()
    const draft: SavedConnectionDraft = {
      linkedDeviceId: saved?.linkedDeviceId, remoteId: this.normalizeRemoteId(this.remoteId), name: this.connectionName, groupId: this.selectedGroupId,
      performancePreset: this.performancePreset, password: this.connectionPasswordForUse(), passwordMode: this.passwordEditMode,
      lockAfterDisconnect: this.lockAfterDisconnect, privacyMode: this.privacyMode, autoUnlock: this.autoUnlock,
      osPassword: this.osPasswordDraft, clearOsPassword: this.clearOsPassword,
      hasPassword: saved !== undefined && saved.password.length > 0, hasOsPassword: this.hasStoredOsPassword
    }
    return { draft: draft, savedId: saved?.id ?? '', serverScope: this.currentConnectionScope() }
  }

  requestForSavedConnection(item: SavedConnectionInfo): SavedConnectionRequest {
    const options = RemoteSecurityStore.options(item.id)
    return { savedId: item.id, serverScope: item.serverScope ?? '', draft: {
      linkedDeviceId: item.linkedDeviceId, remoteId: item.remoteId, name: item.name, groupId: item.groupId, performancePreset: item.performancePreset,
      password: item.password, passwordMode: 'keep', lockAfterDisconnect: options.lockAfterDisconnect,
      privacyMode: options.privacyMode, autoUnlock: options.autoUnlock, osPassword: '', clearOsPassword: false,
      hasPassword: item.password.length > 0, hasOsPassword: false
    } }
  }

  async saveConnectionDraft(draft: SavedConnectionDraft, originalId: string = '', action: string = 'new',
    expected: SavedConnectionInfo | undefined = undefined, scope: string = this.currentConnectionScope(),
    expectedEditorGeneration: number = -1, verifiedSourceId: string = ''): Promise<string> {
    if (!this.savedConnectionsCurrent()) throw new ConnectionSaveConflict('连接列表尚未就绪，请刷新后重试')
    const peerId = SavedConnectionEditing.endpoint(draft.remoteId)
    if (draft.linkedDeviceId !== undefined && (!SavedConnectionEditing.addressEntry(peerId) ||
      !SavedConnectionEditing.validDeviceId(draft.linkedDeviceId))) throw new ConnectionSaveConflict('关联设备 ID 无效，请修改连接')
    if (peerId.length === 0) throw new ConnectionSaveConflict('请输入远程 ID')
    if (!['new', 'update', 'copy', 'replace'].includes(action)) throw new ConnectionSaveConflict('编辑已过期，请重新打开连接')
    const original = originalId.length > 0 ? this.savedConnections.find((entry: SavedConnectionInfo) => entry.id === originalId) : undefined
    if (originalId.length > 0 && (original === undefined || expected === undefined ||
      JSON.stringify(this.cloneSavedConnections([original])[0]) !== JSON.stringify(this.cloneSavedConnections([expected])[0]))) {
      throw new ConnectionSaveConflict('连接已改变，请重新打开后修改')
    }
    if (original !== undefined && !SavedConnectionEditing.sameNetwork(original.serverScope, scope)) {
      throw new ConnectionSaveConflict('此连接属于其他网络，请切换服务器后重试')
    }
    const identityChanged = original !== undefined && !SavedConnectionEditing.sameEndpoint(original.remoteId, peerId)
    if (action === 'update' && identityChanged) throw new ConnectionSaveConflict('远端 ID 已改变，请另存为新连接')
    const keepOriginal = original !== undefined && (action === 'update' || action === 'replace')
    if ((!keepOriginal || identityChanged) && this.findDuplicateConnection(peerId, scope, verifiedSourceId) !== undefined) {
      throw new ConnectionSaveConflict('此连接已保存，请从列表修改已有连接')
    }
    if (draft.passwordMode === 'replace' && draft.password.trim().length === 0) {
      throw new ConnectionSaveConflict('请输入新密码，或取消更换后选择清除')
    }
    const targetId = keepOriginal ? originalId : this.makeConnectionId(peerId)
    const password = draft.passwordMode === 'clear' ? '' :
      (draft.password.trim().length > 0 ? draft.password.trim() :
        (!identityChanged && keepOriginal && draft.passwordMode === 'keep' ? original!.password : ''))
    const next: SavedConnectionInfo = { id: targetId, name: draft.name.trim() || peerId, remoteId: peerId, password: password, linkedDeviceId: draft.linkedDeviceId,
      performancePreset: PerformanceSettings.normalize(draft.performancePreset), groupId: this.validGroupId(draft.groupId), serverScope: scope }
    const baseline = RustDeskNapi.getOption('saved-connections')
    const editorGeneration = expectedEditorGeneration >= 0 ? expectedEditorGeneration : this.editingConnectionGeneration
    const check = (): void => {
      if (!this.savedConnectionsCurrent() || scope !== this.currentConnectionScope() || baseline !== RustDeskNapi.getOption('saved-connections') ||
        ((originalId.length > 0 || expectedEditorGeneration >= 0) && editorGeneration !== this.editingConnectionGeneration)) {
        throw new ConnectionSaveConflict('连接或服务器已改变，请重试')
      }
    }
    check()
    const oldPassword = await CredentialStore.loadStrict(targetId)
    const oldOsPassword = await RemoteSecurityStore.loadOsPassword(targetId)
    const oldOptions = RemoteSecurityStore.options(targetId)
    const oldBinding = RemoteSecurityStore.serverBinding(targetId)
    if (keepOriginal && original!.linkedDeviceId !== draft.linkedDeviceId &&
      ((oldPassword.length > 0 && draft.passwordMode === 'keep') ||
       (oldOsPassword.length > 0 && !draft.clearOsPassword && !draft.osPassword))) {
      throw new ConnectionSaveConflict('关联目标已改变，请在连接选项中重新输入或清除原有密码')
    }
    check()
    if (keepOriginal && oldPassword !== original!.password) {
      throw new ConnectionSaveConflict('连接已改变，请重新打开后修改')
    }
    let wrotePassword = false
    let wroteOsPassword = false
    let wroteOptions = false
    const aliasesBefore = this.savedCredentialAliases
    try {
      if (oldPassword !== password) {
        wrotePassword = true
        await CredentialStore.save(targetId, password)
        if (await CredentialStore.loadStrict(targetId) !== password) throw new Error('Credential verification failed')
      }
      check()
      const clearOsPassword = draft.clearOsPassword || (identityChanged && draft.osPassword.length === 0)
      if (draft.osPassword.length > 0 || clearOsPassword) {
        wroteOsPassword = true
        if (draft.osPassword.length > 0) await RemoteSecurityStore.saveOsPassword(targetId, draft.osPassword)
        else await RemoteSecurityStore.removeOsPassword(targetId)
        if (await RemoteSecurityStore.loadOsPassword(targetId) !== (draft.osPassword || '')) throw new Error('OS credential verification failed')
      }
      check()
      const security: RemoteSecurityOptions = {
        lockAfterDisconnect: draft.lockAfterDisconnect, privacyMode: draft.privacyMode,
        autoUnlock: draft.autoUnlock && draft.lockAfterDisconnect && !(identityChanged && draft.osPassword.length === 0)
      }
      wroteOptions = true
      RemoteSecurityStore.saveOptions(targetId, security)
      if (JSON.stringify(RemoteSecurityStore.options(targetId)) !== JSON.stringify(security)) throw new Error('Security options verification failed')
      check()
      let list = this.cloneSavedConnections(this.savedConnections)
      if (keepOriginal) list = list.map((entry: SavedConnectionInfo) => entry.id === targetId ? next : entry)
      else list.unshift(next)
      this.persistSavedConnections(list, false)
      this.savedConnections = list
      this.savedConnectionsVersion++
      CloudSyncService.markLocalChanged()
    } catch (error) {
      // The native row commit is atomic. A stale writer must not roll back
      // another restore's rows or write its cached password to a new alias.
      if (aliasesBefore !== RustDeskNapi.getOption(CREDENTIAL_ALIASES_OPTION)) throw error as Error
      const actualPassword = await CredentialStore.load(targetId)
      if (wrotePassword && aliasesBefore === RustDeskNapi.getOption(CREDENTIAL_ALIASES_OPTION) && (actualPassword === password ||
        (actualPassword.length === 0 && baseline === RustDeskNapi.getOption('saved-connections')))) {
        await CredentialStore.save(targetId, oldPassword)
      }
      const actualOsPassword = await RemoteSecurityStore.loadOsPassword(targetId)
      if (aliasesBefore !== RustDeskNapi.getOption(CREDENTIAL_ALIASES_OPTION)) throw error as Error
      if (wroteOsPassword && (actualOsPassword === (draft.osPassword || '') ||
        (actualOsPassword.length === 0 && baseline === RustDeskNapi.getOption('saved-connections')))) {
        await RemoteSecurityStore.saveOsPassword(targetId, oldOsPassword)
        RemoteSecurityStore.restoreServerBinding(targetId, oldBinding)
      }
      if (wroteOptions) RemoteSecurityStore.saveOptions(targetId, oldOptions)
      try { RustDeskNapi.appendDiagnosticLog('saved-connection', 'save_failed_or_stale') } catch (_logError) {}
      throw error as Error
    }
    this.nextPeerOnlineRefreshAt = 0
    try { this.refreshSavedConnectionOnlineStates(true) } catch (_refreshError) {}
    try { RustDeskNapi.appendDiagnosticLog('saved-connection', `save_verified new=${!keepOriginal} identity_changed=${identityChanged}`) } catch (_logError) {}
    return targetId
  }

  async deleteSavedConnection(id: string): Promise<void> {
    if (this.savingConnection || !this.savedConnectionsCurrent()) return
    let list: SavedConnectionInfo[] = []
    this.savedConnections.forEach((item: SavedConnectionInfo) => {
      if (item.id !== id) {
        list.push(item)
      }
    })
    if (list.length === this.savedConnections.length) return
    try {
      this.persistSavedConnections(list)
    } catch (_error) {
      promptAction.showToast({ message: translate('保存失败，请重试', this.uiLanguage) })
      return
    }
    this.savedConnections = this.cloneSavedConnections(list)
    this.savedConnectionsVersion++
    if (this.selectedConnectionId === id) {
      this.clearConnectionForm()
    }
    await CredentialStore.remove(id)
    await RemoteSecurityStore.remove(id)
    this.nextPeerOnlineRefreshAt = 0
    this.refreshSavedConnectionOnlineStates(true)
  }

  clearConnectionForm(): void {
    this.lastSavedHomepageId = ''
    this.selectedConnectionId = ''
    this.selectedGroupId = ''
    this.connectionName = ''
    this.remoteId = ''
    this.password = ''
    this.passwordEditMode = 'keep'
    this.performancePreset = 'smooth'
    this.lockAfterDisconnect = false
    this.privacyMode = false
    this.autoUnlock = false
    this.osPasswordDraft = ''
    this.hasStoredOsPassword = false
    this.clearOsPassword = false
    this.isIdEmpty = true
  }

  makeConnectionId(remoteId: string): string {
    const uuid = util.generateRandomUUID(true)
    const id = `${remoteId}-${uuid}`
    return CredentialStore.validConnectionId(id) ? id : `peer-${uuid}`
  }

  normalizeRemoteId(remoteId: string): string {
    return remoteId.replace(/[\s\u200B-\u200D\uFEFF]+/g, '')
  }

  cloneSavedConnections(list: SavedConnectionInfo[]): SavedConnectionInfo[] {
    let cloned: SavedConnectionInfo[] = []
    list.forEach((item: SavedConnectionInfo) => {
      cloned.push({
        id: item.id,
        name: item.name,
        remoteId: item.remoteId,
        password: item.password,
        performancePreset: item.performancePreset,
        groupId: item.groupId,
        serverScope: item.serverScope, linkedDeviceId: item.linkedDeviceId
      })
    })
    return cloned
  }
}
