import { readableInputHeight } from '../theme/ReadableLayout'
import { ReadableButtonModifier } from '../theme/ReadableButtonModifier'
import { FullTextDialog } from '../widget/FullTextDialog'
import { InsecureConnectionDialog } from '../widget/InsecureConnectionDialog'
import { InsecureConsentStore } from '../service/InsecureConsentStore'
import { InsecureConsentScope, INSECURE_DIRECT_ENDPOINT, INSECURE_MISSING_SIGNATURE } from '../model/InsecureConsent'
import { ButtonShapeModifier } from '../theme/ButtonShapeModifier'
import { inputCompatibilityKey, selectedKeyboardMode, selectedCursorMode, shouldSuppressCursor } from '../model/InputCompatibility';
import { PhysicalMouseDeduplicator, isTouchOnlyMouseEvent } from '../model/PhysicalMousePolicy';
import { OrdinaryPointerDiagnostics } from '../model/OrdinaryPointerDiagnostics';
import { RemoteWheelNormalizer, RemoteWheelStep } from '../model/RemoteWheelNormalizer';
import { GameModePolicy } from '../model/GameModePolicy';
import { GameTransportHealth } from '../model/GameTransportHealth';
import { GamepadMapper, GamepadMapping, GamepadTarget, GAMEPAD_TARGETS, decodeGamepadMapping, defaultGamepadMapping, validGamepadMapping } from '../model/GamepadMapping';
import { ScreenGameConfig, ScreenGameKey, defaultScreenGameConfig, defaultScreenGameKeys, decodeScreenGameConfig } from '../model/GameScreenControls';
import { GameScreenRenderKey } from '../model/GameScreenRenderKey';
import { ScreenKeyAvoidanceResult, ScreenKeyPlacement, avoidVirtualGamepad } from '../model/GameScreenAvoidance';
import { FloatingControlRect, FloatingControlPlan, avoidGamepadFloatingControls } from '../model/FloatingControlAvoidance';
import { VirtualGamepadRect, virtualGamepadRects } from '../model/VirtualGamepadGeometry';
import { GameScreenOverlay } from '../widget/GameScreenOverlay';
import { GamepadMappingDialog } from '../widget/GamepadMappingDialog';
import { VirtualGamepad } from '../widget/VirtualGamepad';
import { RemoteDisplaySwipe, DisplaySwipePoint, adjacentRemoteDisplay } from '../model/RemoteDisplaySwipe';
import { isNavigationControlKey, navigationKeyName, NAVIGATION_LOCAL, RemoteNavigationKeys } from '../model/RemoteNavigationKeys';
﻿import { router } from '@kit.ArkUI';
import { RustDeskTheme } from '../theme/RustDeskTheme';
import { CommunicationService } from '../service/CommunicationService';
import { CommunicationPanel } from '../widget/CommunicationPanel';
import { display, FrameCallback, KeyboardAvoidMode, window } from '@kit.ArkUI';
import { FoldHoverLayout, RemoteSplitInputMode, MANUAL_SPLIT_KEYBOARD_OPTION, foldHoverLayout, isFoldHoverPosture,
  manualSplitKeyboardLayout } from '../model/FoldHoverLayout';
import { FoldHoverInput } from '../widget/FoldHoverInput';
import { TabletPortraitDeck, TabletSessionBar } from '../widget/TabletPortraitDeck';
import { TABLET_COMMANDS, TABLET_LETTERS, TABLET_PAD_EDGE_OPTION, tabletModifier, useTabletDeck } from '../model/TabletPortraitInput';
import { BusinessError, deviceInfo, zlib } from '@kit.BasicServicesKit';
import { translate } from '../utils/I18n';
import { ConnectionStatus } from '../model/ConnectionModel';
import { ConnectionService } from '../service/ConnectionService';
import { RemoteSessionBackgroundTask } from '../service/RemoteSessionBackgroundTask';
import { RemoteClipboardMonitor } from '../service/RemoteClipboardMonitor';
import { ClipboardPasteReadResult, FileClipboardCommand, FileClipboardHandle, FileClipboardStatus, FileDownloadRequest, FileTransferStatus, GamepadInputEvent, HardwareKeyState, MAX_FILE_CLIPBOARD_ROOTS, NativeInputEvent, NativeKeyInputEvent, NativeMouseInputEvent, RemoteCursorPosition, RemoteDirectoryEntry, RemoteDirectoryResult, RustDeskNapi, VideoFrameInfo } from '../service/RustDeskNapi';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { picker } from '@kit.CoreFileKit';
import { fileIo, fileUri } from '@kit.CoreFileKit';
import { abilityAccessCtrl, bundleManager, common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import pointer from '@ohos.multimodalInput.pointer';
import { FileTransferHistoryRecord, FileTransferHistoryService } from '../service/FileTransferHistoryService';
import { FileTransferHistoryDialog } from '../widget/FileTransferHistoryDialog';
import { NameInputDialog } from '../widget/NameInputDialog';
import { SessionRecording } from '../service/SessionRecording';
import { OperationDiagnostic } from '../service/OperationDiagnostic';
import { RecordingDialog } from '../widget/RecordingDialog';
import { sortRemoteFiles } from '../utils/RemoteFileSort';
import { RemoteDisplayPolicy, RemoteOrientationMode } from '../service/RemoteDisplayPolicy';
import { RemoteMultiDisplayMonitor } from '../service/RemoteMultiDisplayMonitor';
import { RemoteMultiDisplayCapability } from '../model/RemoteMultiDisplayCapability';
import { RemoteGlassMenu } from '../widget/RemoteGlassMenu';
import { RemoteDisplayControlInfo, RemoteResolutionMode, RemoteResolutionSwitch,
  RemoteVirtualDisplayRequest } from '../model/RemoteDisplayResolution';
import { RemoteGlassMenuState, RemoteGlassMenuMetrics, glassMenuMetrics, glassOrientationDescription, placeGlassMenu,
  RemoteGlassMenuPlacement } from '../model/RemoteGlassMenu';
import { RemoteGlassStyle } from '../theme/RemoteGlassStyle';
import { RemoteFullscreenPolicy } from '../service/RemoteFullscreenPolicy';
import { RemoteNavigationBarPolicy } from '../service/RemoteNavigationBarPolicy';
import { DesktopViewMode, desktopFitScale, desktopZoomScale, desktopScalePercent, nextZoomPercent } from '../model/RemoteDesktopView';
import { RemotePictureInPicture, RemotePiPPhase } from '../service/RemotePictureInPicture';
import { decodeRemoteToolbarPosition, toolbarAxisFraction, toolbarAxisPosition, toolbarDockEdge } from '../model/RemoteToolbarPlacement';
import { RemotePeerPreferences } from '../service/RemotePeerPreferences';
import { KeyboardMappingDialog } from '../widget/KeyboardMappingDialog';
import { KeyboardLayoutCalibrationDialog } from '../widget/KeyboardLayoutCalibrationDialog';
import { KeyboardLayoutBinding, KeyboardLayoutSnapshot } from '../model/PhysicalKeyboardLayout';
import { PhysicalKeyboardLayoutService } from '../service/PhysicalKeyboardLayoutService';
import { decodeKeyboardRemap } from '../model/KeyboardRemapping';
import { followTouchMouseAxis } from '../utils/TouchMouseFollow';
import { REMOTE_CONTROL_CATEGORIES, remoteControlCategoryItems, remoteControlCategoryLabel,
  compactControlMenuMetrics, placeCompactControlMenu, remoteControlMenuWidthLabels, estimateControlMenuTextWidth,
  RemoteMenuMetrics, RemoteMenuAnchor } from '../model/RemoteControlMenu';

class ViewportFrameCallback extends FrameCallback {
  private apply: () => void;
  constructor(apply: () => void) { super(); this.apply = apply; }
  onFrame(_frameTimeInNano: number): void { this.apply(); }
}

// Two successive frame callbacks form a UI submission boundary. Do NOT depend
// on onIdle: continuous video may leave <1 ms idle time, indefinitely delaying
// that optional callback and turning every transition into a timeout fallback.
class DisplaySwitchPaintCallback extends FrameCallback {
  private apply: () => void;
  private completed: boolean = false;
  constructor(apply: () => void) { super(); this.apply = apply; }
  onFrame(_frameTimeInNano: number): void {
    if (this.completed) return;
    this.completed = true;
    this.apply();
  }
}

interface UploadQueueItem { path: string; name: string; size: number; }
interface FileOperationResult { id: number; ok: boolean; }
interface SecondaryHeldKey { keyCode: number; deviceId: number; }
interface DesktopPasteKey {
  at: number;
  keyCode: number;
  control: number;
  hid: number;
  action: number;
  source: string;
  deviceId: number;
  modifiers: number;
  mask?: number;
}
interface DesktopPasteRequest {
  generation: number;
  revision: number;
  session: number;
  incoming: number;
  sequence: number;
  started: number;
  modifiers: number;
  keys: DesktopPasteKey[];
}
interface RemotePoint {
  x: number;
  y: number;
}
interface PadContactPair {
  firstId: number;
  secondId: number;
  first: RemotePoint;
  second: RemotePoint;
  time: number;
}
interface TouchTapStart extends RemotePoint {
  id: number;
  time: number;
}
interface DirectTapAnchor extends RemotePoint {
  time: number;
  windowX: number;
  windowY: number;
  generation: number;
  display: number;
  width: number;
  height: number;
  viewportWidth: number;
  viewportHeight: number;
  zoom: number;
  offsetX: number;
  offsetY: number;
  pan: boolean;
}

// A memory-only copy of the outgoing video. Geometry is frozen independently
// of the incoming display, whose aspect ratio may be different.
class DisplaySwitchImage {
  epoch: number;
  outgoing: boolean;
  pixelMap: image.PixelMap;
  width: number;
  height: number;
  canvasWidth: number;
  canvasHeight: number;
  zoom: number;
  x: number;
  y: number;
  constructor(pixelMap: image.PixelMap, width: number, height: number, canvasWidth: number,
    canvasHeight: number, zoom: number, x: number, y: number, epoch: number, outgoing: boolean) {
    this.epoch = epoch; this.outgoing = outgoing;
    this.pixelMap = pixelMap; this.width = width; this.height = height;
    this.canvasWidth = canvasWidth; this.canvasHeight = canvasHeight;
    this.zoom = zoom; this.x = x; this.y = y;
  }
}

class DisplaySwitchRequest {
  epoch: number;
  from: number;
  target: number;
  sign: number;
  width: number;
  height: number;
  phase: string = 'capture_old';
  committed: boolean = false;
  started: number = 0;
  rendered: number = 0;
  received: number = 0;
  generation: number = 0;
  constructor(epoch: number, from: number, target: number, sign: number, width: number, height: number) {
    this.epoch = epoch; this.from = from; this.target = target; this.sign = sign;
    this.width = width; this.height = height;
  }
}

interface KeyboardInputAnchor extends RemotePoint {
  width: number;
  height: number;
  display: number;
  time: number;
}

interface KeyboardAvoidanceInfo {
  shiftY: number;
  visibleHeight: number;
  hiddenHeight: number;
  maxManualLift: number;
  focusY: number;
  source: string;
  reason: string;
}

interface RemoteDownloadSelection extends FileDownloadRequest {
  key: string;
  size: number;
}

interface DownloadedFileCandidate {
  path: string;
  size: number;
}

const TOUCHPAD_POINTER_SPEED: number = 1.25;
const FLOATING_LAUNCHER_WIDTH: number = 52;
const FLOATING_LAUNCHER_HEIGHT: number = 46;
const FLOATING_LAUNCHER_ICON_SIZE: number = 26;
const TOUCH_MOVE_THRESHOLD: number = 12;
const TOUCHPAD_DOUBLE_TAP_TIMEOUT_MS: number = 450;
const TOUCHPAD_DOUBLE_TAP_DISTANCE: number = 48;
// Direct taps select targets, unlike touchpad taps. Allow fingertip jitter,
// not the much larger touchpad radius that could join neighbouring controls.
const DIRECT_DOUBLE_TAP_MS: number = 450;
const DIRECT_DOUBLE_TAP_DISTANCE: number = 16;
const FOLD_PAD_TAP_SLOP: number = 5;
const FOLD_PAD_TAP_MAX_MS: number = 300;
const FOLD_PAD_PAIR_JOIN_MS: number = 150;
const FOLD_PAD_DOUBLE_TAP_MS: number = 260;
const FOLD_PAD_DOUBLE_TAP_SLOP: number = 22;
const TOUCHPAD_DRAG_START_THRESHOLD: number = 18;
// A deliberate swipe suppresses tap and long-press before it can start a drag.
const TOUCH_TAP_SLOP: number = 8;
const MULTI_TOUCH_MOVE_THRESHOLD: number = 8;
const PINCH_DISTANCE_THRESHOLD: number = 12;
// RustDesk's controlled side suppresses cursor-position echoes to the input
// origin for roughly 300 ms. Keep the locally predicted cursor during that
// window so touchpad and physical-mouse movement remain visually responsive.
const LOCAL_CURSOR_ECHO_GUARD_MS: number = 360;
const EDGE_AUTO_PAN_MOUSE_DWELL_MS: number = 90;
const EDGE_AUTO_PAN_TOUCH_DWELL_MS: number = 260;
const EDGE_AUTO_PAN_FRAME_MS: number = 16;
const EDGE_AUTO_PAN_MIN_SPEED: number = 88;
const EDGE_AUTO_PAN_MAX_SPEED: number = 640;
const VIEWPORT_PAN_SPEED: number = 1.5;
const VIEWPORT_PAN_TAP_MAX_MS: number = 300;
const VIRTUAL_MOUSE_WIDTH: number = 216;
const VIRTUAL_MOUSE_HEIGHT: number = 158;
const VIRTUAL_MOUSE_POINTER_HOT_X: number = 1;
const VIRTUAL_MOUSE_POINTER_HOT_Y: number = 1;
const FALLBACK_CURSOR_WIDTH: number = 24;
const FALLBACK_CURSOR_HEIGHT: number = 25;
const FALLBACK_CURSOR_HOT_X: number = 1;
const FALLBACK_CURSOR_HOT_Y: number = 1;
const VIRTUAL_MOUSE_BUTTON_DRAG_THRESHOLD: number = 8;
const VIRTUAL_MOUSE_WHEEL_HOLD_DELAY: number = 280;
const VIRTUAL_MOUSE_WHEEL_REPEAT_INTERVAL: number = 115;
const VIRTUAL_MOUSE_WHEEL_DRAG_STEP: number = 14;
const NATIVE_MOUSE_ACTION_PRESS: number = 1;
const NATIVE_MOUSE_ACTION_RELEASE: number = 2;
const NATIVE_MOUSE_ACTION_MOVE: number = 3;
const NATIVE_MOUSE_ACTION_CANCEL: number = 13;
const NATIVE_MOUSE_BUTTON_LEFT: number = 1;
const NATIVE_MOUSE_BUTTON_RIGHT: number = 2;
const INPUT_MODE_MOUSE: string = 'mouse';
const INPUT_MODE_TOUCH: string = 'touch';
const MOBILE_ACTION_BACK: number = 0;
const MOBILE_ACTION_HOME: number = 1;
const MOBILE_ACTION_RECENTS: number = 2;
const MOBILE_ACTION_VOLUME_UP: number = 3;
const MOBILE_ACTION_VOLUME_DOWN: number = 4;
const MOBILE_ACTION_POWER: number = 5;
const VIRTUAL_MODIFIER_CTRL: number = 17;
const VIRTUAL_MODIFIER_SHIFT: number = 16;
const VIRTUAL_MODIFIER_ALT: number = 18;
const VIRTUAL_MODIFIER_META: number = 91;
const MODIFIER_MASK_CTRL: number = 1;
const MODIFIER_MASK_SHIFT: number = 2;
const MODIFIER_MASK_ALT: number = 4;
const MODIFIER_MASK_META: number = 8;
const KEYBOARD_CAPTURE_SENTINEL: string =
  '1111111111111111111111111111111111111111111111111111111111111111';
const CONTROL_TOOLBAR_DEFAULT_ORDER: string[] = [
  'displays', 'input', 'virtualMouse', 'physicalGamepad', 'virtualGamepad', 'gameMode', 'highPerformance', 'edgePan', 'keyboard', 'mobileActions', 'gestureHelp',
  'pan', 'splitKeyboard', 'chat', 'upload', 'uploadFolder', 'download', 'recording', 'recordings', 'clipboard', 'privacy', 'zoomIn', 'zoomOut', 'fullscreen', 'pip', 'orientation', 'disconnect'
];
const KEYBOARD_TOOLBAR_DEFAULT_ORDER: string[] = [
  'ctrl', 'alt', 'shift', 'meta', 'function', 'more', 'release'
];
const KEYBOARD_MORE_DEFAULT_ORDER: string[] = [
  'Left', 'Up', 'Down', 'Right',
  'Esc', 'Tab', 'Home', 'End', 'Ins', 'Del', 'PgUp', 'PgDn',
  'Ctrl+Shift+Esc', 'Ctrl+Shift+Del', 'Alt+F4', 'Ctrl+Alt+Del'
];
const LOG_DOMAIN: number = 0x0000;

@Component
struct ConnectionQualityRow {
  @StorageLink('uiLanguage') uiLanguage: string = 'zh-Hans'
  @StorageLink('roundedRectButtons') roundedRectButtons: boolean = true
  @Prop label: string;
  @Prop value: string;
  @Prop valueColor: ResourceColor = Color.White;

  build() {
    Row() {
      Text(translate(this.label, this.uiLanguage))
        .width('44%')
        .fontSize(11)
        .fontColor('#FFD2D2D2')
        .textAlign(TextAlign.End)
        .wordBreak(WordBreak.BREAK_ALL)
      Text(translate(this.value, this.uiLanguage))
        .width('56%')
        .fontSize(11)
        .fontColor(this.valueColor)
        .wordBreak(WordBreak.BREAK_ALL)
    }
    .width('100%')
    .constraintSize({ minHeight: 17 })
  }
}

@Entry
@Component
struct RemotePage {
  @StorageLink('uiLanguage') uiLanguage: string = 'zh-Hans'
  @StorageLink('roundedRectButtons') roundedRectButtons: boolean = true
  @StorageLink('isDarkMode') isDarkMode: boolean = false;
  @StorageLink('uiFontScale') uiFontScale: number = 1;
  @StorageLink('remoteOrientationMode') remoteOrientationMode: string = 'system';
  @StorageLink('remoteFollowSystemRotation') remoteFollowSystemRotation: boolean = true;
  @StorageLink('remoteExternalDisplay') remoteExternalDisplay: boolean = false;
  @StorageLink('remoteProjectionDisplayId') @Watch('onProjectionDisplayChanged') remoteProjectionDisplayId: number = -1;
  @StorageLink('appForegroundEpoch') @Watch('onAppForegroundEpochChanged') appForegroundEpoch: number = 0;
  @StorageLink('mobileActionsOffsetX') mobileActionsOffsetX: number = 0;
  @StorageLink('mobileActionsOffsetY') mobileActionsOffsetY: number = 0;
  @State connectionStatus: ConnectionStatus = ConnectionStatus.DISCONNECTED;
  @State showToolbar: boolean = true;
  @State showCommunicationPanel: boolean = false;
  @State communicationUnread: number = 0;
  @State communicationCallActive: boolean = false;
  @State zoomScale: number = 1.0;
  @State desktopViewMode: DesktopViewMode = 'adaptive';
  @State desktopCustomPercent: number = 100;
  @State desktopDensity: number = 1;
  @State desktopWindowAdjusting: boolean = false;
  private desktopWindowRequestId: number = 0;
  private desktopWindow: window.Window | undefined;
  private desktopWindowListener: ((event: window.WindowEventType) => void) | undefined;
  private desktopWindowActive: boolean = true;
  // Only PC has a window visibility observer. Unknown permits video recovery
  // but never grants unfocused hover or clipboard access.
  private desktopWindowVisible: boolean | undefined = undefined;
  private desktopReturnInputFocus: boolean = false;
  @State pcToolbarPinned: boolean = false;
  private pcToolbarCollapseTimer: number = -1;
  @State offsetX: number = 0;
  @State offsetY: number = 0;
  @State toolbarOpacity: number = 1.0;
  @State hasVideo: boolean = false;
  @State remoteWidth: number = 0;
  @State remoteHeight: number = 0;
  @State componentWidth: number = 0;
  @State componentHeight: number = 0;
  @State lastAbsX: number = 0;
  @State lastAbsY: number = 0;
  @State showKeyboardPanel: boolean = false;
  @State remoteKeyboardVisible: boolean = false;
  private remoteKeyboardEditing: boolean = false;
  private remoteKeyboardVisibilityKnown: boolean = false;
  private remoteKeyboardWindow: window.Window | undefined;
  private virtualMouseWindowListener: ((event: window.WindowEventType) => void) | undefined;
  private virtualMouseWindowInactive: boolean = false;
  private remoteKeyboardHeightListener: ((height: number) => void) | undefined;
  private remoteKeyboardFocusGeneration: number = 0;
  private remoteKeyboardCloseTimer: number = -1;
  private remoteKeyboardRefocusTimer: number = -1;
  private remoteKeyboardPointerHandoffUntil: number = 0;
  @State keyboardLauncherOffsetX: number = 0;
  @State keyboardLauncherOffsetY: number = 0;
  private keyboardLauncherDragStartX: number = 0;
  private keyboardLauncherDragStartY: number = 0;
  @State keyboardViewportHeight: number = 0;
  private keyboardLayoutWidth: number = 0;
  private keyboardLayoutHeight: number = 0;
  private keyboardWindowWidth: number = 0;
  private keyboardWindowHeight: number = 0;
  @State keyboardFocusAvailable: boolean = false;
  @State keyboardFocusRemoteX: number = 0;
  @State keyboardFocusRemoteY: number = 0;
  private keyboardFocusSource: string = 'visible_bottom';
  private keyboardInputAnchor: KeyboardInputAnchor | undefined;
  @State keyboardManualPan: boolean = false;
  @State keyboardManualShiftY: number = 0;
  @State keyboardToolsCollapsed: boolean = true;
  @State keyboardToolsOffsetX: number = 0;
  @State keyboardToolsOffsetY: number = 0;
  @State keyboardToolsPositionX: number = -1;
  @State keyboardToolsPositionY: number = -1;
  private peerPreferences: RemotePeerPreferences | undefined;
  @State gameModeEnabled: boolean = false;
  @State gameConsoleExpanded: boolean = false;
  @State gameConsoleX: number = 8;
  @State gameConsoleY: number = 80;
  private gameConsoleDragX: number = 0;
  private gameConsoleDragY: number = 0;
  private gameConsoleDragAt: number = 0;
  @State gameScreenEnabled: boolean = false;
  @State gameScreenEditing: boolean = false;
  @State gameScreenSelected: number = -1;
  @State gameScreenConfig: ScreenGameConfig = defaultScreenGameConfig();
  @State gameScreenKeys: GameScreenRenderKey[] = [];
  @State gameScreenCoexistFits: boolean = true;
  @State gameScreenCoexistCompact: boolean = false;
  private gameScreenAvoidanceLogState: string = '';
  private gamepadFloatingPlanKey: string = '';
  private gamepadFloatingPlanCache: FloatingControlPlan | undefined;
  private gameScreenKeysProfile: number = -1;
  private gameScreenDefaultLayoutPending: boolean = false;
  private gameScreenBeforeEdit: string = '';
  private gameScreenEnabledBeforeEdit: boolean = false;
  @State gameRelativeSensitivity: number = 100;
  @State highPerformanceEnabled: boolean = false;
  @State physicalGamepadEnabled: boolean = false;
  @State virtualGamepadEnabled: boolean = false;
  @State showGamepadMappingDialog: boolean = false;
  private gamepadMappingDialog?: CustomDialogController;
  private gamepadMapping: GamepadMapping = defaultGamepadMapping();
  private gamepadMapper?: GamepadMapper;
  private gamepadTimer: number = -1;
  private gamepadGeneration: number = 0;
  private gamepadNativeStarted: boolean = false;
  private gamepadRetryAt: number = 0;
  @State gameModeEffectiveFps: number = 0;
  private gameModePolicy: GameModePolicy = new GameModePolicy();
  private gameTransportHealth: GameTransportHealth = new GameTransportHealth();
  private gameTransportLastDeferredAt: number = 0;
  @State gameTransportText: string = '自动';
  private gameModeAppliedFps: number = 0;
  private gameModeRetryAfter: number = 0;
  private peerPreferenceServer: string = '';
  private rememberedHandheldZoomScale: number = 1;
  @State remoteToolbarCollapsed: boolean = false;
  @State remoteToolbarOffsetX: number = 0;
  @State remoteToolbarOffsetY: number = 0;
  @State remoteToolbarPositionX: number = -1;
  @State remoteToolbarPositionY: number = -1;
  @State remoteToolbarDockEdge: string = '';
  @State remoteToolbarHoverCursorSuppressed: boolean = false;
  private remoteToolbarDragging: boolean = false;
  private remoteToolbarDragOriginalX: number = -1;
  private remoteToolbarDragOriginalY: number = -1;
  private remoteToolbarDragOriginalOffsetX: number = 0;
  private remoteToolbarDragOriginalOffsetY: number = 0;
  private remoteToolbarDragOriginalDock: string = '';
  @State controlMenu: string = '';
  @State controlMenuProgress: number = 0;
  @State controlMenuClosing: boolean = false;
  private controlMenuAnimationEpoch: number = 0;
  private controlMenuLabelMeasureKey: string = '';
  private controlMenuLabelMeasuredWidth: number = 0;
  @State controlMenuAnchors: RemoteMenuAnchor[] = [];
  @State controlMenuPageOriginX: number = 0;
  @State controlMenuPageOriginY: number = 0;
  @State controlMenuKeyboardInset: number = 0;
  @State immersiveWindow: boolean = false;
  @State immersiveWindowTransitioning: boolean = false;
  private immersiveWindowRequestId: number = 0;
  private immersivePreferenceRestored: boolean = false;
  @State showVirtualMouse: boolean = false;
  @State virtualMouseX: number = 0;
  @State virtualMouseY: number = 0;
  @State virtualMouseLeftDown: boolean = false;
  @State virtualMouseRightDown: boolean = false;
  @State virtualMouseMiddleDown: boolean = false;
  @State showToolbarOrderEditor: boolean = false;
  @State toolbarOrderEditorKind: string = 'control';
  @State controlToolbarOrder: string[] = CONTROL_TOOLBAR_DEFAULT_ORDER.slice();
  @State keyboardToolbarOrder: string[] = KEYBOARD_TOOLBAR_DEFAULT_ORDER.slice();
  @State keyboardMoreOrder: string[] = KEYBOARD_MORE_DEFAULT_ORDER.slice();
  @State showKeyboardFunctionKeys: boolean = false;
  @State showKeyboardMoreKeys: boolean = false;
  @State virtualCtrlSelected: boolean = false;
  @State virtualShiftSelected: boolean = false;
  @State virtualAltSelected: boolean = false;
  @State virtualMetaSelected: boolean = false;
  @State canSendCtrlAltDel: boolean = false;
  @State inputMode: string = INPUT_MODE_MOUSE;
  @State keyboardCompatibilityMode: number = 0;
  @State softKeyboardMapSupported: boolean = false;
  @State softKeyboardMap: boolean = false;
  @State keyboardRemappingEnabled: boolean = false;
  @State showKeyboardMappingDialog: boolean = false;
  private keyboardMappingDialog?: CustomDialogController;
  @State relativeMouseEnabled: boolean = false;
  @State relativeMouseSupported: boolean = false;
  @State oneKvmPeer: boolean = false;
  @State cursorCompatibilityMode: string = 'auto';
  private inputCompatibilityLoaded: boolean = false;
  @State fileOnly: boolean = false;
  private waylandTextAllowed: boolean = false;
  private waylandPermissionEpoch: number = 0;
  private remotePageVisible: boolean = false;
  private waylandPromptOpen: boolean = false;
  private relativePointerSampleValid: boolean = false;
  private relativePointerX: number = 0;
  private relativePointerY: number = 0;
  @State showGestureHelp: boolean = false;
  @State gestureHelpView: string = INPUT_MODE_MOUSE;
  @State showKeyboardSettings: boolean = false;
  @State showOrientationDialog: boolean = false;
  private orientationMenuDisplayId: number = -1;
  private orientationMenuPeer: RemotePeerPreferences | undefined = undefined;
  @State orientationMenuError: string = '';
  @State glassKeyboardTab: string = 'more';
  private orientationFooterMeasureKey: string = '';
  private orientationFooterMeasuredHeight: number = 0;
  @State showMouseSettings: boolean = false;
  @State showKeyboardCalibration: boolean = false;
  @State keyboardLayoutMode: string = 'auto';
  @State keyboardHideOnSubmit: boolean = false;
  @State keyboardLayoutState: KeyboardLayoutSnapshot = { revision: 0, ready: false, count: 0,
    deviceId: -1, deviceName: '', fingerprint: '', calibrated: false, swap: false };
  private keyboardLayoutService: PhysicalKeyboardLayoutService | undefined = undefined;
  private keyboardCalibrationDialog: CustomDialogController | undefined = undefined;
  @State showMobileActions: boolean = false;
  @State isPeerAndroid: boolean = false;
  private mobileActionsPreferred: boolean = false;
  @State privacyModeState: number = 0;
  @State showLocalCursor: boolean = true;
  @State showLeftButtonHoldIndicator: boolean = false;
  @State keyboardInput: string = KEYBOARD_CAPTURE_SENTINEL;
  private keyboardComposing: boolean = false;
  private keyboardSubmitPending: boolean = false;
  private remoteKeyboardController: TextInputController = new TextInputController();
  private navigationKeys: RemoteNavigationKeys = new RemoteNavigationKeys();
  private secondaryHeldKeys: SecondaryHeldKey[] = [];
  @State showCursor: boolean = false;
  @State projectedPhysicalPointer: boolean = false;
  @State remoteCursorEmbedded: boolean = false;
  @State embeddedCursorOverlayFallback: boolean = false;
  @State cursorX: number = 0;
  @State cursorY: number = 0;
  @State cursorImageWidth: number = FALLBACK_CURSOR_WIDTH;
  @State cursorImageHeight: number = FALLBACK_CURSOR_HEIGHT;
  @State cursorHotspotX: number = FALLBACK_CURSOR_HOT_X;
  @State cursorHotspotY: number = FALLBACK_CURSOR_HOT_Y;
  @State cursorPixelMap: image.PixelMap | undefined = undefined;
  @State surfaceId: string = '';
  @State surfaceEpoch: number = 0;
  @State showRemoteSurface: boolean = true;
  @State displayCount: number = 1;
  @State currentDisplay: number = 0;
  @State remoteDisplayControls: RemoteDisplayControlInfo = new RemoteDisplayControlInfo();
  @State resolutionMenuExpanded: boolean = false;
  @State remoteResolutionSwitch: RemoteResolutionSwitch | undefined = undefined;
  @State virtualDisplayRequest: RemoteVirtualDisplayRequest | undefined = undefined;
  @State displaySwipeEnabled: boolean = true;
  @State displaySwitchHint: string = '';
  @State displaySwitchActive: boolean = false;
  @State displaySwitchImage: DisplaySwitchImage | undefined = undefined;
  @State displaySwitchIncomingImage: DisplaySwitchImage | undefined = undefined;
  @State displaySwitchImageReady: boolean = false;
  @State displaySwitchOutgoingX: number = 0;
  @State displaySwitchIncomingX: number = 0;
  private displaySwitchAnimationEpoch: number = 0;
  private displaySwitchTimer: number = -1;
  private displaySwitchCaptureBusy: boolean = false;
  private displaySwitchRequest: DisplaySwitchRequest | undefined = undefined;
  private displaySwitchHintTimer: number = -1;
  private lastDisplaySwipeAt: number = -1;
  @State fpsText: string = '0 fps';
  @State speedText: string = '0 KB/s';
  @State delayText: string = '-';
  @State delayMs: number = 0;
  @State targetBitrateText: string = '-';
  @State requestedFpsText: string = '-';
  @State requestedBitrateText: string = '-';
  @State codecText: string = '等待视频';
  @State codecNameText: string = '等待视频';
  @State hdrText: string = '-';
  @State decoderText: string = '-';
  @State routeText: string = '未知';
  @State peerSecurityState: number = 0;
  @State showQualityMonitor: boolean = false;
  @State qualityMonitorX: number = -1;
  @State qualityMonitorY: number = -1;
  @State qualityViewportWidth: number = 0;
  @State qualityViewportHeight: number = 0;
  private qualityDragStartX: number = 0;
  private qualityDragStartY: number = 0;
  private qualityLastDragAt: number = 0;
  private videoSessionGeneration: number = -1;
  private directLoginStartedAt: number = 0;
  private videoDecoderRestartRequested: boolean = false;
  @State pageWidth: number = 0;
  @State pageHeight: number = 0;
  @State foldHoverTop: number = 0;
  @State foldHoverLowerStart: number = 0;
  @State foldHoverLowerHeight: number = 0;
  @State foldHoverPadOpen: boolean = false;
  @State remoteSplitInputMode: RemoteSplitInputMode = 'none';
  @State manualSplitKeyboardEnabled: boolean = false;
  @State tabletDeck: boolean = false;
  @State tabletWorkspace: boolean = false;
  @State tabletMore: boolean = false;
  @State tabletViewOpen: boolean = false;
  private tabletToolbarWasCollapsed: boolean = false;
  @State tabletDeckDark: boolean = false;
  @State tabletDockLeft: boolean = false;
  @State tabletMac: boolean = false;
  private tabletDefaultSplit: boolean = false;
  private tabletWheelTimer: number = -1;
  private tabletWheelStart: number = 0;
  private tabletWheelLast: number = 0;
  private tabletWheelMoved: boolean = false;
  private tabletPadDragging: boolean = false;
  private foldHoverListening: boolean = false;
  private foldHoverTimer: number = -1;
  private foldAngles: number[] = [];
  private foldPadTouchId: number = -1;
  private foldPadSecondId: number = -1;
  private foldPadScroll: boolean = false;
  private foldPadMoved: boolean = false;
  private foldPadGestureAt: number = 0;
  private foldPadPairCanTap: boolean = false;
  private foldPadScrolling: boolean = false;
  private foldPadRejected: boolean = false;
  private foldPadPairFirstX: number = 0;
  private foldPadPairFirstY: number = 0;
  private foldPadPairSecondX: number = 0;
  private foldPadPairSecondY: number = 0;
  private foldPadTapTimer: number = -1;
  private foldPadTapAt: number = 0;
  private foldPadTapX: number = 0;
  private foldPadTapY: number = 0;
  private foldPadTapRemoteX: number = 0;
  private foldPadTapRemoteY: number = 0;
  private foldPadLastX: number = 0;
  private foldPadLastY: number = 0;
  private foldPadStartX: number = 0;
  private foldPadStartY: number = 0;
  private foldPadButton: number = 0;
  private foldPadButtonTouchId: number = -1;
  @State clipboardSyncEnabled: boolean = !RustDeskNapi.pcObserver;
  @State pcClipboardPermission: string = 'unknown';
  private pcClipboardRequestPending: boolean = false;
  @State fileClipboardStatus: FileClipboardStatus = new FileClipboardStatus();
  @State showRemoteFileBrowser: boolean = false;
  @State remoteDirectoryPath: string = '';
  @State remoteDirectoryEntries: RemoteDirectoryEntry[] = [];
  @State remoteDirectoryLoading: boolean = false;
  @State remoteFileSortField: string = 'name';
  @State remoteFileSortDescending: boolean = false;
  @State remoteFileBrowserMode: string = 'upload';
  @State selectedRemoteDownloads: RemoteDownloadSelection[] = [];
  @State transferProgress: number = 0;
  @State transferActive: boolean = false;
  @State transferDirection: string = 'upload';
  @State transferPhase: string = 'starting';
  @State transferTransferredBytes: number = 0;
  @State transferTotalBytes: number = 0;
  @State transferSpeedBytesPerSecond: number = 0;
  @State transferCompletedItems: number = 0;
  @State transferTotalItems: number = 0;
  @State transferCancelling: boolean = false;
  @State connectedPeerId: string = '';
  @State peerPasswordDraft: string = '';
  @State peerPasswordError: string = '';
  @State rememberPeerPassword: boolean = false;
  private peerPasswordAttemptId: number = -1;
  private peerPasswordPreviousAvoidMode?: KeyboardAvoidMode;
  @State twoFaCode: string = '';
  @State twoFaError: string = '';
  @State trustThisDevice: boolean = false;
  @State enableTrustedDevices: boolean = false;
  @State connectionError: string = '';
  private insecureFallbackPromptShown: boolean = false;
  private insecureFallbackController?: CustomDialogController;
  @State isFullScreen: boolean = false;
  @State fullscreenTransitioning: boolean = false;
  private fullscreenRequestId: number = 0;
  @State pipPhase: RemotePiPPhase = 'idle';
  @State pipSurfaceOwned: boolean = false;
  private pictureInPicture: RemotePictureInPicture | undefined;
  private pipDisconnectPending: boolean = false;
  @State isPanMode: boolean = false;
  @State edgeAutoPanEnabled: boolean = false;
  private xComponentController: XComponentController = new XComponentController();
  private toolbarTimer: number = -1;
  private remoteToolbarDragStartX: number = 0;
  private remoteToolbarDragStartY: number = 0;
  private virtualMouseDragStartX: number = 0;
  private virtualMouseDragStartY: number = 0;
  private virtualMouseLastPanX: number = 0;
  private virtualMouseLastPanY: number = 0;
  private virtualMouseDragActive: boolean = false;
  private virtualMouseInitialized: boolean = false;
  private virtualMouseButtonTouchActive: boolean = false;
  private virtualMouseButtonTouchName: string = '';
  private virtualMouseButtonTouchId: number = -1;
  private virtualMouseButtonTouchMoved: boolean = false;
  private virtualMouseButtonTouchStartX: number = 0;
  private virtualMouseButtonTouchStartY: number = 0;
  // -1/up, 1/down, 2/drag zone, 3/middle. A contact owns exactly one zone.
  @State virtualMouseSideActive: number = 0;
  private virtualMouseSideTouchId: number = -1;
  private virtualMouseSideStartX: number = 0;
  private virtualMouseSideStartY: number = 0;
  private virtualMouseSideLastY: number = 0;
  private virtualMouseSideMoved: boolean = false;
  private virtualMouseWheelTimer: number = -1;
  private virtualMouseWheelEpoch: number = 0;
  private virtualMouseLastTouchResolvedAt: number = 0;
  private lastHandheldLandscape: boolean = false;
  private handheldLayoutInitialized: boolean = false;
  private statusTimer: number = -1;
  private frameTimer: number = -1;
  private framePollGeneration: number = 0;
  private cursorTimer: number = -1;
  private nativeMouseTimer: number = -1;
  private nativeMousePollGeneration: number = 0;
  private hardwareModifierTrackingActive: boolean = false;
  private hardwareCapsLockInitialized: boolean = false;
  private lastHardwareKeySyncAt: number = 0;
  private hardwareCapsLockOn: boolean = false;
  private pointerHoverExitTimer: number = -1;
  private clipboardTimer: number = -1;
  private surfaceRebindTimer: number = -1;
  private surfaceRebindForced: boolean = false;
  private remoteDirectoryTimer: number = -1;
  private longPressTimer: number = -1;
  private tapTimer: number = -1;
  private longPressTriggered: boolean = false;
  private pendingTapRemoteX: number = 0;
  private pendingTapPointerGesture: number = 0;
  private pendingTapRemoteY: number = 0;
  private pendingTapLocalX: number = 0;
  private pendingTapLocalY: number = 0;
  private directTouchStart: TouchTapStart | undefined;
  private directTapAnchor: DirectTapAnchor | undefined;
  private touchpadDragCandidate: boolean = false;
  private touchTapSlopExceeded: boolean = false;
  private touchpadDragOriginX: number = 0;
  private touchpadDragOriginY: number = 0;
  private touchpadLastTapAt: number = 0;
  private touchpadDragStartedAt: number = 0;
  private pinchStartDistance: number = 0;
  private pinchStartScale: number = 1.0;
  private lastPinchCenterX: number = 0;
  private lastPinchCenterY: number = 0;
  private isPinching: boolean = false;
  private lastPinchEndedAt: number = 0;
  private ignoreTouchUntilNextDown: boolean = false;
  private lastStatsTime: number = 0;
  private lastStatsFrames: number = 0;
  private lastStatsBytes: number = 0;
  private decoderHealthInitialized: boolean = false;
  private lastDecoderInputFrames: number = 0;
  private lastDecodedFrames: number = 0;
  private lastPresentedFrames: number = 0;
  private videoInteractionSeq: number = 0;
  private videoQuietInputAt: number = 0;
  private videoQuietRefreshAt: number = 0;
  private videoQuietRetryPending: boolean = false;
  private videoRebindWaitAt: number = 0;
  private videoRebindStage: number = 0;
  private videoSurfaceRevision: number = -1;
  private videoRebindProgress: string = '';
  private videoSurfaceMissingAt: number = 0;
  private videoSurfaceRetryCount: number = 0;
  private videoSurfaceRecoveryRequested: boolean = false;
  private videoDecodedWithoutPresentation: boolean = false;
  private decoderStallStartedAt: number = 0;
  private videoRecoveryRefreshRequested: boolean = false;
  private videoFallbackRequested: boolean = false;
  private firstVideoWaitStartedAt: number = 0;
  private firstVideoRecoveryStage: number = 0;
  @State videoWaitingHint: string = '等待远端视频画面';
  private lastLoggedConnectionStatus: number = -1;
  private smoothFps: number = 0;
  private smoothKbps: number = 0;
  private lastMoveSentAt: number = 0;
  private touchpadFinalMovePending: boolean = false;
  private lastMouseEventAt: number = 0;
  private lastNativeMouseEventAt: number = 0;
  private physicalMouseDeduplicator: PhysicalMouseDeduplicator = new PhysicalMouseDeduplicator();
  private lastMappedPhysicalLeftUpTimestamp: number = 0;
  private lastMappedPhysicalLeftDownTimestamp: number = 0;
  private lastFallbackClickTimestamp: number = 0;
  private lastPhysicalLeftDownAt: number = 0;
  private pointerTraceAt: number = 0;
  private pointerDelivery: OrdinaryPointerDiagnostics = new OrdinaryPointerDiagnostics();
  private touchpadPointerGesture: number = 0;
  private pointerNativeMoves: number = 0;
  private pointerArkMoves: number = 0;
  private pointerViewportMoves: number = 0;
  private pointerTargetDisplayId: number = -1;
  private pointerCaptureFocused: boolean = false;
  private compatibilityLeftSequence: boolean = false;
  private pointerTouchMoves: number = 0;
  private pointerTouchThrottledMoves: number = 0;
  private pointerTouchFinalMoveRequests: number = 0;
  private pointerTouchShortFinalMoveRequests: number = 0;
  private pointerOrdinaryButtonMoveRequests: number = 0;
  private pointerViewportCursorReflows: number = 0;
  private pointerShapeCursorReflows: number = 0;
  private pointerCursorDeferred: number = 0;
  private pointerCursorDeferredStale: number = 0;
  private pointerVirtualMoves: number = 0;
  private pointerVirtualButtonMoves: number = 0;
  private pointerForwardedMoves: number = 0;
  private pointerPassiveHoverQueued: number = 0;
  private pointerFilteredEvents: number = 0;
  private pointerDuplicateEvents: number = 0;
  private pointerFallbackClicks: number = 0;
  private pointerLastSource: number = -1;
  private pointerLastTool: number = -1;
  private lastTouchEventAt: number = 0;
  private lastMappedPhysicalLeftUpAt: number = 0;
  private lastLocalPointerInputAt: number = 0;
  private localPointerInputRevision: number = 0;
  private localPointerGestureActive: boolean = false;
  private leftButtonHeldAt: number = 0;
  private preferAuthoritativeCursor: boolean = false;
  private lastPinchUpdateAt: number = 0;
  private remoteWheel: RemoteWheelNormalizer = new RemoteWheelNormalizer();
  private padContactDevice?: number;
  private padContactPair?: PadContactPair;
  private wheelDiagnosticEvents: number = 0;
  private wheelDiagnosticPads: number = 0;
  private wheelDiagnosticContacts: number = 0;
  private wheelDiagnosticZero: number = 0;
  private wheelDiagnosticDuplicate: number = 0;
  private wheelDiagnosticLimited: number = 0;
  private wheelDiagnosticQueued: number = 0;
  private wheelDiagnosticFailed: number = 0;
  private lastDisplayPollAt: number = 0;
  // The remote peer reports its current display in the login response, but it
  // does not continuously acknowledge display switches. Keep the user's local
  // selection after the initial sync instead of overwriting it during polling.
  private displayStateInitialized: boolean = false;
  // A reconnect is the same viewing session: keep the display the user was
  // watching, but never carry it into a fresh connection or another peer.
  private reconnectPreferredDisplay: number = -1;
  private displayRestoreRetryPending: boolean = false;
  private mobileActionsDragStartX: number = 0;
  private mobileActionsDragStartY: number = 0;
  private keyboardToolsDragStartX: number = 0;
  private keyboardToolsDragStartY: number = 0;
  private lastSurfaceWidth: number = 0;
  private lastSurfaceHeight: number = 0;
  private lastBoundSurfaceId: string = '';
  private lastLayoutViewportWidth: number = 0;
  private lastLayoutViewportHeight: number = 0;
  private touchStartX: number = 0;
  private touchStartY: number = 0;
  private lastTouchX: number = 0;
  private lastTouchY: number = 0;
  private touchMoved: boolean = false;
  private pointerInitialized: boolean = false;
  private leftButtonHeld: boolean = false;
  private rightButtonHeld: boolean = false;
  private multiTouchActive: boolean = false;
  private touchSequenceDraining: boolean = false;
  private touchSequenceMaxFingers: number = 0;
  private multiTouchGesture: number = 0;
  private multiTouchStartedAt: number = 0;
  private multiTouchStartCenterX: number = 0;
  private multiTouchStartCenterY: number = 0;
  private multiTouchLastCenterX: number = 0;
  private multiTouchLastCenterY: number = 0;
  private multiTouchMoved: boolean = false;
  private multiTouchRemoteX: number = 0;
  private multiTouchRemoteY: number = 0;
  private multiTouchScrollPositioned: boolean = false;
  private threeFingerGestureActive: boolean = false;
  private displaySwipe: RemoteDisplaySwipe = new RemoteDisplaySwipe();
  private threeFingerDisplayAtStart: number = 0;
  private threeFingerDisplayCountAtStart: number = 1;
  private viewportPanActive: boolean = false;
  private viewportPanFramePending: boolean = false;
  private viewportPanFrameGeneration: number = 0;
  private viewportPanTargetX: number = 0;
  private viewportPanTargetY: number = 0;
  private viewportPanUsesKeyboardShift: boolean = false;
  private viewportPanLastX: number = 0;
  private viewportPanLastY: number = 0;
  private viewportPanTap: TouchTapStart | undefined;
  private directKeyboardCommittedText: string = KEYBOARD_CAPTURE_SENTINEL;
  private keyboardEditId: number = 0;
  // Unsent input stays in memory only. It is never included in diagnostics.
  private pendingKeyboardText: string = '';
  private pendingKeyboardContextText: string = '';
  private pendingKeyboardNeedsReview: boolean = false;
  private pendingKeyboardReason: string = '';
  private pendingKeyboardRevision: number = 0;
  private pendingKeyboardDialogVisible: boolean = false;
  private pendingKeyboardCopying: boolean = false;
  private multilinePasteActive: boolean = false;
  private clipboardPolling: boolean = false;
  private lastLocalClipboardText: string = '';
  private clipboardBaselineInitialized: boolean = false;
  private clipboardInitialUploadSuppressed: boolean = false;
  private clipboardTextSynchronized: boolean = false;
  private clipboardGeneration: number = 0;
  private clipboardChangeRevision: number = 0;
  private clipboardObservedSequence: number = -1;
  private clipboardStartSequence: number = -1;
  private clipboardLastUnavailableSequence: number = -1;
  private clipboardLastLocalSequence: number = -1;
  private clipboardTextTicket: number = 0;
  private clipboardCopyOrdinal: number = 0;
  private clipboardPasteBusy: boolean = false;
  // A cancelled shortcut can still own an OS read. Manual and file paste
  // must not share that worker, but a fresh shortcut can take its next slot.
  private desktopPasteWorker: boolean = false;
  private desktopPaste: DesktopPasteRequest | undefined;
  private clipboardWriteBase: number = -1;
  private clipboardWriteInFlight: boolean = false;
  private clipboardPasteKeyHeld: boolean = false;
  private clipboardCopyKeyHeld: boolean = false;
  private clipboardCopyReleaseAt: number = 0;
  private clipboardCopyReleaseSource: string = '';
  private clipboardPasteReleaseAt: number = 0;
  private clipboardPasteReleaseSource: string = '';
  private clipboardPastePressSequence: number = -1;
  private clipboardLastLocalWasFile: boolean = false;
  private clipboardFileOfferSequence: number = -1;
  private clipboardFileReceiveId: number = 0;
  private clipboardFileAutoPublishSequence: number = -1;
  private clipboardFileAutoPublishRevision: number = -1;
  private clipboardFileWriting: boolean = false;
  private clipboardFilePublishedUris: string[] = [];
  private clipboardMonitor: RemoteClipboardMonitor = new RemoteClipboardMonitor();
  private clipboardPageHidden: boolean = false;
  private clipboardPollRequested: boolean = false;
  private clipboardPendingRemoteText: string = '';
  private clipboardWakePending: boolean = false;
  private clipboardSession: number = -1;
  private clipboardPermissionRevision: number = -1;
  private clipboardInactiveAt: number = 0;
  private clipboardRemoteRevision: number = 0;
  private clipboardRemoteAt: number = 0;
  private clipboardWriteSequence: number = -1;
  private clipboardRemoteDiagnostic: string = '';
  private clipboardReadDiagnostic: string = '';
  private clipboardWriteDiagnostic: string = '';
  private clipboardSendDiagnostic: string = '';
  private clipboardPasteDiagnostic: string = '';
  private isLeavingAfterDisconnect: boolean = false;
  @State reconnecting: boolean = false;
  @State reconnectAttempt: number = 0;
  private retryRequestGeneration: number = 0;
  private disconnectConfirmationVisible: boolean = false;
  private disconnectConfirmationEpoch: number = 0;
  private pendingUploadPath: string = '';
  @State recordingActive: boolean = false;
  private recordingDialog: CustomDialogController = new CustomDialogController({ builder: RecordingDialog(), customStyle: true });
  private uploadQueue: UploadQueueItem[] = [];
  @State uploadStaging: boolean = false;
  @State uploadPreparationCancelled: boolean = false;
  private uploadGeneration: number = 0;
  private uploadQueueDirectory: string = '';
  private fileOperationTimer: number = -1;
  private fileOperationTrace?: OperationDiagnostic;
  private transferTrace?: OperationDiagnostic;
  private transferLastDiagnosticAt: number = 0;
  private transferIgnoredDirection: boolean = false;
  @State fileOperationBusy: boolean = false;
  private nameDialog?: CustomDialogController;
  private pendingUploadName: string = '';
  private uploadFolderBytes: number = 0;
  private uploadFolderFiles: number = 0;
  private pendingDownloadRoot: string = '';
  private pendingDownloadDestinationUri: string = '';
  private pendingDownloadItems: FileDownloadRequest[] = [];
  private pendingDownloadSingleFile: boolean = false;
  private pendingDownloadAsArchive: boolean = false;
  private pendingDownloadArchivePath: string = '';
  private lastTransferSampleAt: number = 0;
  private lastTransferSampleBytes: number = 0;
  private transferHistoryStartedAt: number = 0;
  private transferHistoryDisplayName: string = '';
  private transferHistoryFileType: string = '';
  private transferHistoryItemCount: number = 0;
  private transferHistoryEstimatedBytes: number = 0;
  private transferHistoryDirection: string = 'upload';
  private remoteAudioEnabled: boolean = true;
  private fileTransferHistoryDialogController: CustomDialogController = new CustomDialogController({
    builder: FileTransferHistoryDialog(),
    autoCancel: true,
    customStyle: true,
    cornerRadius: 10,
  });
  @State fullTextContent: string = '';
  private fullTextController: CustomDialogController = new CustomDialogController({
    builder: FullTextDialog({ title: '完整信息', content: this.fullTextContent, language: this.uiLanguage,
      dark: this.isDarkMode, rectangular: this.roundedRectButtons }), autoCancel: true, customStyle: true
  });

  showFullText(content: string): void {
    this.fullTextContent = content;
    this.fullTextController.open();
  }

  showRemoteEntryDetails(entry: RemoteDirectoryEntry): void {
    this.showFullText(`${entry.name}\n${this.joinRemotePath(entry.name)}\n${translate(this.remoteEntryMetadata(entry), this.uiLanguage)}`);
  }
  private lastRemoteCursorSequence: number = -1;
  private deferredRemoteCursorSequence: number = -1;
  private deferredRemoteCursorInputRevision: number = 0;
  private lastRemoteCursorImageSequence: number = -1;
  private remoteCursorAbsX: number = 0;
  private remoteCursorAbsY: number = 0;
  private remoteCursorHotX: number = 0;
  private remoteCursorHotY: number = 0;
  private remoteCursorImageWidth: number = 0;
  private remoteCursorImageHeight: number = 0;
  private hasAuthoritativeRemoteCursor: boolean = false;
  private cursorPixelMapCache: Map<number, image.PixelMap> = new Map<number, image.PixelMap>();
  private pointerOverRemoteViewport: boolean = false;
  private systemPointerHidden: boolean = false;
  private edgePanTimer: number = -1;
  private edgePanEnteredAt: number = 0;
  private edgePanLastTickAt: number = 0;
  private edgePanVectorX: number = 0;
  private edgePanVectorY: number = 0;
  private edgePanTargetVisualX: number = 0;
  private edgePanTargetVisualY: number = 0;
  private edgePanTouchActive: boolean = false;
  private edgePanFromTouch: boolean = false;
  private edgePanMoving: boolean = false;
  private keyboardAvoidModeBeforePanel: KeyboardAvoidMode = KeyboardAvoidMode.OFFSET;
  private keyboardAvoidModeChanged: boolean = false;
  private navigationBarPolicy: RemoteNavigationBarPolicy = new RemoteNavigationBarPolicy();
  private multiDisplayMonitor?: RemoteMultiDisplayMonitor;
  @State private externalMonitorId: number = -1;
  @State private extendedRemoteDisplay: number = -1;
  private extendedOpening: boolean = false;

  aboutToAppear(): void {
    this.remotePageVisible = true;
    if (ConnectionService.latencyMonitorRequested) {
      this.showQualityMonitor = true;
      ConnectionService.latencyMonitorRequested = false;
    }
    this.clipboardPageHidden = false;
    this.clipboardMonitor.attach(() => { this.pauseClipboardSync(); });
    this.pictureInPicture = new RemotePictureInPicture((phase: RemotePiPPhase) => {
      this.pipPhase = phase;
      this.pipSurfaceOwned = phase !== 'idle';
      if (this.pipSurfaceOwned) this.clearDisplaySwitchTransition();
      if (this.foldHoverListening || this.manualSplitKeyboardEnabled) this.refreshFoldHoverLayout();
    }, () => { this.restoreSurfaceAfterPictureInPicture(); }, (stage: string, _code: number) => {
      if (this.remotePageVisible && !this.isLeavingAfterDisconnect) {
        this.showFileToast(stage === 'unsupported' ? '当前设备不支持系统画中画' :
          stage === 'disabled' ? '请在系统设置中允许 芝麻远控 使用画中画' :
          stage === 'stop' ? '画中画关闭失败，请重试或使用小窗关闭按钮' : '画中画启动失败，请稍后重试');
      }
    });
    this.fileOnly = ConnectionService.isFileOnly();
    this.manualSplitKeyboardEnabled = this.isHandheldDevice() &&
      RustDeskNapi.getOption(MANUAL_SPLIT_KEYBOARD_OPTION) === '1';
    if (deviceInfo.deviceType === 'tablet') {
      this.tabletDockLeft = RustDeskNapi.getOption(TABLET_PAD_EDGE_OPTION) === 'left';
      this.tabletDeckDark = this.isDarkMode;
      this.tabletDefaultSplit = !RustDeskNapi.getOption(MANUAL_SPLIT_KEYBOARD_OPTION);
    }
    RemoteDisplayPolicy.setActive(!this.fileOnly);
    RustDeskNapi.appendDiagnosticLog('remote-page', 'about_to_appear')
    this.connectedPeerId = AppStorage.get<string>('connectedPeerId') ?? '';
    this.peerPreferenceServer = RustDeskNapi.getOption('custom-rendezvous-server');
    this.peerPreferences?.dispose();
    this.peerPreferences = new RemotePeerPreferences(this.peerPreferenceServer, this.connectedPeerId);
    this.loadKeyboardSubmitPreference();
    this.loadGameModePreference();
    this.loadHighPerformancePreference();
    this.loadGamepadPreferences();
    this.immersivePreferenceRestored = false;
    this.resetRemoteViewportForSession();
    this.showRemoteSurface = true;
    this.insecureFallbackPromptShown = false;
    this.loadInputMode();
    this.loadLocalCursorPreference();
    this.loadEdgeAutoPanPreference();
    this.loadDisplaySwipePreference();
    this.loadVirtualMousePreference();
    this.loadMobileActionsPreference();
    this.loadToolbarOrderPreferences();
    this.loadRemoteToolbarPosition();
    this.loadPeerToolbarState();
    this.remoteAudioEnabled = RustDeskNapi.getOption('remote-audio-enabled') !== '0';
    RustDeskNapi.setRemoteAudioEnabled(this.remoteAudioEnabled);
    this.showGestureHelp = RustDeskNapi.getOption('mobile-gesture-help-shown') !== '1';
    let status: number = RustDeskNapi.getConnectionStatus();
    this.connectionStatus = status as ConnectionStatus;
    if (status === ConnectionStatus.CONNECTED) this.loadInputCompatibility();
    this.restoreImmersiveWindowPreference();
    if (status === ConnectionStatus.WAITING_2FA) {
      this.enableTrustedDevices = RustDeskNapi.getEnableTrustedDevices();
      this.prepareTwoFactorInput();
    } else if (status === ConnectionStatus.WAITING_PASSWORD) {
      this.preparePeerPasswordInput();
    }
    this.startPolling();
    if (this.fileOnly) { this.showGestureHelp = false; return; }
    if (this.isPcDevice()) {
      this.multiDisplayMonitor = new RemoteMultiDisplayMonitor((result: RemoteMultiDisplayCapability) => {
        this.externalMonitorId = result.available && result.candidates.length > 0 ? result.candidates[0].id : -1;
        if (this.externalMonitorId < 0 && this.extendedRemoteDisplay >= 0) {
          RustDeskNapi.stopSecondaryDisplay();
          this.extendedRemoteDisplay = -1;
        }
      });
      this.multiDisplayMonitor.start();
    }
    this.startRemoteKeyboardTracking();
    if (this.isHandheldDevice() && !this.remoteExternalDisplay) this.navigationBarPolicy.enter(this.remoteKeyboardWindow);
    this.startDesktopWindowTracking();
    this.startFoldHoverTracking();
    if (this.manualSplitKeyboardEnabled) this.refreshFoldHoverLayout();
    this.startRemoteCursorPolling();
    this.startNativeMousePolling();
    CommunicationService.start(() => {
      this.communicationUnread = CommunicationService.unread;
      this.communicationCallActive = CommunicationService.callState === 1 || CommunicationService.callState === 2;
    });
  }

  onPageHide(): void {
    if (!this.isPcDevice()) return;
    this.clipboardPageHidden = true;
    this.clipboardInactiveAt = 0;
    this.cancelClipboardShortcut();
  }

  onPageShow(): void {
    if (!this.clipboardPageHidden || !this.clipboardMonitor.current) return;
    this.clipboardPageHidden = false;
    if (!this.fileOnly && this.connectionStatus === ConnectionStatus.CONNECTED) {
      this.ensureClipboardSyncRunning();
      this.requestClipboardPoll();
    }
  }

  aboutToDisappear(): void {
    this.remotePageVisible = false;
    this.clearPeerPasswordInput();
    this.stopFoldHoverTracking();
    if (this.foldHoverTop > 0) this.applyFoldHoverLayout(undefined, 'none');
    this.pendingKeyboardText = '';
    this.pendingKeyboardContextText = '';
    this.pendingKeyboardRevision++;
    this.pendingKeyboardDialogVisible = false;
    this.pendingKeyboardCopying = false;
    this.multilinePasteActive = false;
    if (this.isPcDevice()) RustDeskNapi.stopSecondaryDisplay();
    this.multiDisplayMonitor?.stop();
    this.multiDisplayMonitor = undefined;
    this.stopGamepadPolling();
    this.gamepadMappingDialog?.close();
    this.showGamepadMappingDialog = false;
    this.navigationBarPolicy.leave();
    this.insecureFallbackController?.close();
    this.fullTextController?.close();
    this.remotePageVisible = false;
    this.clearDisplaySwitchHint();
    this.clearDisplaySwitchTransition();
    this.retryRequestGeneration++;
    this.disconnectConfirmationEpoch++;
    this.disconnectConfirmationVisible = false;
    ConnectionService.cancelPendingConnection();
    this.closeOrientationMenu();
    this.keyboardLayoutService?.stop();
    this.keyboardLayoutService = undefined;
    ConnectionService.configureHardwareKeyboardLayout(false);
    this.keyboardCalibrationDialog?.close();
    this.showKeyboardCalibration = this.showKeyboardSettings = this.showMouseSettings = false;
    this.keyboardMappingDialog?.close();
    this.showKeyboardMappingDialog = false;
    ConnectionService.configureKeyboardRemapping('');
    this.peerPreferences?.dispose();
    this.remoteToolbarDragging = false;
    this.remoteToolbarHoverCursorSuppressed = false;
    this.resetControlMenuAnimation();
    this.stopDesktopWindowTracking();
    this.pictureInPicture?.dispose();
    this.remoteKeyboardFocusGeneration++;
    this.stopRemoteKeyboardTracking();
    this.showKeyboardPanel = false;
    this.remoteKeyboardEditing = false;
    this.resetKeyboardCaptureBuffer();
    this.waylandPermissionEpoch++;
    this.uploadGeneration++;
    SessionRecording.stop(1);
    if (this.fileOperationTimer !== -1) clearTimeout(this.fileOperationTimer);
    this.fileOperationTrace?.end('cancelled');
    this.transferTrace?.end('cancelled', { bytes: this.transferTransferredBytes });
    RustDeskNapi.cancelFileOperation();
    this.clearUploadQueue();
    RemoteDisplayPolicy.setActive(false);
    CommunicationService.dispose();
    RustDeskNapi.appendDiagnosticLog('remote-page', 'about_to_disappear')
    if (this.toolbarTimer !== -1) { clearTimeout(this.toolbarTimer); }
    if (this.statusTimer !== -1) { clearTimeout(this.statusTimer); }
    this.stopFramePolling();
    if (this.cursorTimer !== -1) { clearTimeout(this.cursorTimer); }
    this.stopNativeMousePolling();
    this.cancelPointerHoverExit();
    this.stopEdgeAutoPan();
    this.releaseVirtualMouseButtons();
    this.releaseHeldMouseButtons('page_disappear');
    this.releaseRemoteNavigationKeys('page_disappear');
    ConnectionService.releaseModifiers();
    this.secondaryHeldKeys = [];
    if (this.surfaceRebindTimer !== -1) {
      clearTimeout(this.surfaceRebindTimer);
      this.surfaceRebindTimer = -1;
      RustDeskNapi.setSurfaceId('');
    }
    if (this.remoteDirectoryTimer !== -1) { clearTimeout(this.remoteDirectoryTimer); }
    this.stopClipboardSync();
    this.clipboardMonitor.detach();
    this.cancelActiveTouchGesture();
    this.clearLongPressTimer();
    this.clearTapTimer();
    this.cleanupPendingUploadFile();
    this.cleanupPendingDownloadFiles();
    this.releaseRemoteCursorImages();
    this.restoreKeyboardAvoidMode();
    this.pointerOverRemoteViewport = false;
    this.setSystemPointerHidden(false);
    this.restoreFullscreenOnLeave();
    this.restoreImmersiveWindowOnLeave();
  }

  onBackPress(): boolean {
    if (this.fullscreenTransitioning) return true;
    if (this.showOrientationDialog) { this.closeOrientationMenu(); return true; }
    if (this.showKeyboardSettings || this.showMouseSettings) {
      this.closeInputSettings();
      return true;
    }
    if (this.controlMenu.length > 0) {
      this.setControlMenu('');
      return true;
    }
    if (this.showCommunicationPanel) {
      this.closeCommunication();
      return true;
    }
    if (this.showToolbarOrderEditor) {
      this.showToolbarOrderEditor = false;
      return true;
    }
    if (this.showKeyboardPanel) {
      this.closeRemoteKeyboard();
      return true;
    }
    if (this.showRemoteFileBrowser) {
      this.closeRemoteFileBrowser(true);
      return true;
    }
    if (this.showGestureHelp) {
      this.showGestureHelp = false;
      return true;
    }
    if (this.showMobileActions) {
      this.setMobileActionsVisible(false);
      return true;
    }
    if (this.isFullScreen) {
      this.exitFullScreen();
      return true;
    }
    this.requestDisconnect();
    return true;
  }

  cleanupPendingUploadFile(): void {
    if (this.pendingUploadPath.length === 0) return;
    try {
      this.removeSandboxTree(this.pendingUploadPath);
    } catch (_e) {
    }
    this.pendingUploadPath = '';
  }

  startPolling(): void {
    let poll = () => {
      if (this.recordingActive && (!SessionRecording.active() || RustDeskNapi.getConnectionStatus() !== ConnectionStatus.CONNECTED)) {
        SessionRecording.stop(2); this.recordingActive = false;
        this.showFileToast('录像已停止，可在录像列表中导出；若未收到关键帧则无有效画面');
      }
      let status: number = RustDeskNapi.getConnectionStatus();
      let now: number = Date.now();
      if (status === ConnectionStatus.CONNECTING && RustDeskNapi.getConnectionRoute() === 1 &&
        !RemoteSessionBackgroundTask.isAppBackground()) {
        if (this.directLoginStartedAt === 0) this.directLoginStartedAt = now;
        if (now - this.directLoginStartedAt >= 10000 && this.retryStalledDirectConnection('login_timeout')) {
          status = ConnectionStatus.CONNECTING;
        }
      } else {
        this.directLoginStartedAt = 0;
      }
      // Native code owns transport/login budgets and the absolute attempt limit.
      // A page timer must not cut off a newly established slow relay session.
      if (ConnectionService.isManualRetryPending()) {
        status = ConnectionStatus.CONNECTING;
      } else if (status === ConnectionStatus.FAILED) {
        const failedMessage: string = ConnectionService.getLastConnectionError();
        if (ConnectionService.recoverInterruptedSession(failedMessage)) {
          this.rememberDisplayForReconnect();
          this.videoWaitingHint = '连接暂时中断，正在重新连接…';
          if (!this.reconnecting) {
            this.resetRemoteViewportForSession();
            this.displayStateInitialized = false;
          }
          status = ConnectionStatus.CONNECTING;
        }
        const recoveryHint: string = status === ConnectionStatus.FAILED ?
          ConnectionService.retryRecoverableConnectionFailure(failedMessage) : '';
        if (recoveryHint.length > 0) {
          this.rememberDisplayForReconnect();
          this.resetRemoteViewportForSession();
          this.displayStateInitialized = false;
          this.directLoginStartedAt = 0;
          this.connectionError = '';
          this.videoWaitingHint = recoveryHint;
          status = ConnectionStatus.CONNECTING;
        }
      }
      if (this.connectionStatus !== status && status !== ConnectionStatus.CONNECTED &&
        this.foldHoverTop > 0) this.applyFoldHoverLayout(undefined, 'none');
      const oldConnectionStatus = this.connectionStatus;
      this.connectionStatus = status as ConnectionStatus;
      if (oldConnectionStatus !== status && (this.foldHoverListening || this.manualSplitKeyboardEnabled)) {
        this.refreshFoldHoverLayout();
      }
      if (status !== ConnectionStatus.CONNECTED && this.displaySwitchActive) {
        this.clearDisplaySwitchTransition();
      }
      if (status === ConnectionStatus.CONNECTED) this.restoreImmersiveWindowPreference();
      else this.immersivePreferenceRestored = false;
      if (status !== ConnectionStatus.CONNECTED && this.showOrientationDialog) this.closeOrientationMenu();
      if (status !== ConnectionStatus.CONNECTED && this.pipSurfaceOwned && this.pipPhase !== 'stopping') {
        this.pictureInPicture?.stop();
      }
      ConnectionService.observeSession(status);
      this.syncPeerPasswordInput(status);
      this.reconnecting = ConnectionService.isReconnecting();
      this.reconnectAttempt = ConnectionService.getRecoveryAttempt();
      if (status === ConnectionStatus.CONNECTED && !this.inputCompatibilityLoaded && !this.fileOnly) {
        this.loadInputCompatibility();
        if (this.gameModeEnabled) {
          RustDeskNapi.setGameMode(true);
          if (!this.highPerformanceEnabled) {
            this.gameModeAppliedFps = RustDeskNapi.setGameFps(this.gameModePolicy.fps()) === 0 ? this.gameModePolicy.fps() : 0;
          }
        }
        if (this.highPerformanceEnabled) RustDeskNapi.setHighPerformance(true);
      } else if (status !== ConnectionStatus.CONNECTED) {
        if (this.directTouchStart) this.cancelActiveTouchGesture();
        this.directTapAnchor = undefined;
        this.viewportPanTap = undefined;
        this.inputCompatibilityLoaded = false;
        this.remoteToolbarHoverCursorSuppressed = false;
        this.waylandTextAllowed = false;
        this.waylandPermissionEpoch++;
        this.relativePointerSampleValid = false;
      }
      RemoteSessionBackgroundTask.syncForConnectionStatus(this.connectionStatus);
      RemoteSessionBackgroundTask.setAudioPlaybackActive(
        status === ConnectionStatus.CONNECTED && this.remoteAudioEnabled && RustDeskNapi.isRemoteAudioActive(),
        this.connectedPeerId);
      if (status !== this.lastLoggedConnectionStatus) {
        if (status === ConnectionStatus.WAITING_2FA) this.prepareTwoFactorInput();
        RustDeskNapi.appendDiagnosticLog('connection-ui', `status_changed from=${this.lastLoggedConnectionStatus} to=${status}`)
        this.lastLoggedConnectionStatus = status
      }
      this.updateSystemPointerVisibility();
      if (status === ConnectionStatus.WAITING_2FA || status === ConnectionStatus.CONNECTED) {
        let trustNotice: number = RustDeskNapi.takeTrustedDeviceNotice();
        if (trustNotice === 1) this.showFileToast('已信任此设备');
        else if (trustNotice === 2) this.showFileToast('登录成功，但未能保存信任，下次仍需验证码');
        else if (trustNotice === 3) this.showFileToast('系统安全存储不可用，暂无法保存可信设备');
      }
      if (status === ConnectionStatus.WAITING_2FA) {
        this.enableTrustedDevices = RustDeskNapi.getEnableTrustedDevices();
        let message: string = ConnectionService.getLastConnectionError();
        this.twoFaError = message === 'Wrong 2FA Code' ? '验证码错误，请重试' : '';
      } else if (status === ConnectionStatus.CONNECTED) {
        this.twoFaCode = '';
        this.twoFaError = '';
        this.connectionError = '';
      } else if (status === ConnectionStatus.FAILED) {
        this.connectionError = ConnectionService.getLastConnectionError();
        if (!this.insecureFallbackPromptShown && ConnectionService.canRetryWithoutEncryption()) {
          this.insecureFallbackPromptShown = true;
          this.checkInsecureFallback();
        }
      }
      if (status === ConnectionStatus.CONNECTED && !this.fileOnly && now - this.lastDisplayPollAt > 2000) {
        this.lastDisplayPollAt = now;
        this.displayCount = Math.max(1, RustDeskNapi.getDisplayCount());
        this.multiDisplayMonitor?.setRemoteCount(this.displayCount);
        if (this.isPcDevice()) this.extendedRemoteDisplay = RustDeskNapi.getSecondaryDisplayState().display;
        this.initializeRemoteDisplay();
        this.updateConnectionRoute();
        this.syncMobileActionsForPeer(RustDeskNapi.isPeerAndroid());
        this.canSendCtrlAltDel = ConnectionService.canSendCtrlAltDel();
        const nextPrivacyState: number = RustDeskNapi.getPrivacyModeState();
        if (nextPrivacyState === -2 && this.privacyModeState !== -2) {
          this.showFileToast('隐私屏未启用：被控端不支持、未授权或启用失败');
        }
        this.privacyModeState = nextPrivacyState;
      }
      if (status === ConnectionStatus.CONNECTED) {
        if (!this.fileOnly && (this.controlMenu === 'screens' || this.virtualDisplayRequest !== undefined)) {
          this.refreshDisplayControls();
        }
        if (!this.fileOnly) this.ensureClipboardSyncRunning();
        if (!this.fileOnly && this.isPcDevice()) this.refreshFileClipboardStatus();
        this.pollFileTransferStatus();
      }
      if (status !== ConnectionStatus.CONNECTED) {
        this.remoteResolutionSwitch = undefined;
        this.virtualDisplayRequest = undefined;
        if (this.showKeyboardPanel) this.closeRemoteKeyboard();
        this.navigationKeys.reset();
        this.keyboardComposing = false;
        this.rememberDisplayForReconnect();
        this.displayStateInitialized = false;
        this.displayRestoreRetryPending = false;
        this.isPeerAndroid = false;
        this.privacyModeState = 0;
        this.canSendCtrlAltDel = false;
        this.showMobileActions = false;
        this.hasVideo = false;
        this.routeText = '未连接';
        this.pauseClipboardSync();
      }
      this.statusTimer = setTimeout(poll, 1000);
    };
    this.statusTimer = setTimeout(poll, 200);
  }

  onSurfaceReady(): void {
    let surfaceId: string = this.xComponentController.getXComponentSurfaceId();
    this.surfaceId = surfaceId;
    RustDeskNapi.appendDiagnosticLog('surface', `xcomponent_ready id_length=${surfaceId.length}`)
    this.bindSurfaceIfReady();
    this.startFramePolling();
    // Get component size for coordinate mapping
    let ctx = this.xComponentController.getXComponentContext();
    if (ctx != undefined) {
      // XComponent size is typically full screen
    }
  }

  onAreaChangeCallback(oldValue: Area, newValue: Area): void {
    this.relativePointerSampleValid = false;
    this.componentWidth = newValue.width as number;
    this.componentHeight = this.foldHoverTop <= 0 && this.showKeyboardPanel && this.isHandheldDevice() && this.keyboardViewportHeight > 0 ?
      this.keyboardViewportHeight : newValue.height as number;
    if (this.lastSurfaceWidth <= 0 || this.lastSurfaceHeight <= 0) {
      this.bindSurfaceIfReady();
      return;
    }
    this.scheduleSurfaceRebindIfSizeChanged();
  }

  startFramePolling(): void {
    this.stopFramePolling();
    const generation: number = this.framePollGeneration;
    const sample = (): void => {
      let frame: VideoFrameInfo = RustDeskNapi.getVideoFrame();
      if (frame.generation !== undefined && frame.generation !== this.videoSessionGeneration) {
        this.videoSessionGeneration = frame.generation;
        this.resetRemoteViewportForSession();
        this.lastStatsTime = 0;
        this.lastStatsFrames = 0;
        this.lastStatsBytes = 0;
        this.smoothFps = 0;
        this.smoothKbps = 0;
        this.gameModePolicy.reset();
        this.gameTransportHealth.reset();
        this.gameTransportLastDeferredAt = 0;
        this.gameModeAppliedFps = 0;
      }
      const security: number = frame.security ?? 0;
      if (security === 2 && this.peerSecurityState !== 2 && !ConnectionService.isRememberedInsecureSession()) {
        try {
          this.getUIContext().getPromptAction().showToast({
            message: translate('此连接未启用端到端加密，请仅在可信网络使用', this.uiLanguage), duration: 3000
          });
        } catch (_error) {}
      }
      this.peerSecurityState = security;
      // Quality information is independent from the latest-frame readiness
      // flag. Keep it updating while the native surface is already rendering,
      // including during a short surface/generation rebind.
      this.updateStats(frame);
      this.updateGameModePolicy(frame);
      this.updateGameTransportHealth(frame);
      this.checkFirstVideoHealth(frame);
      this.checkDecoderHealth(frame);
      if (frame.hasFrame) {
        let firstVideoFrame: boolean = !this.hasVideo;
        if (firstVideoFrame) {
          this.hasVideo = true;
        }
        if (frame.width > 0 && frame.height > 0 && (frame.width !== this.remoteWidth || frame.height !== this.remoteHeight)) {
          let previousWidth: number = this.remoteWidth;
          let previousHeight: number = this.remoteHeight;
          this.remoteWidth = frame.width;
          this.remoteHeight = frame.height;
          if (this.remoteResolutionSwitch !== undefined) this.resetPointerAfterResolutionChange();
          this.pointerDelivery?.invalidateQueuedMove();
          this.clearKeyboardInputAnchor('remote_size_changed');
          this.pictureInPicture?.updateContentSize(frame.width, frame.height);
          this.resetViewportTransform();
          RustDeskNapi.appendDiagnosticLog('video-layout',
            `decoded_size width=${frame.width} height=${frame.height} previous=${previousWidth}x${previousHeight}`)
          const layoutGeneration = this.videoSessionGeneration;
          const layoutDisplay = this.currentDisplay;
          setTimeout(() => {
            if (generation === this.framePollGeneration && layoutGeneration === this.videoSessionGeneration &&
              layoutDisplay === this.currentDisplay && this.connectionStatus === ConnectionStatus.CONNECTED) {
              // Learning the dimensions of the first presented frame is not
              // itself a resize. Still rebind on a real target/fitted size change.
              this.scheduleSurfaceRebindIfSizeChanged(previousWidth > 0 && previousHeight > 0);
            }
          }, 0);
        }
      }
      this.pollDisplayResolution(frame);
    };
    let failed: boolean = false;
    const poll = (): void => {
      if (generation !== this.framePollGeneration) return;
      try {
        sample();
        if (failed) RustDeskNapi.appendDiagnosticLog('video-recovery', 'poll_resumed');
        failed = false;
      } catch (_error) {
        // One transient surface error must not permanently stop the watchdog.
        if (!failed) RustDeskNapi.appendDiagnosticLog('video-recovery', 'poll_failed retry_ms=1000');
        failed = true;
      } finally {
        if (generation === this.framePollGeneration) {
          this.frameTimer = setTimeout(poll, failed ? 1000 : 250);
        }
      }
    };
    this.frameTimer = setTimeout(poll, 100);
  }

  onAppForegroundEpochChanged(): void {
    if (this.directTouchStart || this.viewportPanActive) this.cancelActiveTouchGesture();
    this.remoteWheel.reset();
    this.padContactPair = undefined;
    this.padContactDevice = undefined;
    this.directTapAnchor = undefined;
    if (this.desktopPaste) this.cancelClipboardShortcut();
    this.remoteToolbarHoverCursorSuppressed = false;
    this.relativePointerSampleValid = false;
    ConnectionService.recordNetworkSnapshot();
    const status: ConnectionStatus = RustDeskNapi.getConnectionStatus() as ConnectionStatus;
    this.connectionStatus = status;
    this.syncPeerPasswordInput(status);
    if (this.foldHoverListening || this.manualSplitKeyboardEnabled) this.refreshFoldHoverLayout();
    RemoteSessionBackgroundTask.syncForConnectionStatus(status);
    if (status !== ConnectionStatus.CONNECTED) {
      return;
    }
    this.clipboardChangeRevision++;
    this.requestClipboardPoll();
    RustDeskNapi.appendDiagnosticLog('remote-page', `foreground_resume epoch=${this.appForegroundEpoch}`)
    this.showRemoteSurface = true;
    const generation = this.videoSessionGeneration;
    const display = this.currentDisplay;
    setTimeout(() => {
      if (!this.videoTaskCurrent(generation, display)) {
        return;
      }
      this.bindSurfaceIfReady();
      this.startFramePolling();
      this.startRemoteCursorPolling();
      this.startNativeMousePolling();
    }, 180);
  }

  stopFramePolling(): void {
    this.framePollGeneration += 1;
    if (this.frameTimer !== -1) {
      clearTimeout(this.frameTimer);
      this.frameTimer = -1;
    }
  }

  resetViewportTransform(): void {
    // A live resize can happen with a finger holding the left button down.
    if (this.directTouchStart) this.cancelActiveTouchGesture();
    this.directTapAnchor = undefined;
    this.viewportPanTap = undefined;
    this.discardViewportPanFrame();
    this.touchpadFinalMovePending = false;
    this.relativePointerSampleValid = false;
    this.stopEdgeAutoPan();
    this.zoomScale = this.rememberedHandheldZoomScale ?? 1.0;
    this.offsetX = 0;
    this.offsetY = 0;
    this.isPanMode = false;
    this.viewportPanActive = false;
    this.pinchStartScale = 1.0;
    this.pinchStartDistance = 0;
    this.isPinching = false;
    if (this.desktopViewMode === 'original' || this.desktopViewMode === 'custom') this.syncDesktopViewScale();
  }

  resetRemoteViewportForSession(): void {
    if (this.desktopPaste) this.cancelClipboardShortcut();
    if (this.surfaceRebindTimer >= 0) {
      clearTimeout(this.surfaceRebindTimer);
      this.surfaceRebindTimer = -1;
    }
    this.surfaceRebindForced = false;
    this.remoteDisplayControls = new RemoteDisplayControlInfo();
    this.resolutionMenuExpanded = false;
    this.remoteResolutionSwitch = undefined;
    this.virtualDisplayRequest = undefined;
    this.displayRestoreRetryPending = false;
    this.remoteToolbarHoverCursorSuppressed = false;
    this.clearKeyboardInputAnchor('session_reset');
    this.pointerInitialized = false;
    this.lastAbsX = 0;
    this.lastAbsY = 0;
    this.remoteWheel.reset();
    this.padContactDevice = undefined;
    this.padContactPair = undefined;
    const mode: string = this.peerPreferences?.get('desktop-view-mode') ?? '';
    this.desktopViewMode = mode === 'original' || mode === 'custom' ? mode : 'adaptive';
    const percent: number = Number(this.peerPreferences?.get('desktop-custom-percent') || '100');
    this.desktopCustomPercent = Number.isFinite(percent) ? Math.max(25, Math.min(300, percent)) : 100;
    const zoom: number = Number(this.peerPreferences?.get('handheld-zoom') || '1');
    this.rememberedHandheldZoomScale = this.peerPreferences && !this.isPcDevice() && Number.isFinite(zoom) ?
      Math.max(0.5, Math.min(5, zoom)) : 1;
    // Never send an old session's button release to the newly connected peer.
    if (this.directTouchStart) {
      this.clearLongPressTimer();
      this.directTouchStart = undefined;
    }
    this.resetViewportTransform();
    this.physicalMouseDeduplicator.clear();
    this.compatibilityLeftSequence = false;
    this.lastMappedPhysicalLeftUpAt = 0;
    this.lastMappedPhysicalLeftUpTimestamp = 0;
    this.lastMappedPhysicalLeftDownTimestamp = 0;
    this.lastFallbackClickTimestamp = 0;
    this.lastPhysicalLeftDownAt = 0;
    this.projectedPhysicalPointer = false;
    this.pointerDelivery?.resetSession();
    this.touchpadPointerGesture = 0;
    this.pendingTapPointerGesture = 0;
    this.resetPointerDiagnostics();
    this.hasVideo = false;
    this.remoteWidth = 0;
    this.remoteHeight = 0;
    this.showCursor = false;
    this.remoteCursorEmbedded = false;
    this.embeddedCursorOverlayFallback = false;
    this.lastRemoteCursorSequence = -1;
    this.deferredRemoteCursorSequence = -1;
    this.deferredRemoteCursorInputRevision = 0;
    this.lastRemoteCursorImageSequence = -1;
    this.hasAuthoritativeRemoteCursor = false;
    this.cursorPixelMap = undefined;
    this.remoteCursorHotX = 0;
    this.remoteCursorHotY = 0;
    this.remoteCursorImageWidth = 0;
    this.remoteCursorImageHeight = 0;
    this.localPointerGestureActive = false;
    this.lastLocalPointerInputAt = 0;
    this.localPointerInputRevision = 0;
    this.leftButtonHeld = false;
    this.rightButtonHeld = false;
    this.leftButtonHeldAt = 0;
    this.preferAuthoritativeCursor = false;
    this.showLeftButtonHoldIndicator = false;
    this.touchpadDragCandidate = false;
    this.touchpadLastTapAt = 0;
    this.virtualMouseDragActive = false;
    this.virtualMouseInitialized = false;
    this.decoderHealthInitialized = false;
    this.lastDecoderInputFrames = 0;
    this.lastDecodedFrames = 0;
    this.lastPresentedFrames = 0;
    this.videoInteractionSeq = 0;
    this.videoQuietInputAt = 0;
    this.videoQuietRefreshAt = 0;
    this.videoQuietRetryPending = false;
    this.videoRebindWaitAt = 0;
    this.videoRebindStage = 0;
    this.videoSurfaceRevision = -1;
    this.videoRebindProgress = '';
    this.videoSurfaceMissingAt = 0;
    this.videoSurfaceRetryCount = 0;
    this.videoSurfaceRecoveryRequested = false;
    this.videoDecodedWithoutPresentation = false;
    this.decoderStallStartedAt = 0;
    this.videoRecoveryRefreshRequested = false;
    this.videoFallbackRequested = false;
    this.videoDecoderRestartRequested = false;
    this.firstVideoWaitStartedAt = 0;
    this.firstVideoRecoveryStage = 0;
    this.videoWaitingHint = '等待远端视频画面';
    this.speedText = '0 KB/s';
    this.fpsText = '0 fps';
    this.delayMs = 0;
    this.delayText = '-';
    this.targetBitrateText = '-';
    this.requestedFpsText = '-';
    this.requestedBitrateText = '-';
    this.codecText = '等待视频';
    this.codecNameText = '等待视频';
    this.hdrText = '-';
    this.decoderText = '-';
  }

  checkFirstVideoHealth(frame: VideoFrameInfo): void {
    if (this.connectionStatus !== ConnectionStatus.CONNECTED || frame.hasFrame || this.hasVideo ||
      (frame.renderedFrames ?? 0) > 0 || this.videoRecoveryPaused()) {
      this.firstVideoWaitStartedAt = 0;
      return;
    }
    if (this.firstVideoWaitStartedAt === 0) {
      this.firstVideoWaitStartedAt = Date.now();
    }
    const elapsed: number = Date.now() - this.firstVideoWaitStartedAt;
    if (elapsed >= 4000 && this.firstVideoRecoveryStage === 0) {
      this.firstVideoRecoveryStage = 1;
      const result: number = RustDeskNapi.refreshVideo();
      RustDeskNapi.appendDiagnosticLog('video-recovery',
        `first_frame_missing action=refresh result=${result} input=${frame.totalFrames ?? 0}`);
    }
    if (elapsed >= 10000 && this.firstVideoRecoveryStage === 1) {
      this.firstVideoRecoveryStage = 2;
      if ((frame.totalFrames ?? 0) === 0 && this.retryStalledDirectConnection('first_frame_timeout')) {
        return;
      }
      // Renegotiate only when no encoded frames arrive. Decoder stalls have
      // their own recovery path below, to avoid repeatedly changing codecs.
      if ((frame.totalFrames ?? 0) === 0 && !this.videoFallbackRequested) {
        const result: number = RustDeskNapi.fallbackVideoToVp9();
        this.videoFallbackRequested = result === 0 || result === -3;
        RustDeskNapi.appendDiagnosticLog('video-recovery',
          `first_frame_missing action=negotiate_vp9 result=${result}`);
      }
    }
    if (elapsed >= 20000 && this.firstVideoRecoveryStage === 2) {
      this.firstVideoRecoveryStage = 3;
      this.videoWaitingHint = (frame.totalFrames ?? 0) === 0 ?
        '已连接，但远端未发送画面。请检查远端屏幕录制权限或重连，并导出诊断日志。' :
        '已收到视频，但暂未显示画面。请重连并导出诊断日志。';
      RustDeskNapi.appendDiagnosticLog('video-recovery',
        `first_frame_missing recovery_exhausted input=${frame.totalFrames ?? 0} decoded=${frame.decodedFrames ?? 0}`);
    }
  }

  retryStalledDirectConnection(reason: string): boolean {
    if (!ConnectionService.retryDirectViaRelay(reason)) return false;
    this.rememberDisplayForReconnect();
    this.resetRemoteViewportForSession();
    this.displayStateInitialized = false;
    this.directLoginStartedAt = 0;
    this.connectionStatus = ConnectionStatus.CONNECTING;
    this.videoWaitingHint = '直连未收到响应，正在通过中继重试';
    return true;
  }

  rememberDisplayForReconnect(): void {
    if (this.displayStateInitialized && this.currentDisplay >= 0 && this.currentDisplay < this.displayCount) {
      this.reconnectPreferredDisplay = this.currentDisplay;
      RustDeskNapi.appendDiagnosticLog('video-layout',
        `display_reconnect_saved selected=${this.currentDisplay} count=${this.displayCount}`);
    }
  }

  initializeRemoteDisplay(): void {
    if (this.displayStateInitialized) return;
    // The peer's login response identifies its default/primary display. Screen
    // index 0 can be a secondary monitor that is black on the Windows logon desktop.
    const remoteDefault: number = RustDeskNapi.getCurrentDisplay();
    const requested: number = this.reconnectPreferredDisplay;
    const requestedValid: boolean = Number.isInteger(requested) && requested >= 0 && requested < this.displayCount;
    const remoteValid: boolean = Number.isInteger(remoteDefault) && remoteDefault >= 0 && remoteDefault < this.displayCount;
    const selected: number = requestedValid ? requested : remoteValid ? remoteDefault : 0;
    const source: string = requestedValid ? 'reconnect' : remoteValid ? 'remote_default' : 'first_available';
    const reason: string = requestedValid ? 'previous_selection' : requested >= 0 ?
      'previous_display_unavailable' : remoteValid ? 'fresh_session' : 'remote_default_invalid';
    // A failed native request may already have updated its local selection.
    // Retry explicitly instead of mistaking that value for a successful switch.
    const switchRequired: boolean = selected !== remoteDefault || this.displayRestoreRetryPending;
    const result: number = switchRequired ? RustDeskNapi.switchDisplay(selected) : 0;
    RustDeskNapi.appendDiagnosticLog('video-layout',
      `display_restore requested=${requested} remote_default=${remoteDefault} selected=${selected} ` +
      `count=${this.displayCount} source=${source} reason=${reason} switch_required=${switchRequired} result=${result} ` +
      `retry_pending=${this.displayRestoreRetryPending}`);
    if (result !== 0) {
      this.displayRestoreRetryPending = true;
      hilog.error(LOG_DOMAIN, 'StarRustDesk', `Initial display switch failed result=${result}`);
      return;
    }
    if (this.currentDisplay !== selected) this.pointerDelivery?.resetTarget();
    this.currentDisplay = selected;
    this.reconnectPreferredDisplay = -1;
    this.displayRestoreRetryPending = false;
    this.displayStateInitialized = true;
    if (switchRequired) {
      const refreshResult: number = RustDeskNapi.refreshVideo();
      RustDeskNapi.appendDiagnosticLog('video-layout',
        `display_restore_refresh selected=${selected} result=${refreshResult}`);
    }
  }

  // A still desktop may legitimately send nothing. Only probe after a
  // successfully written interaction and never replay that input. Silence
  // alone must not switch codec, rebuild a surface or disconnect the peer.
  videoRecoveryPaused(): boolean {
    return RemoteSessionBackgroundTask.isAppBackground() || this.pipSurfaceOwned ||
      this.desktopWindowVisible === false || this.remotePageVisible === false || this.displaySwitchActive ||
      this.remoteResolutionSwitch !== undefined || this.surfaceRebindTimer >= 0 ||
      this.isLeavingAfterDisconnect || this.fileOnly;
  }

  checkQuietVideo(frame: VideoFrameInfo, now: number, progress: boolean): void {
    const seq: number = frame.interactionSeq ?? 0;
    const interacted: boolean = seq > this.videoInteractionSeq;
    this.videoInteractionSeq = seq;
    if (progress || !frame.hasFrame || this.decoderStallStartedAt > 0 || frame.surfaceReady === false) {
      this.videoQuietInputAt = 0;
      this.videoQuietRetryPending = false;
      return;
    }
    if (interacted && this.videoQuietInputAt === 0) this.videoQuietInputAt = now;
    const followUp: boolean = this.videoQuietRetryPending === true;
    if (!followUp && (this.videoQuietInputAt === 0 || now - this.videoQuietInputAt < 1500)) return;
    // One bounded follow-up. Do not consume an interaction during cooldown.
    if (this.videoQuietRefreshAt > 0 && now - this.videoQuietRefreshAt < 6000) return;
    const quietMs: number = now - (followUp ? this.videoQuietRefreshAt : this.videoQuietInputAt);
    this.videoQuietInputAt = 0;
    this.videoQuietRetryPending = !followUp;
    this.videoQuietRefreshAt = now;
    const result: number = RustDeskNapi.refreshVideo();
    RustDeskNapi.appendDiagnosticLog('video-recovery',
      `after_input action=request_keyframe quiet_ms=${quietMs} retry=${followUp ? 1 : 0} result=${result}`);
  }

  recoverVideoSurface(reason: string): boolean {
    if (!this.remotePageVisible || this.isLeavingAfterDisconnect || this.pipSurfaceOwned || this.fileOnly ||
      this.desktopWindowVisible === false || this.displaySwitchActive || this.surfaceRebindTimer !== -1 ||
      this.remoteResolutionSwitch !== undefined || this.componentWidth <= 0 || this.componentHeight <= 0) return false;
    const target: string = this.readCurrentSurfaceId();
    if (target.length === 0) return false;
    RustDeskNapi.appendDiagnosticLog('video-recovery', `action=repair_surface reason=${reason}`);
    if (this.lastBoundSurfaceId.length === 0) {
      this.surfaceId = target;
      this.bindSurfaceIfReady();
    } else {
      this.scheduleSurfaceRebindIfSizeChanged(true);
    }
    return true;
  }

  checkReboundPresentation(frame: VideoFrameInfo, now: number): void {
    // Native clears hasFrame on a real rebind, not on a same-target resume.
    // Totals include the previous target. No new packets means there is no
    // evidence of a decoder fault: ask for fresh output, never change codec.
    if (frame.hasFrame || (frame.renderedFrames ?? 0) === 0) {
      if (this.videoRebindWaitAt > 0 && frame.hasFrame) {
        RustDeskNapi.appendDiagnosticLog('video-recovery',
          `surface_first_presented wait_ms=${now - this.videoRebindWaitAt}`);
      }
      this.videoRebindWaitAt = 0;
      this.videoRebindStage = 0;
      return;
    }
    if (!this.videoRebindWaitAt) {
      this.videoRebindWaitAt = now;
      this.videoRebindStage = 0;
      this.videoRebindProgress = '';
    }
    // A single post-bind frame can arrive before the first UI poll. Prefer
    // target-local evidence; only older native builds need the delta fallback.
    const decoded: boolean = frame.surfaceHasDecoded ?? ((frame.decodedFrames ?? 0) > this.lastDecodedFrames);
    const received: boolean = frame.surfaceHasInput ?? ((frame.totalFrames ?? 0) > this.lastDecoderInputFrames);
    if (decoded || (received && !this.videoRebindProgress)) {
      const state: string = decoded ? 'decoded_not_presented' : 'input_not_decoded';
      if (this.videoRebindProgress !== state) {
        this.videoRebindProgress = state;
        RustDeskNapi.appendDiagnosticLog('video-recovery',
          `surface_wait state=${state} wait_ms=${now - this.videoRebindWaitAt}`);
      }
    }
    if (this.videoRebindProgress) {
      if ((frame.codec ?? 0) > 0 && !this.videoFallbackRequested && !this.decoderStallStartedAt) {
        this.decoderStallStartedAt = now;
      }
      this.videoDecodedWithoutPresentation = this.videoRebindProgress === 'decoded_not_presented';
      return;
    }
    const wait = now - this.videoRebindWaitAt;
    if ((this.videoRebindStage === 0 && wait >= 1200) || (this.videoRebindStage === 1 && wait >= 4000)) {
      this.videoRebindStage++;
      const result = RustDeskNapi.refreshVideo();
      RustDeskNapi.appendDiagnosticLog('video-recovery',
        `surface_wait action=request_keyframe attempt=${this.videoRebindStage} wait_ms=${wait} result=${result}`);
    } else if (this.videoRebindStage === 2 && wait >= 8000) {
      this.videoRebindStage++;
      RustDeskNapi.appendDiagnosticLog('video-recovery', 'surface_wait no_new_video');
    }
  }

  checkDecoderHealth(frame: VideoFrameInfo): void {
    if (this.connectionStatus !== ConnectionStatus.CONNECTED || this.videoRecoveryPaused()) {
      this.decoderStallStartedAt = 0;
      this.decoderHealthInitialized = false;
      this.videoQuietInputAt = 0;
      this.videoQuietRetryPending = false;
      this.videoRebindWaitAt = 0;
      this.videoSurfaceMissingAt = 0;
      return;
    }
    const now: number = Date.now();
    const totalFrames: number = frame.totalFrames ?? 0;
    const decodedFrames: number = frame.decodedFrames ?? 0;
    const presented: number = frame.renderedFrames ?? decodedFrames;
    const codec: number = frame.codec ?? 0;
    // Native surface creation can fail even with a non-empty surface ID.
    // Allow normal resize/PiP transitions to settle; bound retries per outage.
    if (frame.surfaceReady === false && !this.pipSurfaceOwned) {
      this.videoQuietInputAt = 0;
      this.videoQuietRetryPending = false;
      this.videoRebindWaitAt = 0;
      this.videoInteractionSeq = frame.interactionSeq ?? 0;
      if (!this.videoSurfaceMissingAt) this.videoSurfaceMissingAt = now;
      if (this.videoSurfaceRetryCount < 2 &&
        now - this.videoSurfaceMissingAt >= (this.videoSurfaceRetryCount === 0 ? 900 : 3000) &&
        this.recoverVideoSurface('not_ready')) {
        this.videoSurfaceRetryCount++;
        this.videoSurfaceMissingAt = now;
      }
      return;
    }
    this.videoSurfaceMissingAt = 0;
    this.videoSurfaceRetryCount = 0;
    if (frame.surfaceRevision !== undefined && frame.surfaceRevision !== this.videoSurfaceRevision) {
      // The resize timer may begin and end between polls. Do not transfer a
      // previous target's stall or renew the retry budget until we see output.
      this.videoSurfaceRevision = frame.surfaceRevision;
      this.videoRebindWaitAt = 0;
      this.decoderHealthInitialized = false;
      this.decoderStallStartedAt = 0;
      this.videoDecodedWithoutPresentation = false;
      this.videoQuietInputAt = 0;
      this.videoQuietRetryPending = false;
    }
    if (!this.decoderHealthInitialized) {
      this.checkReboundPresentation(frame, now);
      this.decoderHealthInitialized = true;
      this.lastDecoderInputFrames = totalFrames;
      this.lastDecodedFrames = decodedFrames;
      this.lastPresentedFrames = presented;
      this.videoInteractionSeq = frame.interactionSeq ?? 0;
      if (frame.hasFrame) {
        this.videoDecodedWithoutPresentation = false;
        this.videoSurfaceRecoveryRequested = false;
        this.videoRecoveryRefreshRequested = false;
        this.videoDecoderRestartRequested = false;
        this.videoFallbackRequested = false;
      } else if (totalFrames > 0 && presented === 0 && codec > 0) {
        this.decoderStallStartedAt = now;
        this.videoDecodedWithoutPresentation = decodedFrames > 0;
      }
      return;
    }

    const receivedMore: boolean = totalFrames > this.lastDecoderInputFrames;
    const decodedMore: boolean = decodedFrames > this.lastDecodedFrames;
    const awaitingRebind: boolean = !frame.hasFrame && (frame.renderedFrames ?? 0) > 0;
    const presentedMore: boolean = !awaitingRebind && presented > this.lastPresentedFrames;
    if (presentedMore || codec === 0) {
      if (presentedMore && (this.videoRecoveryRefreshRequested || this.videoSurfaceRecoveryRequested)) {
        RustDeskNapi.appendDiagnosticLog('video-recovery', 'presentation_resumed');
      }
      this.decoderStallStartedAt = 0;
      this.videoDecodedWithoutPresentation = false;
      this.videoSurfaceRecoveryRequested = false;
      this.videoRecoveryRefreshRequested = false;
      // A recovered stream may stall again after another resize/background
      // transition. Recovery is bounded per stall, not disabled for the session.
      this.videoDecoderRestartRequested = false;
      this.videoFallbackRequested = false;
    } else if (!awaitingRebind && (receivedMore || decodedMore)) {
      if (this.decoderStallStartedAt === 0) this.decoderStallStartedAt = now;
      if (decodedMore) this.videoDecodedWithoutPresentation = true;
    }
    this.checkReboundPresentation(frame, now);
    this.checkQuietVideo(frame, now, receivedMore || decodedMore || presentedMore);

    if (codec > 0 && this.decoderStallStartedAt > 0 && !this.videoFallbackRequested) {
      const stalledFor: number = now - this.decoderStallStartedAt;
      const codecName: string = this.videoCodecName(codec);
      if (stalledFor >= 1200 && !this.videoRecoveryRefreshRequested) {
        this.videoRecoveryRefreshRequested = true;
        RustDeskNapi.refreshVideo();
        RustDeskNapi.appendDiagnosticLog('video-recovery',
          `codec=${codecName} stalled action=request_keyframe stalled_ms=${stalledFor} input=${totalFrames} decoded=${decodedFrames} presented=${presented}`)
        hilog.warn(LOG_DOMAIN, 'StarRustDesk', `${codecName} has input but no presented output; requested key frame`);
      }
      if (stalledFor >= 2100 && this.videoDecodedWithoutPresentation && !this.videoSurfaceRecoveryRequested &&
        !this.videoDecoderRestartRequested && this.recoverVideoSurface('decoded_not_presented')) {
        this.videoSurfaceRecoveryRequested = true;
      }
      if (stalledFor >= 3500 && !this.videoDecoderRestartRequested && this.surfaceRebindTimer === -1) {
        this.videoDecoderRestartRequested = true;
        const result: number = RustDeskNapi.restartVideoDecoder();
        RustDeskNapi.appendDiagnosticLog('video-recovery',
          `codec=${codecName} stalled action=restart_decoder result=${result}`);
      }
      if (codec !== 2 && stalledFor >= 7000 && this.videoDecoderRestartRequested) {
        const result: number = RustDeskNapi.fallbackVideoToVp9();
        if (result === 0) {
          this.videoFallbackRequested = true;
          this.decoderStallStartedAt = 0;
          RustDeskNapi.appendDiagnosticLog('video-recovery',
            `codec=${codecName} stalled action=fallback_vp9 stalled_ms=${stalledFor} input=${totalFrames} decoded=${decodedFrames}`)
          hilog.warn(LOG_DOMAIN, 'StarRustDesk', `${codecName} decoder stalled; requested VP9 fallback`);
        } else {
          // Do not spin on a disconnected sender or unsupported decoder.
          this.videoFallbackRequested = true;
          RustDeskNapi.appendDiagnosticLog('video-recovery', `fallback_vp9_failed result=${result}`)
          hilog.error(LOG_DOMAIN, 'StarRustDesk', `VP9 fallback request failed result=${result}`);
        }
      }
    }

    this.lastDecoderInputFrames = totalFrames;
    this.lastDecodedFrames = decodedFrames;
    this.lastPresentedFrames = presented;
  }

  onProjectionDisplayChanged(): void {
    if (this.showOrientationDialog) this.closeOrientationMenu();
    this.remoteToolbarHoverCursorSuppressed = false;
    this.physicalMouseDeduplicator.clear();
    this.compatibilityLeftSequence = false;
    this.relativePointerSampleValid = false;
    this.projectedPhysicalPointer = false;
    this.pointerDelivery?.resetTarget();
    this.resetPointerDiagnostics();
    if (!this.remotePageVisible) return;
    if (!this.fileOnly) this.startRemoteKeyboardTracking();
    if (this.foldHoverListening || this.manualSplitKeyboardEnabled) this.refreshFoldHoverLayout();
    this.releaseHeldMouseButtons('projection_display_changed');
    RustDeskNapi.appendDiagnosticLog('projection',
      `input_display_changed display=${this.remoteProjectionDisplayId} external=${this.remoteExternalDisplay} ` +
      `input_route=${this.remoteExternalDisplay ? 'ark_native_viewport' : 'ark_overlay'}`);
  }

  noteProjectedPhysicalPointer(): void {
    this.directTapAnchor = undefined;
    if (this.remoteExternalDisplay) this.projectedPhysicalPointer = true;
  }

  shouldShowCursorOverlay(): boolean {
    // The phone's OS pointer is not part of an independently projected app.
    // Physical input needs our software cursor there even in direct-touch mode.
    // Respect embedded/KVM preferences and real feedback in relative mode.
    return (!this.remoteToolbarHoverCursorSuppressed || this.remoteExternalDisplay) &&
      !(this.showVirtualMouse && !this.relativeMouseEnabled && this.isHandheldDevice() &&
        !this.pipSurfaceOwned && !this.displaySwitchActive) &&
      !this.suppressCompatibilityCursor() && (!this.relativeMouseEnabled || this.hasAuthoritativeRemoteCursor) &&
      this.showCursor && (!this.remoteCursorEmbedded || this.embeddedCursorOverlayFallback || this.isPanMode) &&
      (this.inputMode === INPUT_MODE_MOUSE || (this.remoteExternalDisplay && this.projectedPhysicalPointer));
  }

  resetPointerDiagnostics(): void {
    this.wheelDiagnosticEvents = 0;
    this.wheelDiagnosticPads = 0;
    this.wheelDiagnosticContacts = 0;
    this.wheelDiagnosticZero = 0;
    this.wheelDiagnosticDuplicate = 0;
    this.wheelDiagnosticLimited = 0;
    this.wheelDiagnosticQueued = 0;
    this.wheelDiagnosticFailed = 0;
    this.pointerTraceAt = 0;
    this.pointerNativeMoves = 0;
    this.pointerArkMoves = 0;
    this.pointerViewportMoves = 0;
    this.pointerTargetDisplayId = -1;
    this.pointerTouchMoves = 0;
    this.pointerTouchThrottledMoves = 0;
    this.pointerTouchFinalMoveRequests = 0;
    this.pointerTouchShortFinalMoveRequests = 0;
    this.pointerOrdinaryButtonMoveRequests = 0;
    this.pointerViewportCursorReflows = 0;
    this.pointerShapeCursorReflows = 0;
    this.pointerCursorDeferred = 0;
    this.pointerCursorDeferredStale = 0;
    this.pointerVirtualMoves = 0;
    this.pointerVirtualButtonMoves = 0;
    this.pointerForwardedMoves = 0;
    this.pointerPassiveHoverQueued = 0;
    this.pointerFilteredEvents = 0;
    this.pointerDuplicateEvents = 0;
    this.pointerFallbackClicks = 0;
    this.pointerLastSource = -1;
    this.pointerLastTool = -1;
    this.pointerDelivery?.clearInterval();
  }

  flushPointerDiagnostics(): void {
    const now: number = Date.now();
    if (now - this.pointerTraceAt < 2000) return;
    // Counters are per interval, not per event logs. Also sample idle intervals
    // so a report can distinguish no movement delivery from invisible rendering.
    try {
      if (RustDeskNapi.diagnosticsActive()) {
        if (this.wheelDiagnosticEvents > 0) {
          // A zero BEGIN is common. Report the entire interval, not just its first sample.
          RustDeskNapi.appendDiagnosticLog('input',
            `wheel_axis events=${this.wheelDiagnosticEvents} pad=${this.wheelDiagnosticPads} ` +
            `contacts=${this.wheelDiagnosticContacts} zero=${this.wheelDiagnosticZero} ` +
            `duplicate=${this.wheelDiagnosticDuplicate} limited=${this.wheelDiagnosticLimited} ` +
            `queued=${this.wheelDiagnosticQueued} failed=${this.wheelDiagnosticFailed}`);
        }
        let virtualHotspotError: number = -1;
        if (this.showVirtualMouse && !this.relativeMouseEnabled && this.pointerInitialized &&
          this.componentWidth > 0 && this.componentHeight > 0 && this.remoteWidth > 0 && this.remoteHeight > 0) {
          const visual: RemotePoint = this.remotePointToVisual(this.lastAbsX, this.lastAbsY);
          virtualHotspotError = Math.sqrt(Math.pow(visual.x - (this.virtualMouseX + VIRTUAL_MOUSE_POINTER_HOT_X), 2) +
            Math.pow(visual.y - (this.virtualMouseY + VIRTUAL_MOUSE_POINTER_HOT_Y), 2));
        }
        const canCompare: boolean = !this.showVirtualMouse && !this.relativeMouseEnabled && this.pointerInitialized &&
          this.componentWidth > 0 && this.componentHeight > 0 && this.remoteWidth > 0 && this.remoteHeight > 0;
        const delivery: string = this.pointerDelivery?.summary(now, this.lastAbsX, this.lastAbsY,
          canCompare ? this.getDisplayWidth() * this.zoomScale / this.remoteWidth : 0,
          canCompare ? this.getDisplayHeight() * this.zoomScale / this.remoteHeight : 0) ?? '';
        RustDeskNapi.appendDiagnosticLog('projection-pointer',
          `display=${this.remoteProjectionDisplayId} external=${this.remoteExternalDisplay} mode=${this.inputMode} ` +
          `native_move=${this.pointerNativeMoves} ark_move=${this.pointerArkMoves} touch_move=${this.pointerTouchMoves} ` +
          `touch_move_throttled=${this.pointerTouchThrottledMoves} ` +
          `touch_final_move_requests=${this.pointerTouchFinalMoveRequests} ` +
          `touch_short_final_move_requests=${this.pointerTouchShortFinalMoveRequests} ` +
          `ordinary_button_move_requests=${this.pointerOrdinaryButtonMoveRequests} ` +
          `cursor_viewport_reflows=${this.pointerViewportCursorReflows} cursor_shape_reflows=${this.pointerShapeCursorReflows} ` +
          `cursor_deferred=${this.pointerCursorDeferred} cursor_deferred_stale=${this.pointerCursorDeferredStale} ` +
          `virtual_mouse=${this.showVirtualMouse} virtual_moves=${this.pointerVirtualMoves} ` +
          `virtual_button_moves=${this.pointerVirtualButtonMoves} virtual_prediction_error_vp=${virtualHotspotError.toFixed(1)} ` +
          `viewport_move=${this.pointerViewportMoves} target_display=${this.pointerTargetDisplayId} ` +
          `capture_focused=${this.pointerCaptureFocused} native_hit=${this.remoteExternalDisplay} ` +
          `physical_move_dispatch=${this.pointerForwardedMoves} inactive_hover_queued=${this.pointerPassiveHoverQueued} ` +
          `filtered=${this.pointerFilteredEvents} ` +
          `duplicate=${this.pointerDuplicateEvents} fallback_click=${this.pointerFallbackClicks} ` +
          `source=${this.pointerLastSource} tool=${this.pointerLastTool} overlay=${this.shouldShowCursorOverlay()} ` +
          `toolbar_cursor_suppressed=${this.remoteToolbarHoverCursorSuppressed && !this.remoteExternalDisplay} ` +
          `show=${this.showCursor} physical=${this.projectedPhysicalPointer} relative=${this.relativeMouseEnabled} ` +
          `authoritative=${this.hasAuthoritativeRemoteCursor} embedded=${this.remoteCursorEmbedded} ` +
          `embedded_fallback=${this.embeddedCursorOverlayFallback} suppressed=${this.suppressCompatibilityCursor()} ` +
          `viewport=${Math.round(this.componentWidth)}x${Math.round(this.componentHeight)} ` +
          `zoom=${this.zoomScale.toFixed(2)} ` +
          `keyboard_capture=${this.showKeyboardPanel} keyboard_visible=${this.remoteKeyboardVisible} ` +
          `keyboard_editing=${this.remoteKeyboardEditing} follow_reason=${this.touchMouseFollowBlockReason()} ${delivery}`);
      }
    } catch (_e) {
      // Diagnostics must never interrupt input or cursor polling.
    }
    this.resetPointerDiagnostics();
    this.pointerTraceAt = now;
  }

  startRemoteCursorPolling(): void {
    if (this.cursorTimer !== -1) {
      clearTimeout(this.cursorTimer);
    }
    let poll = () => {
      if (this.connectionStatus === ConnectionStatus.CONNECTED) {
        try {
          let cursor: RemoteCursorPosition = RustDeskNapi.getRemoteCursorPosition();
          if (this.cursorCompatibilityMode === 'separate') cursor.embedded = false;
          this.remoteCursorEmbedded = cursor.embedded;
          const now: number = Date.now();
          if (cursor.embedded && !this.embeddedCursorOverlayFallback && this.lastLocalPointerInputAt > 0 &&
            now - this.lastLocalPointerInputAt < 1000) {
            this.embeddedCursorOverlayFallback = true;
            RustDeskNapi.appendDiagnosticLog('input',
              `embedded_cursor_overlay_fallback display=${this.currentDisplay}`);
          }
          this.applyRemoteCursorPosition(cursor, now);
          if (cursor.embedded && !this.embeddedCursorOverlayFallback && !this.isPanMode) {
            this.showCursor = false;
          }
          this.pollRemoteCursorImage();
          this.flushPointerDiagnostics();
        } catch (_e) {
        }
      } else {
        this.remoteCursorEmbedded = false;
        this.embeddedCursorOverlayFallback = false;
        this.lastRemoteCursorSequence = -1;
        this.deferredRemoteCursorSequence = -1;
        this.lastRemoteCursorImageSequence = -1;
        this.hasAuthoritativeRemoteCursor = false;
      }
      this.cursorTimer = setTimeout(poll, 33);
    };
    this.cursorTimer = setTimeout(poll, 33);
  }

  applyRemoteCursorPosition(cursor: RemoteCursorPosition, now: number): void {
    if (!cursor.valid || cursor.sequence === this.lastRemoteCursorSequence) {
      return;
    }
    // Display geometry often arrives after the first cursor sample. Do not
    // classify that sample as off-screen or consume its sequence yet.
    if (this.remoteWidth <= 0 || this.remoteHeight <= 0) {
      if (this.deferredRemoteCursorSequence !== cursor.sequence) {
        this.deferredRemoteCursorSequence = cursor.sequence;
        this.deferredRemoteCursorInputRevision = this.localPointerInputRevision;
        this.pointerCursorDeferred++;
        this.pointerDelivery?.noteFeedback('deferred_geometry', now);
      }
      return;
    }
    if (this.deferredRemoteCursorSequence === cursor.sequence &&
      this.deferredRemoteCursorInputRevision !== this.localPointerInputRevision) {
      // A deferred sample cannot override input that happened in the meantime.
      this.lastRemoteCursorSequence = cursor.sequence;
      this.deferredRemoteCursorSequence = -1;
      this.pointerCursorDeferredStale++;
      this.pointerDelivery?.noteFeedback('superseded', now);
      return;
    }
    this.deferredRemoteCursorSequence = -1;
    // Consume every sample once, including rejected coordinates. Replaying an
    // old off-screen sample would hide each newly predicted physical move.
    this.lastRemoteCursorSequence = cursor.sequence;
    if (this.virtualMouseDragActive && !this.relativeMouseEnabled) {
      this.pointerDelivery?.noteFeedback('virtual_drag', now);
      return;
    }
    const recentLocalInput: boolean = !this.relativeMouseEnabled && (this.localPointerGestureActive ||
      (this.lastLocalPointerInputAt > 0 && now - this.lastLocalPointerInputAt < LOCAL_CURSOR_ECHO_GUARD_MS));
    const inside: boolean = cursor.x >= 0 && cursor.y >= 0 &&
      cursor.x < this.remoteWidth && cursor.y < this.remoteHeight;
    if (!inside) {
      this.hasAuthoritativeRemoteCursor = false;
      if (!recentLocalInput) {
        this.showCursor = false;
      }
      this.pointerDelivery?.noteFeedback('outside_display', now);
      return;
    }
    const dragReadyForRemoteSync: boolean = this.leftButtonHeld && this.leftButtonHeldAt > 0 &&
      now - this.leftButtonHeldAt >= LOCAL_CURSOR_ECHO_GUARD_MS;
    if (!this.preferAuthoritativeCursor && !dragReadyForRemoteSync && recentLocalInput) {
      this.pointerDelivery?.noteFeedback('local_guard', now);
      return;
    }
    if (dragReadyForRemoteSync && !this.preferAuthoritativeCursor) {
      this.preferAuthoritativeCursor = true;
      RustDeskNapi.appendDiagnosticLog('input', 'cursor_prediction switched_to_remote_during_drag');
    }
    this.remoteCursorAbsX = cursor.x;
    this.remoteCursorAbsY = cursor.y;
    this.hasAuthoritativeRemoteCursor = true;
    this.updateCursorOverlayFromPosition(cursor.x, cursor.y);
    this.lastAbsX = cursor.x;
    this.lastAbsY = cursor.y;
    this.pointerInitialized = true;
    this.pointerDelivery?.noteFeedback('applied', now);
    if (!this.virtualMouseDragActive) {
      this.alignVirtualMouseToRemotePosition(cursor.x, cursor.y);
    }
  }

  startNativeMousePolling(): void {
    this.stopNativeMousePolling();
    this.lastHardwareKeySyncAt = 0;
    const generation: number = ++this.nativeMousePollGeneration;
    let poll = () => {
      if (generation !== this.nativeMousePollGeneration) {
        return;
      }
      try {
        this.drainNativeInputEvents();
        const now: number = Date.now();
        if (now - this.lastHardwareKeySyncAt >= 500) {
          this.lastHardwareKeySyncAt = now;
          this.syncHardwareKeyState();
        }
      } catch (_e) {
      }
      this.nativeMouseTimer = setTimeout(poll, this.gameModeEnabled && this.connectionStatus === ConnectionStatus.CONNECTED &&
        this.desktopWindowActive && !RemoteSessionBackgroundTask.isAppBackground() && !this.controlMenu &&
        !this.showKeyboardPanel && !this.pipSurfaceOwned ? 8 : 16);
    };
    this.nativeMouseTimer = setTimeout(poll, 16);
  }

  drainNativeInputEvents(): void {
    const events: NativeInputEvent[] = RustDeskNapi.takeNativeInputEvents();
    for (const event of events) {
      if (event.reset) {
        if (this.clipboardShortcutActive) this.cancelClipboardShortcut();
        this.releaseHeldMouseButtons('input_queue_reset');
        this.releaseRemoteNavigationKeys('input_queue_reset');
        ConnectionService.releaseModifiers();
        this.secondaryHeldKeys = [];
      } else if (event.key !== undefined) {
        this.handleNativeKeyInput(event.key);
      } else if (event.mouse !== undefined) {
        this.handleNativeMouseInput(event.mouse);
      }
    }
  }

  syncHardwareKeyState(): void {
    if (this.showGamepadMappingDialog) return;
    if (this.pipSurfaceOwned) return;
    if (this.controlMenu) return;
    if (this.showCommunicationPanel) return;
    if (this.showKeyboardMappingDialog || this.showKeyboardCalibration || this.showKeyboardSettings || this.showMouseSettings || this.showOrientationDialog) return;
    if (this.desktopWindowActive === false) return;
    if (this.connectionStatus !== ConnectionStatus.CONNECTED || this.showKeyboardPanel) {
      this.hardwareModifierTrackingActive = false;
      this.hardwareCapsLockInitialized = false;
      return;
    }
    const state: HardwareKeyState = RustDeskNapi.getHardwareKeyState();
    // Some HarmonyOS PC builds return a successful but permanently empty
    // global-key snapshot. Do not let that overwrite a real modifier captured
    // from the pointer/key event. Once polling observes a pressed modifier it
    // becomes authoritative until it observes the corresponding release.
    if (state.valid && (state.modifierMask !== 0 || this.hardwareModifierTrackingActive)) {
      ConnectionService.syncHardwareModifierState(
        (state.modifierMask & 1) !== 0,
        (state.modifierMask & 2) !== 0,
        (state.modifierMask & 4) !== 0,
        (state.modifierMask & 8) !== 0
      );
      this.hardwareModifierTrackingActive = state.modifierMask !== 0;
    }
    if (!state.capsLockValid) {
      return;
    }
    if (!this.hardwareCapsLockInitialized) {
      this.hardwareCapsLockInitialized = true;
      this.hardwareCapsLockOn = state.capsLockOn;
      ConnectionService.syncCapsLockState(state.capsLockOn);
      return;
    }
    if (state.capsLockOn === this.hardwareCapsLockOn) {
      return;
    }
    this.hardwareCapsLockOn = state.capsLockOn;
    ConnectionService.sendCapsLockEvent(0, state.capsLockOn);
    ConnectionService.sendCapsLockEvent(1, state.capsLockOn);
    hilog.info(LOG_DOMAIN, 'StarRustDesk', `hardware CapsLock changed state=${state.capsLockOn}`);
  }

  stopNativeMousePolling(): void {
    this.nativeMousePollGeneration += 1;
    if (this.nativeMouseTimer !== -1) {
      clearTimeout(this.nativeMouseTimer);
      this.nativeMouseTimer = -1;
    }
  }

  handleNativeMouseInput(event: NativeMouseInputEvent): void {
    if (this.showGamepadMappingDialog) return;
    if (this.displaySwitchActive) return;
    if (this.pipSurfaceOwned) return;
    if (this.controlMenu) return;
    if (this.showCommunicationPanel) return;
    if (this.showKeyboardMappingDialog || this.showKeyboardCalibration || this.showKeyboardSettings || this.showMouseSettings || this.showOrientationDialog) return;
    if (this.desktopWindowActive === false) return;
    if (event.hover >= 0) {
      this.handleRemoteHover(event.hover === 1);
      return;
    }
    if (event.action === NATIVE_MOUSE_ACTION_MOVE) this.pointerNativeMoves++;
    if (event.modifierValid) {
      ConnectionService.syncNativeModifierState(event.modifierMask);
    }
    if (this.connectionStatus !== ConnectionStatus.CONNECTED ||
      this.remoteWidth <= 0 || this.remoteHeight <= 0) {
      return;
    }
    if (!Number.isFinite(event.x) || !Number.isFinite(event.y)) return;
    // Native component pixels must be normalized against the projected
    // surface's own size; the TV can have a different density from the phone.
    const localX: number = this.remoteExternalDisplay && (event.surfaceWidth ?? 0) > 0 ?
      event.x * this.getDisplayWidth() / event.surfaceWidth! : event.x;
    const localY: number = this.remoteExternalDisplay && (event.surfaceHeight ?? 0) > 0 ?
      event.y * this.getDisplayHeight() / event.surfaceHeight! : event.y;
    this.lastNativeMouseEventAt = Date.now();
    let pairedAction: number = -1;
    if (event.action === NATIVE_MOUSE_ACTION_MOVE) pairedAction = 0;
    else if (event.button === NATIVE_MOUSE_BUTTON_LEFT) {
      if (event.action === NATIVE_MOUSE_ACTION_PRESS) pairedAction = 1;
      else if (event.action === NATIVE_MOUSE_ACTION_RELEASE) pairedAction = 2;
    } else if (event.button === NATIVE_MOUSE_BUTTON_RIGHT) {
      if (event.action === NATIVE_MOUSE_ACTION_PRESS) pairedAction = 3;
      else if (event.action === NATIVE_MOUSE_ACTION_RELEASE) pairedAction = 4;
    }
    if (this.remoteExternalDisplay || pairedAction > 0) {
      if (this.physicalMouseDeduplicator.consumePointerDuplicate(
        pairedAction, localX, localY, this.lastNativeMouseEventAt, 1, true, event.timestamp)) {
        this.pointerDuplicateEvents++;
        if (pairedAction > 0) RustDeskNapi.appendDiagnosticLog('input',
          `physical_mouse_duplicate action=${pairedAction} origin=native`);
        return;
      }
    } else {
      this.physicalMouseDeduplicator.rememberNative(pairedAction, localX, localY, this.lastNativeMouseEventAt);
    }
    this.noteProjectedPhysicalPointer();
    this.handleRemoteHover(true);
    this.lastMouseEventAt = this.lastNativeMouseEventAt;
    this.clearLongPressTimer();
    this.clearTapTimer();
    this.requestRemoteInputFocus();

    let remotePoint: RemotePoint = this.updatePointerFromLocal(localX, localY);
    this.edgePanTouchActive = false;
    if (event.action === NATIVE_MOUSE_ACTION_MOVE) {
      this.updateEdgeAutoPan(remotePoint.x, remotePoint.y, false);
      if (this.lastNativeMouseEventAt - this.lastMoveSentAt > 8) {
        this.lastMoveSentAt = this.lastNativeMouseEventAt;
        const result: number | undefined = ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, 0);
        if (!this.showVirtualMouse && !this.relativeMouseEnabled) {
          this.pointerDelivery?.noteMove(remotePoint.x, remotePoint.y, result);
        }
        this.pointerForwardedMoves++;
      }
      return;
    }
    this.stopEdgeAutoPan();
    if (event.action === NATIVE_MOUSE_ACTION_CANCEL) {
      this.releaseHeldMouseButtons('native_cancel');
      return;
    }
    if (this.showVirtualMouse && !this.relativeMouseEnabled && pairedAction > 0) {
      ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, 0);
      this.pointerVirtualButtonMoves++;
    }

    let forwardedAction: number = -1;
    if (event.button === NATIVE_MOUSE_BUTTON_LEFT) {
      if (event.action === NATIVE_MOUSE_ACTION_PRESS) {
        this.lastMappedPhysicalLeftDownTimestamp = event.timestamp ?? 0;
        this.sendLeftDown(remotePoint.x, remotePoint.y, false);
        forwardedAction = 1;
      } else if (event.action === NATIVE_MOUSE_ACTION_RELEASE) {
        const hadLeftDown: boolean = this.leftButtonHeld;
        this.sendLeftUp(remotePoint.x, remotePoint.y, true);
        if (hadLeftDown) {
          this.lastMappedPhysicalLeftUpAt = this.lastNativeMouseEventAt;
          this.lastMappedPhysicalLeftUpTimestamp = event.timestamp ?? 0;
        }
        forwardedAction = 2;
      }
    } else if (event.button === NATIVE_MOUSE_BUTTON_RIGHT) {
      if (event.action === NATIVE_MOUSE_ACTION_PRESS) {
        this.sendRightDown(remotePoint.x, remotePoint.y);
        forwardedAction = 3;
      } else if (event.action === NATIVE_MOUSE_ACTION_RELEASE) {
        this.sendRightUp(remotePoint.x, remotePoint.y, true);
        forwardedAction = 4;
      }
    }
    if (forwardedAction > 0) {
      RustDeskNapi.appendDiagnosticLog('input',
        `native_mouse_forwarded action=${forwardedAction} x=${Math.round(remotePoint.x)} y=${Math.round(remotePoint.y)}`);
    }
  }

  handleNativeKeyInput(event: NativeKeyInputEvent): void {
    const secondaryKeyboard: boolean = event.source === 1001;
    if (secondaryKeyboard && event.action === -1) {
      this.releaseSecondaryKeyboardKeys();
      return;
    }
    if (this.showGamepadMappingDialog || (this.physicalGamepadEnabled && event.source === 4)) return;
    if (this.pipSurfaceOwned) return;
    if (this.controlMenu && !secondaryKeyboard) return;
    if (this.showCommunicationPanel) return;
    if (this.showKeyboardMappingDialog || this.showKeyboardCalibration || this.showKeyboardSettings || this.showMouseSettings || this.showOrientationDialog) return;
    if (this.desktopWindowActive === false && !secondaryKeyboard) return;
    if (this.connectionStatus !== ConnectionStatus.CONNECTED) {
      return;
    }
    if (event.action !== 0 && event.action !== 1) {
      return;
    }
    if (this.multilinePasteActive && event.action === 0) this.cancelClipboardShortcut();
    const deviceId: number = event.deviceId !== undefined && Number.isSafeInteger(event.deviceId) && event.deviceId >= 0 ?
      event.deviceId : -1;
    if (secondaryKeyboard) {
      const index = this.secondaryHeldKeys.findIndex((item: SecondaryHeldKey) =>
        item.keyCode === event.keyCode && item.deviceId === deviceId);
      if (event.action === 0 && index < 0) this.secondaryHeldKeys.push({ keyCode: event.keyCode, deviceId });
      if (event.action === 1 && index >= 0) this.secondaryHeldKeys.splice(index, 1);
    }
    if (event.capsLockValid) {
      ConnectionService.syncCapsLockState(event.capsLockOn);
    }
    const action: number = event.action === 0 ? 0 : 1;
    const controlCode: number = this.mapControlKeyCode(event.keyCode);
    if (this.desktopPaste && !secondaryKeyboard && controlCode > 0 &&
      this.deferDesktopKey(event.keyCode, controlCode, 0, action, 'native', deviceId,
        event.modifierValid ? event.modifierMask : undefined)) return;
    if (isNavigationControlKey(controlCode)) {
      if (event.modifierValid) ConnectionService.syncNativeModifierState(event.modifierMask);
      this.forwardRemoteNavigationKey(controlCode, action === 0, 'native', deviceId);
      return;
    }
    if (this.showKeyboardPanel && !secondaryKeyboard) return;
    if (controlCode === 20) {
      ConnectionService.sendCapsLockEvent(action, event.capsLockValid ? event.capsLockOn : undefined);
      return;
    }
    if (controlCode > 0) {
      ConnectionService.sendHardwareControlKey(controlCode, action, event.keyCode, 'native', deviceId);
      return;
    }
    if (event.modifierValid) {
      ConnectionService.syncNativeModifierState(event.modifierMask);
    }
    const hidCode: number = this.mapHarmonyKeyCodeToUsbHidCode(event.keyCode);
    if (hidCode > 0) {
      const eventModifierMask: number | undefined = event.modifierValid ? event.modifierMask : undefined;
      if (!secondaryKeyboard && this.handlePcClipboardPasteKey(hidCode, action, 'native', eventModifierMask)) return;
      if (this.desktopPaste && !secondaryKeyboard &&
        this.deferDesktopKey(event.keyCode, 0, hidCode, action, 'native', deviceId, eventModifierMask)) return;
      const letter: string = this.mapHarmonyKeyCodeToLetter(event.keyCode);
      if (letter.length > 0) {
        ConnectionService.sendLetterKeyEvent(letter, hidCode, action, eventModifierMask);
      } else {
        ConnectionService.sendPhysicalKeyEvent(hidCode, action, eventModifierMask);
      }
      if (action === 0 && !secondaryKeyboard) {
        RustDeskNapi.appendDiagnosticLog('input',
          `native_key_forwarded key=redacted modifiers=${event.modifierMask} ` +
          `modifier_valid=${event.modifierValid ? 1 : 0}`);
      }
    }
  }

  releaseSecondaryKeyboardKeys(): void {
    const held: SecondaryHeldKey[] = this.secondaryHeldKeys.slice();
    this.secondaryHeldKeys = [];
    for (const item of held) {
      const keyCode: number = item.keyCode;
      const control: number = this.mapControlKeyCode(keyCode);
      if (isNavigationControlKey(control)) {
        this.forwardRemoteNavigationKey(control, false, 'native', item.deviceId);
      } else if (control === 20) {
        ConnectionService.sendCapsLockEvent(1);
      } else if (control > 0) {
        ConnectionService.sendHardwareControlKey(control, 1, keyCode, 'native', item.deviceId);
      } else {
        const hid = this.mapHarmonyKeyCodeToUsbHidCode(keyCode);
        const letter = this.mapHarmonyKeyCodeToLetter(keyCode);
        if (hid > 0 && letter.length > 0) ConnectionService.sendLetterKeyEvent(letter, hid, 1);
        else if (hid > 0) ConnectionService.sendPhysicalKeyEvent(hid, 1);
      }
    }
    // Remove the secondary window's last modifier snapshot after balancing its
    // own presses; do not release keys owned by a gamepad or another source.
    ConnectionService.syncNativeModifierState(0);
    RustDeskNapi.appendDiagnosticLog('multi-display-input', `keyboard_focus_lost released=${held.length}`);
  }

  pollRemoteCursorImage(): void {
    let cursorData = RustDeskNapi.getRemoteCursorData(this.lastRemoteCursorImageSequence);
    if (!cursorData.valid || cursorData.sequence === undefined ||
      cursorData.sequence === this.lastRemoteCursorImageSequence) {
      return;
    }
    this.lastRemoteCursorImageSequence = cursorData.sequence;
    let id: number = cursorData.id ?? 0;
    let width: number = cursorData.width ?? 0;
    let height: number = cursorData.height ?? 0;
    let hotx: number = cursorData.hotx ?? 0;
    let hoty: number = cursorData.hoty ?? 0;
    if (width <= 0 || height <= 0 || cursorData.colors === undefined) {
      return;
    }
    let pixelMap: image.PixelMap | undefined = this.cursorPixelMapCache.get(id);
    if (pixelMap === undefined) {
      pixelMap = image.createPixelMapSync(cursorData.colors, {
        size: { width: width, height: height },
        srcPixelFormat: image.PixelMapFormat.RGBA_8888,
        pixelFormat: image.PixelMapFormat.RGBA_8888
      });
      this.cursorPixelMapCache.set(id, pixelMap);
    }
    this.cursorPixelMap = pixelMap;
    this.remoteCursorHotX = Math.max(0, Math.min(width - 1, hotx));
    this.remoteCursorHotY = Math.max(0, Math.min(height - 1, hoty));
    this.remoteCursorImageWidth = width;
    this.remoteCursorImageHeight = height;
    this.refreshCursorOverlayGeometry('shape');
  }

  releaseRemoteCursorImages(): void {
    this.cursorPixelMapCache.forEach((pixelMap: image.PixelMap) => {
      pixelMap.release().catch(() => {
      });
    });
    this.cursorPixelMapCache.clear();
    this.cursorPixelMap = undefined;
  }

  primaryTextColor(): ResourceColor {
    return this.isDarkMode ? RustDeskTheme.TEXT_PRIMARY_DARK : RustDeskTheme.TEXT_PRIMARY;
  }

  secondaryTextColor(): ResourceColor {
    return this.isDarkMode ? RustDeskTheme.TEXT_SECONDARY_DARK : RustDeskTheme.TEXT_SECONDARY;
  }

  panelColor(): ResourceColor {
    return this.isDarkMode ? RustDeskTheme.CARD_DARK : RustDeskTheme.CARD_LIGHT;
  }

  mutedSurfaceColor(): ResourceColor {
    return this.isDarkMode ? RustDeskTheme.SURFACE_MUTED_DARK : RustDeskTheme.SURFACE_MUTED;
  }

  themeBorderColor(): ResourceColor {
    return this.isDarkMode ? RustDeskTheme.BORDER_DARK : '#DEE6F1';
  }

  controlSelectedBackgroundColor(): ResourceColor {
    return this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BG_DARK : RustDeskTheme.CONTROL_SELECTED_BG;
  }

  controlSelectedTextColor(): ResourceColor {
    return this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_TEXT_DARK : RustDeskTheme.CONTROL_SELECTED_TEXT;
  }

  controlSelectedBorderColor(): ResourceColor {
    return this.isDarkMode ? RustDeskTheme.CONTROL_SELECTED_BORDER_DARK : RustDeskTheme.CONTROL_SELECTED_BORDER;
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (!this.fileOnly && this.isHandheldDevice() && !this.remoteExternalDisplay) {
        // Extend the backdrop to both system bars on handheld screens.
        // Video, controls and their hit areas keep their original bounds.
        Column() {}
          .width('100%').height('100%')
          .backgroundColor('#090D14')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .hitTestBehavior(HitTestMode.None);
      }
      Column() {
        if (this.connectionStatus === ConnectionStatus.DISCONNECTED) {
          this.buildDisconnectedView();
        } else if (this.connectionStatus === ConnectionStatus.CONNECTING ||
          this.connectionStatus === ConnectionStatus.WAITING_PEER_APPROVAL) {
          this.buildConnectingView();
        } else if (this.connectionStatus === ConnectionStatus.WAITING_PASSWORD) {
          this.buildPeerPasswordView();
        } else if (this.connectionStatus === ConnectionStatus.WAITING_2FA) {
          this.buildTwoFactorView();
        } else if (this.connectionStatus === ConnectionStatus.CONNECTED) {
          if (this.fileOnly) { this.buildFileOnlySession(); }
          else { this.buildRemoteScreen(); }
        } else {
          this.buildErrorView();
        }
      }
      .width('100%')
      .height('100%');

      if (this.showRemoteFileBrowser) {
        this.buildRemoteFileBrowser();
      }
      if (this.transferActive && !this.showRemoteFileBrowser) {
        this.buildTransferProgress();
      }
      if (this.uploadStaging) {
        Column({ space: 12 }) {
          LoadingProgress().width(28).height(28)
          Text(translate(this.uploadPreparationCancelled ? '正在取消准备…' : '正在准备发送文件…', this.uiLanguage))
            .fontSize(14).fontColor(this.primaryTextColor())
          Button(translate('取消', this.uiLanguage)).enabled(!this.uploadPreparationCancelled).onClick(() => {
            this.uploadPreparationCancelled = true;
            this.uploadGeneration++;
            this.clearUploadQueue();
          })
      .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
        }.padding(20).borderRadius(16).backgroundColor(this.isDarkMode ? '#202B3A' : '#FFFFFF')
      }
      if (this.connectionStatus === ConnectionStatus.CONNECTED && !this.fileOnly &&
        this.foldHoverTop === 0 && !this.tabletWorkspace && !this.keyboardToolsCollapsed) {
        this.buildKeyboardShortcutOverlay();
      }
      if (this.showKeyboardPanel && this.connectionStatus === ConnectionStatus.CONNECTED) {
        this.buildKeyboardCapture(this.remoteKeyboardFocusGeneration);
      }
      if (this.showGestureHelp && this.connectionStatus === ConnectionStatus.CONNECTED) {
        this.buildGestureHelpOverlay();
      }
      if (this.showMouseSettings && this.connectionStatus === ConnectionStatus.CONNECTED) {
        this.buildGestureHelpOverlay(true);
      }
      if (this.showKeyboardSettings && this.connectionStatus === ConnectionStatus.CONNECTED) {
        this.buildKeyboardSettingsOverlay();
      }
      if (this.showMobileActions && this.connectionStatus === ConnectionStatus.CONNECTED && this.isPeerAndroid) {
        this.buildMobileActionsOverlay();
      }
      if (this.showToolbarOrderEditor && this.connectionStatus === ConnectionStatus.CONNECTED) {
        this.buildToolbarOrderEditorOverlay();
      }
      if (this.connectionStatus === ConnectionStatus.CONNECTED && !this.fileOnly && this.tabletWorkspace &&
        !this.tabletMore && !this.showKeyboardPanel && !this.pipSurfaceOwned &&
        !this.showGestureHelp && !this.showKeyboardSettings && !this.showMouseSettings && !this.showKeyboardCalibration &&
        !this.showRemoteFileBrowser && !this.showMobileActions && !this.showToolbarOrderEditor && !this.showCommunicationPanel) {
        this.buildTabletLaunchers();
      } else if (this.connectionStatus === ConnectionStatus.CONNECTED && !this.fileOnly) {
        this.buildFloatingToolbar();
      }
      if (this.connectionStatus === ConnectionStatus.CONNECTED && !this.fileOnly && this.isHandheldDevice() &&
        this.foldHoverTop === 0 && !this.tabletWorkspace &&
        !this.showGestureHelp && !this.showKeyboardSettings && !this.showMouseSettings && !this.showKeyboardCalibration &&
        !this.showRemoteFileBrowser && !this.showMobileActions &&
        !this.showToolbarOrderEditor && !this.showCommunicationPanel) {
        this.buildKeyboardLauncher();
      }
      if (this.connectionStatus === ConnectionStatus.CONNECTED && !this.fileOnly &&
        this.isFullScreen && !this.isHandheldDevice()) {
        this.buildPcFullscreenExitButton();
      }
      if (this.connectionStatus === ConnectionStatus.CONNECTED && !this.fileOnly && this.immersiveWindow && !this.isFullScreen) {
        this.buildImmersiveWindowControls();
      }
      if (this.connectionStatus === ConnectionStatus.CONNECTED && !this.fileOnly && this.controlMenu.length > 0) {
        this.buildControlMenuOverlay();
      }
      if (this.showCommunicationPanel) {
        CommunicationPanel({ onClose: () => { this.closeCommunication(); } });
      }
      if (this.connectionStatus === ConnectionStatus.CONNECTED && this.displaySwitchHint.length > 0 && !this.pipSurfaceOwned) {
        Text(translate(this.displaySwitchHint, this.uiLanguage))
          .fontSize(14).fontColor('#FFFFFF').textAlign(TextAlign.Center)
          .padding({ left: 18, right: 18, top: 10, bottom: 10 })
          .constraintSize({ maxWidth: Math.max(1, this.pageWidth - 32) })
          .backgroundColor('#B31B2638').borderRadius(20)
          .hitTestBehavior(HitTestMode.None).zIndex(110)
          .transition(TransitionEffect.OPACITY.animation({ duration: 160, curve: Curve.EaseOut }))
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.fileOnly ? (this.isDarkMode ? RustDeskTheme.BG_DARK : '#E7EEF8') : '#090D14')
    .focusable(true)
    .onKeyEventDispatch((event: KeyEvent) => {
      return this.fileOnly ? false : this.handleRemoteKey(event);
    })
    .onAreaChange((oldValue: Area, newValue: Area) => {
      this.relativePointerSampleValid = false;
      this.pageWidth = newValue.width as number;
      this.pageHeight = newValue.height as number;
      if (this.showOrientationDialog) this.syncOrientationMenuViewport();
      this.controlMenuPageOriginX = Number(newValue.globalPosition.x) || 0;
      this.controlMenuPageOriginY = Number(newValue.globalPosition.y) || 0;
      if (this.foldHoverListening || this.manualSplitKeyboardEnabled) this.refreshFoldHoverLayout();
      // IME resizing is not folding/rotation. Also detect height-only changes
      // against the owning window, rather than its keyboard-resized content.
      if (this.hasKeyboardViewportSizeChanged()) {
        this.traceRemoteKeyboardState('window_size_changed');
        this.closeRemoteKeyboard();
      }
      this.handleHandheldLayoutChange();
      this.mobileActionsOffsetX = this.clampMobileActionsOffsetX(this.mobileActionsOffsetX);
      this.mobileActionsOffsetY = this.clampMobileActionsOffsetY(this.mobileActionsOffsetY);
      this.keyboardToolsOffsetX = this.clampKeyboardToolsOffsetX(this.keyboardToolsOffsetX);
      this.keyboardToolsOffsetY = this.clampKeyboardToolsOffsetY(this.keyboardToolsOffsetY);
      this.remoteToolbarOffsetX = this.clampRemoteToolbarOffsetX(this.remoteToolbarOffsetX);
      this.remoteToolbarOffsetY = this.clampRemoteToolbarOffsetY(this.remoteToolbarOffsetY);
      this.keyboardLauncherOffsetX = this.clampKeyboardLauncherOffset(this.keyboardLauncherOffsetX, true);
      this.keyboardLauncherOffsetY = this.clampKeyboardLauncherOffset(this.keyboardLauncherOffsetY, false);
      this.scheduleSurfaceRebindIfSizeChanged();
    });
  }

  @Builder
  buildFileOnlySession() {
    Column({ space: 20 }) {
      Text(translate('文件传输', this.uiLanguage)).fontSize(24).fontWeight(FontWeight.Bold).fontColor(this.primaryTextColor())
      Text(translate('独立文件会话 · 不采集远端画面，不发送键鼠输入', this.uiLanguage))
        .fontSize(13).fontColor(this.secondaryTextColor())
      Button(translate('浏览 / 取回远端文件', this.uiLanguage)).enabled(!this.transferActive).onClick(() => { this.openRemoteDownloadBrowser(); })
      .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
      Button(translate('发送本地文件（可多选）', this.uiLanguage)).enabled(!this.transferActive).onClick(() => { this.pickFileForUpload(); })
      .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
      Button(translate(this.uploadStaging ? '正在准备文件…' : '发送整个文件夹', this.uiLanguage)).enabled(!this.transferActive && !this.uploadStaging)
        .onClick(() => { this.pickFolderForUpload(); })
      .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
      Button(translate('断开', this.uiLanguage)).onClick(() => { this.requestDisconnect(); })
      .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
    }.width('100%').height('100%').justifyContent(FlexAlign.Center).padding(24)
  }

  @Builder
  buildDisconnectedView() {
    Column({ space: 12 }) {
      Text(translate('App Name', this.uiLanguage))
        .fontSize(28)
        .fontWeight(RustDeskTheme.FONT_WEIGHT_BOLD)
        .fontColor(this.primaryTextColor());
      Text(translate('No active connection', this.uiLanguage))
        .fontSize(RustDeskTheme.FONT_SIZE_TITLE).fontColor(this.primaryTextColor());
      Text(translate('Enter a Remote ID to connect', this.uiLanguage))
        .fontSize(RustDeskTheme.FONT_SIZE_SMALL).fontColor(this.secondaryTextColor());
      Button(translate('Back', this.uiLanguage)).fontColor(Color.White).backgroundColor(RustDeskTheme.ACCENT).borderRadius(6)
        .onClick(() => { this.disconnectSession(); })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 6, ButtonType.Capsule));
    }
    .width('100%').height('100%').justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center);
  }

  @Builder
  buildConnectingView() {
    Column({ space: 14 }) {
      LoadingProgress().width(42).height(42).color(RustDeskTheme.ACCENT);
      Text(translate(this.connectionStatus === ConnectionStatus.WAITING_PEER_APPROVAL ? '等待被控端确认连接' :
        (this.reconnecting ? '正在重新连接远端设备' : '正在连接远端设备'), this.uiLanguage))
        .fontSize(20)
        .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
        .fontColor(this.primaryTextColor());
      Text(this.connectedPeerId.length > 0 ? this.connectedPeerId : translate('Connecting', this.uiLanguage))
        .fontSize(13)
        .fontColor(this.secondaryTextColor());
      if (this.connectionStatus === ConnectionStatus.WAITING_PEER_APPROVAL) {
        Button(translate('取消连接', this.uiLanguage))
          .constraintSize({ minHeight: 44 }).fontSize(14)
          .fontColor(this.primaryTextColor()).backgroundColor(this.mutedSurfaceColor())
          .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
          .onClick(() => { this.disconnectSession(); });
      } else if (this.reconnecting) {
        if (this.reconnectAttempt > 0) {
          Text(translate(`正在重新连接（第 ${this.reconnectAttempt} 次）`, this.uiLanguage))
            .fontSize(13).fontColor(this.secondaryTextColor());
        }
        Button(translate('取消重连', this.uiLanguage))
          .constraintSize({ minHeight: 44 }).fontSize(14)
          .fontColor(this.primaryTextColor()).backgroundColor(this.mutedSurfaceColor())
          .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
          .onClick(() => {
            RustDeskNapi.appendDiagnosticLog('connection-recovery', 'user_cancelled_reconnect');
            this.disconnectSession();
          });
      }
    }
    .width('100%').height('100%').justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center);
  }

  private syncPeerPasswordInput(status: number): void {
    // A foreground notification may update connectionStatus before the next
    // poll. Track the actual draft, not just a status edge; never reset on a
    // duplicate challenge while the user is typing.
    if (status === ConnectionStatus.WAITING_PASSWORD) {
      if (this.peerPasswordAttemptId !== ConnectionService.peerPasswordAttempt() || this.peerPasswordAttemptId < 0) {
        this.preparePeerPasswordInput();
      }
    } else if (this.peerPasswordAttemptId >= 0 || this.peerPasswordPreviousAvoidMode !== undefined) {
      this.clearPeerPasswordInput();
    }
  }

  private preparePeerPasswordInput(): void {
    this.peerPasswordAttemptId = ConnectionService.peerPasswordAttempt();
    this.peerPasswordDraft = '';
    this.rememberPeerPassword = ConnectionService.shouldRememberPeerPassword();
    this.peerPasswordError = ConnectionService.getLastConnectionError() === '远端密码错误' ? '远端密码错误' : '';
    if (this.peerPasswordPreviousAvoidMode === undefined) {
      try {
        const ui = this.getUIContext();
        const mode = ui.getKeyboardAvoidMode();
        ui.setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
        this.peerPasswordPreviousAvoidMode = mode;
      } catch (_error) {}
    }
  }

  private clearPeerPasswordInput(): void {
    this.peerPasswordAttemptId = -1;
    this.peerPasswordDraft = '';
    this.peerPasswordError = '';
    this.rememberPeerPassword = false;
    if (this.peerPasswordPreviousAvoidMode !== undefined) {
      try { this.getUIContext().setKeyboardAvoidMode(this.peerPasswordPreviousAvoidMode); } catch (_error) {}
      this.peerPasswordPreviousAvoidMode = undefined;
    }
  }

  private submitPeerPassword(): void {
    if (this.connectionStatus !== ConnectionStatus.WAITING_PASSWORD) return;
    const password: string = this.peerPasswordDraft.trim();
    if (password.length === 0) {
      this.peerPasswordError = '请输入连接密码';
      return;
    }
    const result = ConnectionService.submitPeerPassword(password, this.rememberPeerPassword,
      this.peerPasswordAttemptId);
    if (result === 0) {
      this.clearPeerPasswordInput();
      this.connectionStatus = ConnectionStatus.CONNECTING;
    } else {
      this.peerPasswordError = '未能提交连接密码，请重试';
    }
  }

  private peerPasswordPanelHeight(): number {
    const scale: number = Number.isFinite(this.uiFontScale) ? Math.max(1, this.uiFontScale) : 1;
    const desiredHeight: number = 252 + 58 * scale;
    return this.pageHeight > 0 ? Math.min(desiredHeight, Math.max(1, this.pageHeight - 16)) : desiredHeight;
  }

  @Builder
  buildPeerPasswordView() {
    Column({ space: 12 }) {
      Scroll() {
        Column({ space: 12 }) {
          Text(translate('输入连接密码', this.uiLanguage))
            .fontSize(19).fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
            .fontColor(this.primaryTextColor()).width('100%');
          TextInput({ placeholder: translate('连接密码', this.uiLanguage), text: this.peerPasswordDraft })
            .id('remotePeerPasswordInput')
            .defaultFocus(true)
            .type(InputType.Password)
            .showPasswordIcon(true)
            .enterKeyType(EnterKeyType.Done)
            .maxLength(256)
            .width('100%').height(readableInputHeight(48, this.uiFontScale, 18))
            .fontSize(15).fontColor(this.primaryTextColor())
            .placeholderColor(this.secondaryTextColor())
            .backgroundColor(this.mutedSurfaceColor())
            .border({ width: 1, color: this.peerPasswordError.length > 0 ? RustDeskTheme.ERROR : this.themeBorderColor() })
            .borderRadius(12)
            .onAppear(() => {
              if (!this.remotePageVisible || this.connectionStatus !== ConnectionStatus.WAITING_PASSWORD) return;
              try { this.getUIContext().getFocusController().requestFocus('remotePeerPasswordInput'); } catch (_error) {}
            })
            .onChange((value: string) => { this.peerPasswordDraft = value; this.peerPasswordError = ''; })
            .onSubmit(() => { this.submitPeerPassword(); });
          if (ConnectionService.canRememberPeerPassword()) {
            Row({ space: 10 }) {
              Toggle({ type: ToggleType.Checkbox, isOn: this.rememberPeerPassword })
                .selectedColor(RustDeskTheme.ACCENT)
                .onChange((isOn: boolean) => { this.rememberPeerPassword = isOn; });
              Column({ space: 2 }) {
                Text(translate('保存密码到此连接', this.uiLanguage))
                  .fontSize(14).fontColor(this.primaryTextColor()).width('100%');
                Text(translate('密码将写入系统安全凭据库', this.uiLanguage))
                  .fontSize(11).fontColor(this.secondaryTextColor()).width('100%');
              }
              .layoutWeight(1);
            }
            .width('100%');
          }
          if (this.peerPasswordError.length > 0) {
            Text(translate(this.peerPasswordError, this.uiLanguage))
              .fontSize(13).fontColor(RustDeskTheme.ERROR).width('100%');
          }
        }
        .width('100%').alignItems(HorizontalAlign.Start);
      }
      .width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto);
      Row({ space: 12 }) {
        Button(translate('取消', this.uiLanguage))
          .layoutWeight(1).constraintSize({ minHeight: 44 })
          .fontColor(this.primaryTextColor()).backgroundColor(this.mutedSurfaceColor())
          .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
          .onClick(() => { this.disconnectSession(); });
        Button(translate('连接', this.uiLanguage))
          .layoutWeight(1).constraintSize({ minHeight: 44 })
          .fontColor(Color.White).backgroundColor(RustDeskTheme.ACCENT)
          .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
          .onClick(() => { this.submitPeerPassword(); });
      }
      .width('100%');
    }
    .width(this.pageWidth > 600 ? 440 : '88%')
    .height(this.peerPasswordPanelHeight())
    .padding(this.pageHeight > 0 && this.pageHeight < 260 ? 10 : 18)
    .backgroundColor(this.panelColor())
    .border({ width: 1, color: this.themeBorderColor() })
    .borderRadius(14);
  }

  @Builder
  buildTwoFactorView() {
    Column({ space: 18 }) {
      Text(translate('二次验证', this.uiLanguage))
        .fontSize(26)
        .fontWeight(RustDeskTheme.FONT_WEIGHT_BOLD)
        .fontColor(this.primaryTextColor());
      Text(translate('被控端已开启二次验证，请输入身份验证器中的 6 位验证码', this.uiLanguage))
        .fontSize(14)
        .fontColor(this.secondaryTextColor())
        .textAlign(TextAlign.Center)
        .width('100%');
      TextInput({ placeholder: translate('6 位验证码', this.uiLanguage), text: this.twoFaCode })
        .id('remoteTwoFactorInput')
        .defaultFocus(true)
        .type(InputType.Number)
        .enterKeyType(EnterKeyType.Done)
        .maxLength(6)
        .fontSize(22)
        .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
        .fontColor(this.primaryTextColor())
        .placeholderColor(this.secondaryTextColor())
        .textAlign(TextAlign.Center)
        .height(readableInputHeight(52, this.uiFontScale, 18))
        .width('100%')
        .backgroundColor(this.mutedSurfaceColor())
        .border({ width: 1, color: this.twoFaError.length > 0 ? RustDeskTheme.ERROR : this.themeBorderColor() })
        .borderRadius(8)
        .onChange((value: string) => {
          this.twoFaCode = value.replace(/[^0-9]/g, '').slice(0, 6);
          this.twoFaError = '';
        })
        .onFocus(() => { RustDeskNapi.appendDiagnosticLog('input-2fa', 'local_input_focus'); })
        .onBlur(() => { RustDeskNapi.appendDiagnosticLog('input-2fa', 'local_input_blur'); })
        .onSubmit(() => { if (this.isTwoFactorCodeReady()) this.submitTwoFactor(); });
      if (this.twoFaError.length > 0) {
        Text(translate(this.twoFaError, this.uiLanguage))
          .fontSize(13)
          .fontColor(RustDeskTheme.ERROR)
          .width('100%');
      }
      if (this.enableTrustedDevices) {
        Row() {
          Text(translate('信任此设备，以后连接时不再询问验证码', this.uiLanguage))
            .fontSize(14)
            .fontColor(this.primaryTextColor())
            .layoutWeight(1);
          Toggle({ type: ToggleType.Switch, isOn: this.trustThisDevice })
            .onChange((isOn: boolean) => {
              this.trustThisDevice = isOn;
            });
        }
        .width('100%');
      }
      Row({ space: 12 }) {
        Button(translate('取消', this.uiLanguage))
          .layoutWeight(1)
          .constraintSize({ minHeight: 44 })
          .fontColor(this.primaryTextColor())
          .backgroundColor(this.mutedSurfaceColor())
          .borderRadius(8)
          .onClick(() => {
            this.disconnectSession();
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule));
        Button(translate('验证', this.uiLanguage))
          .layoutWeight(1)
          .constraintSize({ minHeight: 44 })
          .enabled(this.isTwoFactorCodeReady())
          .fontColor(Color.White)
          .backgroundColor(this.isTwoFactorCodeReady() ? RustDeskTheme.ACCENT : '#94A3B8')
          .borderRadius(8)
          .onClick(() => {
            this.submitTwoFactor();
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule));
      }
      .width('100%');
    }
    .width(this.pageWidth > 600 ? 440 : '88%')
    .padding(24)
    .backgroundColor(this.panelColor())
    .border({ width: 1, color: this.themeBorderColor() })
    .borderRadius(14)
    .shadow({ radius: 18, color: '#22000000', offsetX: 0, offsetY: 6 });
  }

  prepareTwoFactorInput(): void {
    // A new challenge must not inherit a trust selection from an earlier
    // connection. Keep the user's choice only while retrying a wrong code.
    if (ConnectionService.getLastConnectionError() !== 'Wrong 2FA Code') this.trustThisDevice = false;
    this.setControlMenu('');
    this.closeRemoteKeyboard();
    RustDeskNapi.appendDiagnosticLog('input-2fa', 'local_input_ready remote_key_capture=false');
    setTimeout(() => {
      if (!this.remotePageVisible || this.connectionStatus !== ConnectionStatus.WAITING_2FA) return;
      try {
        this.getUIContext().getFocusController().requestFocus('remoteTwoFactorInput');
        RustDeskNapi.appendDiagnosticLog('input-2fa', 'local_input_focus_request requested');
      } catch (_e) { RustDeskNapi.appendDiagnosticLog('input-2fa', 'local_input_focus_request failed'); }
    }, 80);
  }

  isTwoFactorCodeReady(): boolean {
    return /^\d{6}$/.test(this.twoFaCode);
  }

  submitTwoFactor(): void {
    if (!this.isTwoFactorCodeReady()) {
      this.twoFaError = '请输入 6 位数字验证码';
      return;
    }
    let result: number = ConnectionService.send2FA(
      this.twoFaCode, this.enableTrustedDevices && this.trustThisDevice);
    RustDeskNapi.appendDiagnosticLog('input-2fa', `submit result=${result} trusted=${this.enableTrustedDevices && this.trustThisDevice}`);
    if (result === 0) {
      this.twoFaCode = '';
      this.twoFaError = '';
      this.connectionStatus = ConnectionStatus.CONNECTING;
    } else {
      this.twoFaError = '验证码发送失败，请重试';
    }
  }

  @Builder
  tabletViewAction(icon: Resource, label: string, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 9 }) {
        Image(icon).width(18).height(18).fillColor(this.tabletDeckDark ? '#B3C7E2' : '#485D7C')
        Text(translate(label, this.uiLanguage)).maxLines(1).minFontSize(10).maxFontSize(14)
          .fontColor(this.tabletDeckDark ? '#EDF4FF' : '#14233B')
      }.width('100%')
    }.width('100%').height(39).padding({ left: 12, right: 8 })
    .borderRadius(10).backgroundColor(Color.Transparent)
    .onClick(() => { this.tabletViewOpen = false; action(); })
  }

  @Builder
  buildTabletLaunchers() {
    if (this.tabletViewOpen) {
      Stack() {}.width('100%').height('100%').zIndex(69).hitTestBehavior(HitTestMode.Block)
        .onClick(() => { this.tabletViewOpen = false; })
      Column() {
        this.tabletViewAction($r('app.media.deck_normal'), '适应画面', () => { this.resetZoomTo100(); })
        this.tabletViewAction($r('app.media.deck_plus'), '放大画面', () => { this.adjustZoom(0.25); })
        this.tabletViewAction($r('app.media.deck_minus'), '缩小画面', () => { this.adjustZoom(-0.25); })
        this.tabletViewAction($r('app.media.keyboard_launcher'), this.tabletDeck ? '收起工作台' : '打开工作台',
          () => { this.toggleManualSplitKeyboard(); })
        this.tabletViewAction($r('app.media.deck_sliders'), '更多控制', () => {
          this.tabletToolbarWasCollapsed = this.remoteToolbarCollapsed;
          this.remoteToolbarCollapsed = false;
          this.tabletMore = true;
        })
      }.width(168).padding(6).zIndex(71)
      .borderRadius(14).backgroundColor(this.tabletDeckDark ? '#1D2B40' : '#FFFFFF')
      .shadow({ radius: 24, offsetY: 6, color: '#360B1C40' })
      .position({ x: this.pageWidth * 0.875 - 168, y: Math.max(4, this.tabletLauncherY() - 54) })
      .transition(this.floatingPanelTransition().animation({ duration: 200, curve: Curve.EaseOut }))
    }
    Column({ space: this.pageWidth * 0.01 }) {
      ForEach([true, false], (keyboard: boolean) => {
        Button({ type: ButtonType.Normal }) {
          Image(keyboard ? $r('app.media.keyboard_launcher') : $r('app.media.deck_sliders'))
            .width('50%').height('50%').objectFit(ImageFit.Contain).draggable(false)
            .fillColor(this.tabletDeckDark ? '#B3C7E2' : '#485D7C')
        }.width(this.tabletLauncherSize()).height(this.tabletLauncherSize()).padding(0).focusable(false)
        .borderRadius(this.tabletLauncherSize() * 0.28).backgroundColor(this.tabletDeckDark ? '#ED233047' : '#F2FBFDFF')
        .shadow({ radius: 8, offsetY: 2, color: '#290A2446' })
        .accessibilityText(translate(keyboard ? (this.tabletDeck ? '收起工作台' : '打开工作台') : '控制与画面', this.uiLanguage))
        .onClick(() => {
          if (keyboard) {
            this.tabletViewOpen = false;
            this.toggleManualSplitKeyboard();
          } else {
            this.releaseFoldPadPointer();
            this.tabletViewOpen = !this.tabletViewOpen;
          }
        })
      }, (keyboard: boolean) => keyboard ? 'keyboard' : 'controls')
    }.position({ x: this.pageWidth * 0.9835 - this.tabletLauncherSize(), y: this.tabletLauncherY() }).zIndex(70)
  }

  tabletLauncherSize(): number { return Math.max(28, this.pageWidth * 0.071); }

  tabletLauncherY(): number {
    return ((this.foldHoverTop || this.pageHeight) + this.pageWidth * 0.0942029) / 2 -
      this.tabletLauncherSize() - this.pageWidth * 0.005;
  }

  @Builder
  buildRemoteScreen() {
      // Keep the viewport and XComponent in one stable branch. Only the
      // toolbar siblings change when entering/exiting immersive mode.
      Stack({ alignContent: this.foldHoverTop > 0 ? Alignment.Top : Alignment.Bottom }) {
        Row() {
        Column() {
          if (this.tabletWorkspace) {
            TabletSessionBar({
              widthVp: this.pageWidth, dark: this.tabletDeckDark, language: this.uiLanguage, split: this.tabletDeck,
              onTheme: () => { this.tabletDeckDark = !this.tabletDeckDark; },
              onExpand: () => { this.toggleManualSplitKeyboard(); }
            })
          }
          Stack() {
            this.buildRemoteViewportWithQualityMonitor();
          }.width('100%').layoutWeight(1)
        }
        .layoutWeight(1)
        .height('100%')
        }
        .width('100%').height(this.foldHoverTop > 0 ? this.foldHoverTop : '100%')

        if (this.foldHoverTop > 0) {
          Column() {
            if (this.tabletDeck && !this.showKeyboardPanel) {
              TabletPortraitDeck({
                widthVp: this.pageWidth, heightVp: this.foldHoverLowerHeight,
                dark: this.tabletDeckDark, language: this.uiLanguage, mac: this.tabletMac,
                left: this.tabletDockLeft, padOpen: this.foldHoverPadOpen, modifierMask: this.getVirtualModifierMask(),
                onKey: (key: string) => { this.handleTabletKey(key); },
                onIme: () => { this.releaseFoldHoverInputs(); this.setFoldHoverPadOpen(false); this.openRemoteKeyboard(); },
                onCloseSplit: () => { this.closeManualSplitKeyboard(); },
                onEdge: (left: boolean) => {
                  this.tabletDockLeft = left;
                  RustDeskNapi.setOption(TABLET_PAD_EDGE_OPTION, left ? 'left' : 'right');
                },
                onRelease: () => { this.releaseFoldPadPointer(); },
                onPadOpen: (open: boolean) => { this.setFoldHoverPadOpen(open); },
                onPadTouch: (event: TouchEvent) => { this.handleFoldPadTouch(event); },
                onMouseButton: (button: number, event: TouchEvent, height: number) => {
                  if (button === 3) this.handleTabletWheel(event, height);
                  else this.handleFoldPadButton(button, event);
                }
              })
            } else {
              FoldHoverInput({
                widthVp: this.pageWidth, language: this.uiLanguage, padOpen: this.foldHoverPadOpen,
                manual: this.remoteSplitInputMode === 'manual',
                imeOpen: this.showKeyboardPanel,
                modifierMask: this.getVirtualModifierMask(),
                onKey: (key: string) => { this.handleFoldHoverKey(key); },
                onIme: () => { this.setFoldHoverPadOpen(false); this.openRemoteKeyboard(); },
                onCloseSplit: () => { this.closeManualSplitKeyboard(); },
                onPadOpen: (open: boolean) => { this.setFoldHoverPadOpen(open); },
                onPadTouch: (event: TouchEvent) => { this.handleFoldPadTouch(event); },
                onMouseButton: (button: number, event: TouchEvent) => { this.handleFoldPadButton(button, event); }
              })
            }
          }.width('100%').height(this.foldHoverLowerHeight).position({ x: 0, y: this.foldHoverLowerStart })
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.isFullScreen || (this.isHandheldDevice() && !this.remoteExternalDisplay) ?
        '#090D14' : (this.isDarkMode ? RustDeskTheme.BG_DARK : '#DCE5F2'));
  }

  @Builder
  buildPcFullscreenExitButton() {
    Button(translate(this.fullscreenTransitioning ? '切换中…' : '退出全屏', this.uiLanguage))
      .width(88)
      .constraintSize({ minHeight: 36 })
      .fontSize(12)
      .fontColor(Color.White)
      .backgroundColor('#99000000')
      .border({ width: 1, color: '#66FFFFFF' })
      .borderRadius(18)
      .enabled(!this.fullscreenTransitioning)
      .onClick(() => {
        this.exitFullScreen();
      })
      .onHover((isHovering: boolean) => {
        this.handleNonRemoteHover(isHovering);
      })
      .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 18, ButtonType.Capsule))
      .position({ x: Math.max(12, this.pageWidth - 100), y: 12 })
      .zIndex(70)
  }

  isPcDevice(): boolean {
    return deviceInfo.deviceType === '2in1' || deviceInfo.deviceType === 'pc' || deviceInfo.deviceType === 'desktop';
  }

  getDesktopFitScale(): number {
    return desktopFitScale(this.componentWidth, this.componentHeight, this.remoteWidth, this.remoteHeight);
  }

  refreshDesktopDensity(): void {
    if (!this.isPcDevice()) return;
    try {
      const density: number = this.getUIContext().vp2px(100) / 100;
      this.desktopDensity = Number.isFinite(density) && density > 0 ? density : 1;
    } catch (_e) {}
  }

  syncDesktopViewScale(): void {
    if (!this.isPcDevice() || this.remoteWidth <= 0 || this.remoteHeight <= 0 ||
      this.componentWidth <= 0 || this.componentHeight <= 0) return;
    this.refreshDesktopDensity();
    this.zoomScale = desktopZoomScale(this.desktopViewMode, this.desktopCustomPercent,
      this.getDesktopFitScale(), this.desktopDensity);
    this.relativePointerSampleValid = false;
    this.clampViewportOffset();
  }

  selectDesktopViewMode(mode: DesktopViewMode): void {
    if (!this.isPcDevice() || this.pipSurfaceOwned || this.remoteWidth <= 0 || this.remoteHeight <= 0) return;
    this.cancelActiveTouchGesture();
    this.desktopViewMode = mode;
    this.offsetX = 0;
    this.offsetY = 0;
    this.syncDesktopViewScale();
    this.syncVirtualMouseToCurrentPointer();
    if (!this.canPanViewport()) this.setPanMode(false);
    this.peerPreferences?.set('desktop-view-mode', this.desktopViewMode);
    this.peerPreferences?.set('desktop-custom-percent', this.desktopCustomPercent.toString());
    RustDeskNapi.appendDiagnosticLog('remote-window',
      `view_mode mode=${mode} percent=${this.getDesktopDisplayedPercent()} density=${this.desktopDensity}`);
  }

  getDesktopDisplayedPercent(): number {
    return Math.round(this.zoomScale * this.getDesktopFitScale() * this.desktopDensity * 100);
  }

  setDesktopCustomPercent(percent: number, anchorRemoteX?: number, anchorRemoteY?: number): void {
    if (!this.isPcDevice() || this.pipSurfaceOwned) return;
    this.refreshDesktopDensity();
    this.desktopViewMode = 'custom';
    this.desktopCustomPercent = desktopScalePercent(percent);
    const nextScale: number = desktopZoomScale('custom', this.desktopCustomPercent,
      this.getDesktopFitScale(), this.desktopDensity);
    // Coordinates are relative to the fit-sized surface before its transform.
    // Toolbar/slider changes zoom around the view center, not its letterbox.
    const localX: number = anchorRemoteX !== undefined ? anchorRemoteX * this.getDisplayWidth() / this.remoteWidth :
      this.componentWidth / 2 - this.getDisplayLeft() - this.offsetX / Math.max(0.01, this.zoomScale);
    const localY: number = anchorRemoteY !== undefined ? anchorRemoteY * this.getDisplayHeight() / this.remoteHeight :
      this.componentHeight / 2 - this.getDisplayTop() - this.offsetY / Math.max(0.01, this.zoomScale);
    this.applyZoomAt(localX, localY, nextScale);
    this.peerPreferences?.set('desktop-view-mode', this.desktopViewMode);
    this.peerPreferences?.set('desktop-custom-percent', this.desktopCustomPercent.toString());
    RustDeskNapi.appendDiagnosticLog('remote-window', `custom_scale percent=${this.desktopCustomPercent}`);
  }

  adjustDesktopWindow(): void {
    if (!this.isPcDevice() || this.isFullScreen || this.fullscreenTransitioning ||
      this.immersiveWindowTransitioning || this.desktopWindowAdjusting || this.pipSurfaceOwned ||
      !this.remotePageVisible || this.remoteWidth <= 0 || this.remoteHeight <= 0 ||
      this.componentWidth <= 0 || this.componentHeight <= 0) return;
    const requestId: number = ++this.desktopWindowRequestId;
    this.desktopWindowAdjusting = true;
    this.setControlMenu('');
    RemoteFullscreenPolicy.fitRemoteWindow(this.remoteWidth, this.remoteHeight, this.componentWidth,
      this.componentHeight, () => requestId === this.desktopWindowRequestId && this.remotePageVisible &&
        !this.isLeavingAfterDisconnect).then((applied: boolean) => {
      if (!applied || requestId !== this.desktopWindowRequestId || !this.remotePageVisible || this.isLeavingAfterDisconnect) return;
      this.selectDesktopViewMode('adaptive');
      this.showFileToast('窗口已按远端比例调整');
    }).catch((error: BusinessError) => {
      if (requestId !== this.desktopWindowRequestId || !this.remotePageVisible || this.isLeavingAfterDisconnect) return;
      RustDeskNapi.appendDiagnosticLog('remote-window', `fit_failed code=${error.code ?? -1}`);
      this.showFileToast('窗口调整失败，请先退出全屏或最大化后重试');
    }).finally(() => {
      if (requestId === this.desktopWindowRequestId) this.desktopWindowAdjusting = false;
    });
  }

  startDesktopWindowTracking(): void {
    if (!this.isPcDevice()) return;
    this.stopDesktopWindowTracking();
    this.desktopWindowVisible = undefined;
    this.desktopWindowActive = true;
    this.refreshDesktopDensity();
    this.pcToolbarPinned = (this.peerPreferences?.get('pc-toolbar-pinned', 'pc-toolbar-pinned') ??
      RustDeskNapi.getOption('pc-toolbar-pinned')) === '1';
    const main = RemoteDisplayPolicy.getMainWindow();
    if (!main) return;
    const listener = (event: window.WindowEventType): void => { this.handleDesktopWindowEvent(event); };
    try {
      main.on('windowEvent', listener);
      this.desktopWindow = main;
      this.desktopWindowListener = listener;
      // Subscribe first so subsequent visibility changes are not missed.
      try { this.desktopWindowVisible = main.isWindowShowing(); } catch (_e) {}
      try { this.desktopWindowActive = main.isFocused(); } catch (_e) {}
    } catch (_e) {
      RustDeskNapi.appendDiagnosticLog('remote-window', 'focus_listener_unavailable');
    }
  }

  stopDesktopWindowTracking(): void {
    ++this.desktopWindowRequestId;
    this.desktopWindowAdjusting = false;
    this.cancelPcToolbarAutoCollapse();
    const main = this.desktopWindow;
    const listener = this.desktopWindowListener;
    this.desktopWindow = undefined;
    this.desktopWindowListener = undefined;
    this.desktopWindowVisible = false;
    if (main && listener) { try { main.off('windowEvent', listener); } catch (_e) {} }
  }

  handleDesktopWindowEvent(event: window.WindowEventType): void {
    if (!this.remotePageVisible || !this.isPcDevice()) return;
    if (event === window.WindowEventType.WINDOW_SHOWN) {
      this.desktopWindowVisible = true;
      return;
    }
    const hidden: boolean = event === window.WindowEventType.WINDOW_HIDDEN ||
      event === window.WindowEventType.WINDOW_DESTROYED;
    if (hidden) this.desktopWindowVisible = false;
    if (event === window.WindowEventType.WINDOW_INACTIVE || hidden) {
      if (this.desktopPaste) this.cancelClipboardShortcut();
      if (this.desktopWindowActive) this.clipboardInactiveAt = Date.now();
      if (hidden) this.clipboardInactiveAt = 0;
      if (this.desktopWindowActive) this.desktopReturnInputFocus = this.pointerOverRemoteViewport || this.pointerCaptureFocused;
      this.desktopWindowActive = false;
      this.remoteToolbarHoverCursorSuppressed = false;
      this.clipboardChangeRevision++;
      this.clipboardPasteKeyHeld = false;
      this.clipboardCopyKeyHeld = false;
      this.clipboardCopyReleaseAt = 0;
      this.clipboardPasteReleaseAt = 0;
      if (this.displaySwitchActive) this.clearDisplaySwitchTransition();
      this.finishRemoteToolbarDrag();
      this.cancelPcToolbarAutoCollapse();
      this.cancelRemoteKeyboardRefocus();
      this.cancelPointerHoverExit();
      this.releaseVirtualMouseButtons();
      this.cancelActiveTouchGesture();
      this.releaseRemoteNavigationKeys('window_inactive');
      ConnectionService.releaseModifiers();
      this.hardwareModifierTrackingActive = false;
      this.hardwareCapsLockInitialized = false;
      this.physicalMouseDeduplicator.clear();
      this.relativePointerSampleValid = false;
      this.pointerCaptureFocused = false;
      this.pointerOverRemoteViewport = false;
      this.setSystemPointerHidden(false);
      RustDeskNapi.takeNativeInputEvents();
      RustDeskNapi.appendDiagnosticLog('remote-window', 'focus_lost input_released=1');
    } else if (event === window.WindowEventType.WINDOW_ACTIVE) {
      // The inactive poll already discards old events. Do not clear here:
      // the pointer press that activated this window may already be queued.
      this.desktopWindowActive = true;
      this.desktopWindowVisible = true;
      this.clipboardInactiveAt = 0;
      this.clipboardChangeRevision++;
      if (this.clipboardSyncEnabled) this.refreshPcClipboardPermission();
      this.requestClipboardPoll();
      this.relativePointerSampleValid = false;
      this.refreshDesktopDensity();
      this.syncDesktopViewScale();
      if (this.desktopReturnInputFocus && !this.controlMenu && !this.showCommunicationPanel &&
        !this.showToolbarOrderEditor && !this.showRemoteFileBrowser) this.requestRemoteInputFocus();
      this.desktopReturnInputFocus = false;
      RustDeskNapi.appendDiagnosticLog('remote-window', 'focus_restored');
    }
  }

  cancelPcToolbarAutoCollapse(): void {
    if (this.pcToolbarCollapseTimer !== -1) {
      clearTimeout(this.pcToolbarCollapseTimer);
      this.pcToolbarCollapseTimer = -1;
    }
  }

  schedulePcToolbarAutoCollapse(): void {
    this.cancelPcToolbarAutoCollapse();
    if (!this.isPcDevice() || this.remoteToolbarDragging ||
      this.pcToolbarPinned || this.remoteToolbarCollapsed || this.controlMenu ||
      !this.pointerOverRemoteViewport || !this.desktopWindowActive) return;
    this.pcToolbarCollapseTimer = setTimeout(() => {
      this.pcToolbarCollapseTimer = -1;
      if (!this.remotePageVisible || this.isLeavingAfterDisconnect || !this.desktopWindowActive ||
        this.pcToolbarPinned || this.controlMenu || !this.pointerOverRemoteViewport ||
        this.leftButtonHeld || this.rightButtonHeld || this.localPointerGestureActive ||
        this.remoteToolbarDragging) return;
      this.setFloatingPanelCollapsed(false, true);
    }, 5000);
  }

  togglePcToolbarPinned(): void {
    this.pcToolbarPinned = !this.pcToolbarPinned;
    this.peerPreferences?.set('pc-toolbar-pinned', this.pcToolbarPinned ? '1' : '0');
    if (this.pcToolbarPinned) this.cancelPcToolbarAutoCollapse();
    else this.schedulePcToolbarAutoCollapse();
  }

  restoreImmersiveWindowPreference(): void {
    if (this.immersivePreferenceRestored || !this.isPcDevice() || this.fileOnly || !this.remotePageVisible ||
      this.isLeavingAfterDisconnect || this.connectionStatus !== ConnectionStatus.CONNECTED ||
      this.immersiveWindowTransitioning || this.fullscreenTransitioning || this.isFullScreen ||
      this.pipSurfaceOwned || this.desktopWindowAdjusting || !RemoteDisplayPolicy.getMainWindow()) return;
    const preferences = this.peerPreferences;
    if (!preferences) return;
    this.immersivePreferenceRestored = true;
    const enabled = preferences.get('pc-immersive-window') === '1';
    RustDeskNapi.appendDiagnosticLog('remote-window', `immersive_preference_restore enabled=${enabled}`);
    if (enabled !== this.immersiveWindow) this.toggleImmersiveWindow(enabled, false);
  }

  toggleImmersiveWindow(enabled: boolean = !this.immersiveWindow, remember: boolean = true): void {
    if (!this.isPcDevice() || this.fileOnly || this.connectionStatus !== ConnectionStatus.CONNECTED ||
      this.immersiveWindowTransitioning || this.fullscreenTransitioning ||
      this.isFullScreen || this.pipSurfaceOwned || this.desktopWindowAdjusting || !this.remotePageVisible || this.isLeavingAfterDisconnect) return;
    if (enabled === this.immersiveWindow) return;
    this.setControlMenu('');
    this.closeRemoteKeyboard();
    const previous = this.immersiveWindow;
    const preferences = this.peerPreferences;
    const requestId = ++this.immersiveWindowRequestId;
    this.immersiveWindowTransitioning = true;
    this.immersiveWindow = enabled;
    RemoteFullscreenPolicy.setBorderless(enabled).then(() => {
      if (requestId !== this.immersiveWindowRequestId || !this.remotePageVisible || this.isLeavingAfterDisconnect ||
        this.peerPreferences !== preferences) return;
      if (remember && this.connectionStatus === ConnectionStatus.CONNECTED) {
        const saved = preferences !== undefined && preferences.set('pc-immersive-window', enabled ? '1' : '0') && preferences.flush();
        RustDeskNapi.appendDiagnosticLog('remote-window', `immersive_preference_save enabled=${enabled} result=${saved}`);
        if (!saved) this.showFileToast('保存沉浸窗口设置失败，请重试');
      }
      this.scheduleSurfaceRebindIfSizeChanged();
    }).catch((error: BusinessError) => {
      if (requestId !== this.immersiveWindowRequestId || !this.remotePageVisible || this.isLeavingAfterDisconnect ||
        this.peerPreferences !== preferences) return;
      this.immersiveWindow = previous;
      RustDeskNapi.appendDiagnosticLog('remote-window', `borderless_failed code=${error.code ?? -1}`);
      this.showFileToast('当前设备无法切换沉浸窗口');
    }).finally(() => {
      if (requestId === this.immersiveWindowRequestId) this.immersiveWindowTransitioning = false;
    });
  }

  restoreImmersiveWindowOnLeave(): void {
    if (!this.immersiveWindow && !this.immersiveWindowTransitioning) return;
    ++this.immersiveWindowRequestId;
    this.immersiveWindow = false;
    this.immersiveWindowTransitioning = false;
    RemoteFullscreenPolicy.setBorderless(false).catch((error: BusinessError) => {
      RustDeskNapi.appendDiagnosticLog('remote-window', `borderless_restore_failed code=${error.code ?? -1}`);
    });
  }

  moveImmersiveWindow(event: TouchEvent): void {
    if (event.type !== TouchType.Down || !this.immersiveWindow || this.isFullScreen) return;
    this.handleNonRemoteHover(true);
    // startMoving must be called from the Down callback, not queued after drag.
    RemoteDisplayPolicy.getMainWindow()?.startMoving().catch((error: BusinessError) => {
      RustDeskNapi.appendDiagnosticLog('remote-window', `move_failed code=${error.code ?? -1}`);
    });
  }

  minimizeImmersiveWindow(): void {
    if (!this.immersiveWindow || this.immersiveWindowTransitioning) return;
    this.handleNonRemoteHover(true);
    this.releaseRemoteNavigationKeys('window_minimize');
    ConnectionService.releaseModifiers();
    RemoteDisplayPolicy.getMainWindow()?.minimize().catch((error: BusinessError) => {
      RustDeskNapi.appendDiagnosticLog('remote-window', `minimize_failed code=${error.code ?? -1}`);
    });
  }

  @Builder
  buildImmersiveWindowControls() {
    Row({ space: 4 }) {
      Row({ space: 6 }) {
        Text('⠿').fontSize(17).fontColor(this.secondaryTextColor())
        Text(translate('App Name', this.uiLanguage)).fontSize(12).fontColor(this.primaryTextColor()).maxLines(1)
      }.height(34).layoutWeight(1).onTouch((event: TouchEvent) => { this.moveImmersiveWindow(event); })
        .accessibilityText(translate('拖动窗口', this.uiLanguage))
      Button('−', { type: ButtonType.Normal }).width(30).height(30).fontSize(20).padding(0)
        .backgroundColor(Color.Transparent).fontColor(this.primaryTextColor()).focusable(false)
        .accessibilityText(translate('最小化', this.uiLanguage)).onClick(() => { this.minimizeImmersiveWindow(); })
      Button(translate('退出沉浸', this.uiLanguage), { type: ButtonType.Normal })
        .constraintSize({ minHeight: 30 }).padding({ left: 10, right: 10 }).fontSize(11).borderRadius(10)
        .backgroundColor(this.controlSelectedBackgroundColor()).fontColor(this.controlSelectedTextColor())
        .enabled(!this.immersiveWindowTransitioning).focusable(false).onClick(() => { this.toggleImmersiveWindow(); })
      .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
      Button('×', { type: ButtonType.Normal }).width(30).height(30).fontSize(19).padding(0)
        .backgroundColor(Color.Transparent).fontColor(RustDeskTheme.ERROR).focusable(false)
        .accessibilityText(translate('断开', this.uiLanguage)).onClick(() => { this.requestDisconnect(); })
    }
    .width(Math.min(350, Math.max(240, this.pageWidth - 24))).height(42).padding({ left: 10, right: 6 })
    .backgroundColor(this.isDarkMode ? '#A61B2638' : '#A6FFFFFF')
    .border({ width: 1, color: this.themeBorderColor() }).borderRadius(14)
    .position({ x: 12, y: 10 }).zIndex(70)
    .onHover((hovered: boolean) => { this.handleNonRemoteHover(hovered); })
  }

  @Builder
  buildRemoteFileBrowser() {
    Stack({ alignContent: Alignment.Center }) {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          Text(translate(this.remoteFileBrowserMode === 'download' ? '从远端取回文件' : '选择远端保存位置', this.uiLanguage))
            .layoutWeight(1)
            .fontSize(18)
            .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
            .fontColor(this.primaryTextColor())
          Button(translate('历史', this.uiLanguage))
            .constraintSize({ minHeight: 34 })
            .fontSize(13)
            .fontColor(RustDeskTheme.ACCENT)
            .backgroundColor(this.isDarkMode ? RustDeskTheme.ACCENT_SOFT_DARK : RustDeskTheme.ACCENT_SOFT)
            .borderRadius(7)
            .onClick(() => {
              this.fileTransferHistoryDialogController.open();
            })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 7, ButtonType.Capsule))
        }
        .width('100%')
        Row({ space: 8 }) {
          Button(translate('上一级', this.uiLanguage))
            .constraintSize({ minHeight: 40 })
            .fontColor(RustDeskTheme.ACCENT)
            .backgroundColor(this.isDarkMode ? RustDeskTheme.ACCENT_SOFT_DARK : RustDeskTheme.ACCENT_SOFT)
            .borderRadius(8)
            .enabled(!this.remoteDirectoryLoading)
            .onClick(() => {
              this.openRemoteDirectory(this.getRemoteParentPath());
            })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
          Button(translate('新建', this.uiLanguage)).constraintSize({ minHeight: 36 }).fontSize(12)
            .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
            .enabled(!this.fileOperationBusy && !this.transferActive && !this.remoteDirectoryLoading && this.remoteDirectoryPath !== '/')
            .onClick(() => { this.editRemoteFileName(); })
          Button(translate('刷新', this.uiLanguage)).constraintSize({ minHeight: 36 }).fontSize(12).enabled(!this.remoteDirectoryLoading && !this.fileOperationBusy)
            .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
            .onClick(() => { this.openRemoteDirectory(this.remoteDirectoryPath); })
          Text(translate(this.remoteDirectoryPath === '/' ? '此电脑' : this.remoteDirectoryPath, this.uiLanguage))
            .layoutWeight(1)
            .fontSize(15)
            .fontColor(this.primaryTextColor())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .accessibilityDescription(translate('长按查看完整内容', this.uiLanguage))
            .gesture(LongPressGesture().onAction(() => { this.showFullText(this.remoteDirectoryPath); }))
        }
        .width('100%')

        Row({ space: 6 }) {
          Text(translate(this.remoteDirectoryLoading ? '读取中…' : `${this.getVisibleRemoteEntries().length} 项 · 文件夹优先`, this.uiLanguage))
            .layoutWeight(1)
            .fontSize(12)
            .fontColor(this.secondaryTextColor())
          Button(translate(`排序：${this.remoteFileSortLabel()}`, this.uiLanguage))
            .constraintSize({ minHeight: 32 })
            .padding({ left: 10, right: 10 })
            .fontSize(12)
            .fontColor(this.controlSelectedTextColor())
            .backgroundColor(this.controlSelectedBackgroundColor())
            .borderRadius(8)
            .bindMenu([
              { value: translate('名称', this.uiLanguage) + (this.remoteFileSortField === 'name' ? '  ✓' : ''),
                action: () => { this.remoteFileSortField = 'name'; } },
              { value: translate('类型（扩展名）', this.uiLanguage) + (this.remoteFileSortField === 'type' ? '  ✓' : ''),
                action: () => { this.remoteFileSortField = 'type'; } },
              { value: translate('大小', this.uiLanguage) + (this.remoteFileSortField === 'size' ? '  ✓' : ''),
                action: () => { this.remoteFileSortField = 'size'; } },
              { value: translate('修改时间', this.uiLanguage) + (this.remoteFileSortField === 'modified' ? '  ✓' : ''),
                action: () => { this.remoteFileSortField = 'modified'; } }
            ], { placement: Placement.BottomRight, enableArrow: true })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
          Button(translate(this.remoteFileSortDescending ? '降序 ↓' : '升序 ↑', this.uiLanguage))
            .constraintSize({ minHeight: 32 })
            .padding({ left: 8, right: 8 })
            .fontSize(12)
            .fontColor(this.primaryTextColor())
            .backgroundColor(this.mutedSurfaceColor())
            .borderRadius(8)
            .onClick(() => { this.remoteFileSortDescending = !this.remoteFileSortDescending; })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
        }
        .width('100%')

        if (this.remoteFileBrowserMode === 'download' && !this.remoteDirectoryLoading) {
          Row({ space: 8 }) {
            Button(translate(this.areAllRemoteEntriesSelected() ? '取消全选' : '全选', this.uiLanguage))
              .constraintSize({ minHeight: 36 })
              .fontSize(13)
              .fontColor(RustDeskTheme.ACCENT)
              .backgroundColor(this.isDarkMode ? RustDeskTheme.ACCENT_SOFT_DARK : RustDeskTheme.ACCENT_SOFT)
              .borderRadius(8)
              .enabled(this.getSelectableRemoteEntries().length > 0)
              .onClick(() => {
                this.toggleSelectAllRemoteEntries();
              })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
            Button(translate('取回当前文件夹', this.uiLanguage))
              .constraintSize({ minHeight: 36 })
              .fontSize(13)
              .fontColor(RustDeskTheme.ACCENT)
              .backgroundColor(this.isDarkMode ? RustDeskTheme.ACCENT_SOFT_DARK : RustDeskTheme.ACCENT_SOFT)
              .borderRadius(8)
              .enabled(this.remoteDirectoryPath.length > 0 && this.remoteDirectoryPath !== '/')
              .onClick(() => {
                this.prepareCurrentRemoteFolderDownload();
              })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
            Blank()
            Text(translate(`已选 ${this.selectedRemoteDownloads.length} 项`, this.uiLanguage))
              .fontSize(13)
              .fontColor(this.secondaryTextColor())
          }
          .width('100%')
        }

        if (this.remoteDirectoryLoading) {
          Column() {
            LoadingProgress().width(40).height(40).color(RustDeskTheme.ACCENT)
          }
          .layoutWeight(1)
          .width('100%')
          .justifyContent(FlexAlign.Center)
        } else if (this.getVisibleRemoteEntries().length === 0) {
          Column({ space: 8 }) {
            Text(translate(this.remoteFileBrowserMode === 'download' ? '此文件夹为空' : '没有子文件夹', this.uiLanguage))
              .fontSize(15)
              .fontColor(this.secondaryTextColor())
          }
          .layoutWeight(1)
          .width('100%')
          .justifyContent(FlexAlign.Center)
        } else {
          List({ space: 6 }) {
            ForEach(this.getVisibleRemoteEntries(), (entry: RemoteDirectoryEntry) => {
              ListItem() {
                Row({ space: 10 }) {
                  if (this.remoteFileBrowserMode === 'download' && entry.entryType !== 3) {
                    Toggle({ type: ToggleType.Checkbox, isOn: this.isRemoteEntrySelected(entry) })
                      .width(24)
                      .height(24)
                      .selectedColor(RustDeskTheme.ACCENT)
                      .onChange(() => {
                        this.toggleRemoteDownloadEntry(entry);
                      })
                  }
                  Column() {
                    Text(translate(this.remoteEntryBadge(entry), this.uiLanguage))
                      .fontSize(this.remoteEntryBadge(entry).length > 3 ? 10 : 12)
                      .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
                      .fontColor(this.isRemoteDirectory(entry) ? RustDeskTheme.ACCENT : this.secondaryTextColor())
                      .maxLines(1)
                  }
                  .width(44)
                  .height(44)
                  .justifyContent(FlexAlign.Center)
                  .backgroundColor(this.isRemoteDirectory(entry) ?
                    (this.isDarkMode ? RustDeskTheme.ACCENT_SOFT_DARK : RustDeskTheme.ACCENT_SOFT) :
                    this.mutedSurfaceColor())
                  .borderRadius(10)

                  Column({ space: 4 }) {
                    Text(entry.name)
                      .width('100%')
                      .fontSize(15)
                      .fontWeight(500)
                      .fontColor(this.primaryTextColor())
                      .maxLines(3)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .accessibilityDescription(translate('长按查看完整内容', this.uiLanguage))
                      .gesture(LongPressGesture().onAction(() => { this.showRemoteEntryDetails(entry); }))
                    Text(translate(this.remoteEntryMetadata(entry), this.uiLanguage))
                      .width('100%')
                      .fontSize(12)
                      .fontColor(this.secondaryTextColor())
                      .wordBreak(WordBreak.BREAK_ALL)
                  }
                    .layoutWeight(1)
                    .onClick(() => {
                      if (this.isRemoteDirectory(entry)) {
                        this.openRemoteDirectory(this.joinRemotePath(entry.name));
                      } else if (this.remoteFileBrowserMode === 'download') {
                        this.toggleRemoteDownloadEntry(entry);
                      }
                    })
                  if (entry.entryType !== 3) {
                    Button('⋯').height(36).width(40).fontSize(20)
                      .enabled(!this.fileOperationBusy && !this.transferActive)
                      .bindMenu([
                        { value: translate('查看完整信息', this.uiLanguage), action: () => { this.showRemoteEntryDetails(entry); } },
                        { value: translate('重命名', this.uiLanguage), action: () => { this.editRemoteFileName(entry); } },
                        { value: translate('删除', this.uiLanguage), action: () => { this.deleteRemoteEntry(entry); } }
                      ])
                  }
                  if (this.isRemoteDirectory(entry)) {
                    Text('›')
                      .width(28)
                      .fontSize(24)
                      .fontColor(RustDeskTheme.ACCENT)
                      .textAlign(TextAlign.Center)
                      .onClick(() => {
                        this.openRemoteDirectory(this.joinRemotePath(entry.name));
                      })
                  }
                }
                .width('100%')
                .constraintSize({ minHeight: 68 })
                .padding({ left: 10, right: 10, top: 8, bottom: 8 })
                .backgroundColor(this.isRemoteEntrySelected(entry) ?
                  (this.isDarkMode ? RustDeskTheme.ACCENT_SOFT_DARK : RustDeskTheme.ACCENT_SOFT) :
                  Color.Transparent)
                .borderRadius(8)
              }
            }, (entry: RemoteDirectoryEntry) => `${entry.entryType}:${entry.name}`)
          }
          .layoutWeight(1)
          .width('100%')
          .divider({ strokeWidth: 1, color: this.isDarkMode ? RustDeskTheme.DIVIDER_DARK : RustDeskTheme.DIVIDER })
        }

        if (this.fileOperationBusy) { Text(translate('等待远端确认操作…', this.uiLanguage)).fontSize(12).fontColor(this.secondaryTextColor()) }
        if (this.remoteFileBrowserMode === 'upload') {
          Text(translate(`待发送 ${this.uploadQueue.length + 1} 个项目 · 同名文件将覆盖；文件夹递归发送文件内容，空文件夹不保留`, this.uiLanguage))
            .fontSize(12).fontColor(this.secondaryTextColor())
        }
        Row({ space: 12 }) {
          Button(translate('取消', this.uiLanguage))
            .layoutWeight(1)
            .constraintSize({ minHeight: 42 })
            .borderRadius(8)
            .fontColor(this.primaryTextColor())
            .backgroundColor(this.mutedSurfaceColor())
            .onClick(() => {
              this.closeRemoteFileBrowser(true);
            })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
          if (this.remoteFileBrowserMode === 'download') {
            Button(translate(`取回所选 (${this.selectedRemoteDownloads.length})`, this.uiLanguage))
              .layoutWeight(1)
              .constraintSize({ minHeight: 42 })
              .borderRadius(8)
              .enabled(this.selectedRemoteDownloads.length > 0 && !this.remoteDirectoryLoading)
              .backgroundColor(RustDeskTheme.ACCENT)
              .onClick(() => {
                this.prepareRemoteDownload(this.selectedRemoteDownloads);
              })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
          } else {
            Button(translate('发送到这里', this.uiLanguage))
              .layoutWeight(1)
              .constraintSize({ minHeight: 42 })
              .borderRadius(8)
              .enabled(this.remoteDirectoryPath.length > 0 && this.remoteDirectoryPath !== '/' && !this.remoteDirectoryLoading)
              .backgroundColor(RustDeskTheme.ACCENT)
              .onClick(() => {
                AlertDialog.show({ title: translate('确认发送文件', this.uiLanguage),
                  message: translate(`即将发送 ${this.uploadQueue.length + 1} 个文件。同名远端文件会被覆盖，请确认目录正确。`, this.uiLanguage),
                  primaryButton: { value: translate('取消', this.uiLanguage), action: () => {} },
                  secondaryButton: { value: translate('发送', this.uiLanguage), action: () => { this.startPendingFileUpload(); } } });
              })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
          }
        }
        .width('100%')
      }
      .width(this.isLargeLayout() ? 680 : '96%')
      .height(this.isLargeLayout() ? '84%' : '90%')
      .padding(16)
      .backgroundColor(this.panelColor())
      .border({ width: 1, color: this.themeBorderColor() })
      .borderRadius(8)
      .shadow({ radius: 28, color: '#500C1524', offsetX: 0, offsetY: 10 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#99000000')
  }

  @Builder
  buildTransferProgress() {
    Column({ space: 7 }) {
      Row({ space: 10 }) {
        Text(translate(this.transferDirection === 'download' ? '正在取回文件' : '正在发送文件', this.uiLanguage))
          .fontSize(14)
          .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
          .fontColor(this.primaryTextColor())
        if (this.transferTotalItems > 1) {
          Text(translate(`${this.transferCompletedItems}/${this.transferTotalItems} 项`, this.uiLanguage))
            .fontSize(12)
            .fontColor(this.secondaryTextColor())
        }
        Blank()
        Text(translate(this.transferCancelling ? '正在取消…' : this.formatTransferSpeed(this.transferSpeedBytesPerSecond), this.uiLanguage))
          .fontSize(12)
          .fontColor(this.transferCancelling ? this.secondaryTextColor() : RustDeskTheme.ACCENT)
        Button(translate('取消', this.uiLanguage))
          .constraintSize({ minHeight: 30 })
          .fontSize(12)
          .fontColor('#C83B45')
          .backgroundColor(this.isDarkMode ? '#3A2025' : '#FFF0F1')
          .borderRadius(8)
          .enabled(!this.transferCancelling)
          .onClick(() => {
            this.cancelActiveFileTransfer();
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
      }
      .width('100%')

      Progress({ value: this.transferProgress, total: 100, type: ProgressType.Linear })
        .width('100%')
        .height(7)
        .color(RustDeskTheme.ACCENT)

      Row() {
        Text(translate(`${this.formatFileSize(this.transferTransferredBytes)} / ${this.transferTotalBytes > 0 ?
          this.formatFileSize(this.transferTotalBytes) : '计算中'}`, this.uiLanguage))
          .fontSize(12)
          .fontColor(this.secondaryTextColor())
        Blank()
        Text(translate(`${Math.floor(this.transferProgress)}%`, this.uiLanguage))
          .fontSize(12)
          .fontColor(this.primaryTextColor())
      }
      .width('100%')
    }
    .width(this.isLargeLayout() ? 520 : '94%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .backgroundColor(this.panelColor())
    .border({ width: 1, color: this.themeBorderColor() })
    .borderRadius(12)
    .shadow({ radius: 14, color: '#300C1524', offsetX: 0, offsetY: 5 })
    .position({ x: this.isLargeLayout() ? 24 : '3%', y: 16 })
  }

  @Builder
  buildRemoteViewportWithQualityMonitor() {
    Stack({ alignContent: Alignment.TopEnd }) {
      // Keep the canvas and both cursor layers at their pre-IME size on all
      // handheld aspect ratios, including square/portrait foldable inner screens.
      Stack({ alignContent: Alignment.TopEnd }) {
        // The native Surface stays in place for the entire transition. Only
        // memory-only overlays move; loading an Image cannot expose a hole.
        Stack() { this.buildRemoteViewport(); }
          .width('100%').height('100%')
        if (this.displaySwitchIncomingImage) this.buildDisplaySwitchImage(this.displaySwitchIncomingImage, false);
        if (this.displaySwitchImage) this.buildDisplaySwitchImage(this.displaySwitchImage, true);
        if (this.showVirtualMouse && this.isHandheldDevice() && !this.pipSurfaceOwned && !this.displaySwitchActive) {
          this.buildVirtualMousePointer();
          this.buildVirtualMouseOverlay();
        }
        if (this.displaySwitchActive) {
          Column() {}
            .width('100%').height('100%')
            .hitTestBehavior(HitTestMode.Block)
            .accessibilityLevel('no')
        }
      }
      .width('100%')
      .height(this.getRemoteCanvasHeight())
      .constraintSize({ minHeight: this.foldHoverTop > 0 ? 0 : this.keyboardViewportHeight })
      .align(Alignment.TopStart)
      .translate({ y: this.getKeyboardCanvasShiftY() })
      .backgroundColor('#090D14')
      if (this.pipSurfaceOwned) {
        this.buildPictureInPicturePlaceholder();
      }
      if (this.showQualityMonitor) this.buildDraggableQualityMonitor();
      if (this.virtualGamepadEnabled && this.gamepadCanForward() && this.qualityViewportWidth > 0 && this.qualityViewportHeight > 0) {
        if (this.qualityViewportWidth >= 240 && this.qualityViewportHeight >= 160) {
          if (this.gameScreenCoexistFits && this.gamepadFloatingControlsPlan().fits) {
            VirtualGamepad({ viewportWidth: this.qualityViewportWidth, viewportHeight: this.qualityViewportHeight,
              onButton: (code: number, down: boolean) => { this.gamepadVirtualButton(code, down) },
              onAxis: (axis: number, x: number, y: number) => { this.gamepadVirtualAxis(axis, x, y) } })
          } else if (!this.gameScreenCoexistFits) {
            Text(translate('屏幕空间不足，虚拟手柄暂时隐藏；请放大窗口或减少屏幕按键', this.uiLanguage))
              .fontSize(12).fontColor(Color.White).padding(8).backgroundColor('#B0283448')
              .borderRadius(8).align(Alignment.Center).hitTestBehavior(HitTestMode.None)
          } else {
            Text(translate('屏幕空间不足，虚拟手柄暂时隐藏；请收起控制栏或放大窗口', this.uiLanguage))
              .fontSize(12).fontColor(Color.White).padding(8).backgroundColor('#B0283448')
              .borderRadius(8).align(Alignment.Center).hitTestBehavior(HitTestMode.None)
          }
        } else {
          Text(translate('窗口过小，请放大窗口以使用虚拟手柄', this.uiLanguage))
            .fontSize(12).fontColor(Color.White).padding(8).backgroundColor('#B0283448')
            .borderRadius(8).align(Alignment.Center).hitTestBehavior(HitTestMode.None)
        }
      }
      if (this.gameModeEnabled && this.gameScreenEditing) {
        Column() {}.width('100%').height('100%').hitTestBehavior(HitTestMode.Block).zIndex(19)
      }
      if (this.gameModeEnabled && this.gameScreenEnabled && (this.gamepadCanForward() || this.gameScreenEditing) &&
        this.qualityViewportWidth > 0 && this.qualityViewportHeight > 0) {
        GameScreenOverlay({ keys: $gameScreenKeys,
          editing: this.gameScreenEditing, selected: this.gameScreenSelected,
          viewportWidth: this.qualityViewportWidth, viewportHeight: this.qualityViewportHeight,
          onButton: (id: number, target: string, down: boolean) => { this.gameScreenButton(id, target, down) },
          onSelect: (id: number) => {
            this.gameScreenSelected = id;
            RustDeskNapi.appendDiagnosticLog('game-mode', 'screen_edit_touch');
          },
          onMove: (id: number, x: number, y: number) => { this.moveGameScreenKey(id, x, y) } })
          .zIndex(20)
      }
      if (this.gameModeEnabled && this.connectionStatus === ConnectionStatus.CONNECTED && !this.fileOnly &&
        !this.pipSurfaceOwned && this.qualityViewportWidth > 0 && this.qualityViewportHeight > 0) {
        this.buildGameConsole()
      }
    }
    .width('100%')
    .layoutWeight(1)
    .constraintSize({ maxHeight: this.getKeyboardViewportMaxHeight() })
    .clip(true)
    .onAreaChange((_oldValue: Area, newValue: Area) => {
      const previousWidth: number = this.qualityViewportWidth;
      const previousHeight: number = this.qualityViewportHeight;
      this.qualityViewportWidth = Number(newValue.width);
      this.qualityViewportHeight = Number(newValue.height);
      this.prepareDefaultGameScreenLayout();
      if (Math.abs(previousWidth - this.qualityViewportWidth) > 0.5 ||
        Math.abs(previousHeight - this.qualityViewportHeight) > 0.5) this.refreshGameScreenAvoidance();
      if (this.showKeyboardPanel && Math.abs(previousHeight - this.qualityViewportHeight) > 0.5) {
        this.traceRemoteKeyboardState('visible_viewport_changed');
      }
    })
  }

  @Builder
  buildDisplaySwitchImage(snapshot: DisplaySwitchImage, outgoing: boolean) {
    Stack({ alignContent: Alignment.Center }) {
      Stack({ alignContent: Alignment.Center }) {
        Image(snapshot.pixelMap)
          .width(snapshot.width).height(snapshot.height)
          .objectFit(ImageFit.Fill)
          .draggable(false)
          .onComplete((event) => {
            this.traceDisplaySwitch(`image_event role=${outgoing ? 'old' : 'new'} status=${event?.loadingStatus ?? -1}`);
            if (event?.loadingStatus === 1) this.onDisplaySwitchImageReady(snapshot, outgoing);
          })
          .onError(() => { this.onDisplaySwitchImageError(snapshot, outgoing); })
      }
      .width(snapshot.canvasWidth).height(snapshot.canvasHeight)
      .backgroundColor(!outgoing || this.displaySwitchImageReady ? '#090D14' : Color.Transparent)
      .clip(true)
      .translate({ x: snapshot.x, y: snapshot.y })
      .scale({ x: snapshot.zoom, y: snapshot.zoom })
    }
    .id(outgoing ? 'displaySwitchOutgoingImage' : 'displaySwitchIncomingImage')
    .width('100%').height('100%')
    .backgroundColor(!outgoing || this.displaySwitchImageReady ? '#090D14' : Color.Transparent)
    .clip(true)
    .translate({ x: outgoing ? this.displaySwitchOutgoingX : this.displaySwitchIncomingX })
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no')
  }

  @Builder
  buildPictureInPicturePlaceholder() {
    // Outside the zoom/pan transform so the return button is always reachable.
    Column({ space: 16 }) {
      Text(translate('远端画面正在画中画中显示', this.uiLanguage))
        .fontSize(16).fontColor(Color.White)
      Text(translate('小窗用于查看画面，返回主窗口后继续操作', this.uiLanguage))
        .fontSize(13).fontColor('#C3CBD5').textAlign(TextAlign.Center)
      Button(translate('返回主画面', this.uiLanguage))
        .onClick(() => { this.pictureInPicture?.stop(); })
        .enabled(this.pipPhase === 'active')
      .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
    }
    .padding(24).width('100%').height('100%')
    .justifyContent(FlexAlign.Center).backgroundColor('#111820')
    .hitTestBehavior(HitTestMode.Default).zIndex(40)
  }

  @Builder
  buildRemoteViewport() {
    Stack({ alignContent: Alignment.Center }) {
      Button('', { stateEffect: false })
        .id('remoteInputCapture')
        .width(this.inputMode === INPUT_MODE_MOUSE ? '100%' : this.getDisplayWidth())
        .height(this.inputMode === INPUT_MODE_MOUSE ? '100%' : this.getDisplayHeight())
        .padding(0)
        .borderRadius(0)
        .stateEffect(false)
        .backgroundColor('#01000000')
        .opacity(0.001)
        .zIndex(10)
        // Keep touch capture, but let the native projected surface receive
        // unpressed mouse movement instead of starving its registered callback.
        .hitTestBehavior(this.remoteExternalDisplay ? HitTestMode.Transparent : HitTestMode.Block)
        .mouseResponseRegion({ x: 0, y: 0, width: '100%', height: '100%' })
        .focusable(!this.showKeyboardPanel)
        .defaultFocus(!this.showKeyboardPanel)
        .focusOnTouch(!this.showKeyboardPanel)
        .onClick((event: ClickEvent) => {
          this.requestRemoteInputFocus();
          this.handleRemoteClickFallback(event);
        })
        .onTouch((event: TouchEvent) => {
          this.handleRemoteTouch(event);
        })
        .onMouse((event: MouseEvent) => {
          this.handleRemoteMouse(event);
        })
        .onHover((isHovering: boolean) => {
          this.handleRemoteHover(isHovering);
        })
        .onFocus(() => { this.pointerCaptureFocused = true; })
        .onBlur(() => {
          this.pointerCaptureFocused = false;
          if (this.localPointerGestureActive) {
            RustDeskNapi.appendDiagnosticLog('input', 'input_blur ignored_during_touch_gesture');
            return;
          }
          this.releaseHeldMouseButtons('input_blur');
          this.releaseRemoteNavigationKeys('input_blur');
        })
        .onAxisEvent((event: AxisEvent) => {
          this.handleRemoteAxis(event);
        })
        .onKeyEvent((event: KeyEvent) => {
          return this.handleRemoteKey(event);
        })
        .onKeyEventDispatch((event: KeyEvent) => {
          return this.handleRemoteKey(event);
        })

      if (this.showRemoteSurface) {
        XComponent({
          id: 'remoteScreen' + this.surfaceEpoch.toString(),
          type: XComponentType.SURFACE,
          libraryname: 'entry',
          controller: this.xComponentController
        })
          .width(this.getDisplayWidth())
          .height(this.getDisplayHeight())
          .hitTestBehavior(this.remoteExternalDisplay ? HitTestMode.Default : HitTestMode.None)
          .id('remoteNativeInputCapture')
          .focusable(!this.showKeyboardPanel)
          .onBlur(() => { this.releaseRemoteNavigationKeys('native_input_blur'); })
          .onLoad(() => {
            this.onSurfaceReady();
            setTimeout(() => this.requestRemoteInputFocus(), 60);
          })
      }

      if (!this.hasVideo) {
        Column({ space: 12 }) {
          LoadingProgress()
            .width(42)
            .height(42)
            .color(RustDeskTheme.ACCENT)
          Text(translate('Connected', this.uiLanguage))
            .fontSize(RustDeskTheme.FONT_SIZE_TITLE)
            .fontColor(Color.White)
            .fontWeight(RustDeskTheme.FONT_WEIGHT_BOLD)
          Text(translate('Remote Desktop', this.uiLanguage))
            .fontSize(RustDeskTheme.FONT_SIZE_BODY)
            .fontColor(Color.Gray)
          Text(translate(this.videoWaitingHint, this.uiLanguage))
            .fontSize(12)
            .fontColor('#C3CBD5')
            .textAlign(TextAlign.Center)
            .padding({ left: 24, right: 24 })
        }
        .width('100%').height('100%')
        .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center)
      }

      if (this.shouldShowCursorOverlay()) {
        this.buildCursorOverlay();
      }

      if (this.showLeftButtonHoldIndicator && this.inputMode === INPUT_MODE_MOUSE && !this.isPanMode) {
        Row({ space: 6 }) {
          Circle()
            .width(8)
            .height(8)
            .backgroundColor(Color.White)
            .hitTestBehavior(HitTestMode.None)
          Text(translate('左键按住', this.uiLanguage))
            .fontSize(12)
            .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
            .fontColor(Color.White)
            .hitTestBehavior(HitTestMode.None)
        }
        .padding({ left: 11, right: 11, top: 7, bottom: 7 })
        .borderRadius(16)
        .backgroundColor(RustDeskTheme.ACCENT)
        .position({ x: 12, y: 12 })
        .zIndex(30)
        .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .backgroundColor('#090D14')
    .onMouse((event: MouseEvent) => {
      if (!this.remoteExternalDisplay) return;
      // Bubble fallback for the projected viewport, including letterboxing.
      if (event.action === MouseAction.Move || event.action === MouseAction.Hover) this.pointerViewportMoves++;
      this.handleRemoteMouse(event, false, true);
    })
    .onAreaChange((oldValue: Area, newValue: Area) => {
      let previousWidth: number = this.componentWidth;
      let previousHeight: number = this.componentHeight;
      this.componentWidth = newValue.width as number;
      this.componentHeight = this.foldHoverTop <= 0 && this.showKeyboardPanel && this.isHandheldDevice() && this.keyboardViewportHeight > 0 ?
        this.keyboardViewportHeight : newValue.height as number;
      if (Math.abs(this.componentWidth - previousWidth) > 0.5 ||
        Math.abs(this.componentHeight - previousHeight) > 0.5) {
        if (this.displaySwitchActive) this.clearDisplaySwitchTransition();
        this.stopEdgeAutoPan();
        this.syncDesktopViewScale();
        this.clampViewportOffset();
        this.refreshCursorOverlayGeometry('viewport');
        this.syncVirtualMouseToCurrentPointer();
      }
      this.scheduleSurfaceRebindIfSizeChanged();
    })
    .translate({ x: this.offsetX, y: this.offsetY })
    .scale({ x: this.zoomScale, y: this.zoomScale })
  }

  @Builder
  buildErrorView() {
    Column({ space: 14 }) {
      Text(translate('连接失败', this.uiLanguage))
        .fontSize(24)
        .fontWeight(RustDeskTheme.FONT_WEIGHT_BOLD)
        .fontColor(this.primaryTextColor());
      Text(translate(this.connectionError.length > 0 ? this.connectionError : 'Connection failed', this.uiLanguage))
        .fontSize(RustDeskTheme.FONT_SIZE_TITLE)
        .fontColor(RustDeskTheme.ERROR)
        .textAlign(TextAlign.Center)
        .padding({ left: 24, right: 24 });
      Button(translate('Retry', this.uiLanguage)).fontColor(Color.White).backgroundColor(RustDeskTheme.ACCENT).borderRadius(8)
        .onClick(() => { this.retrySession(); })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule));
      Button(translate('Back', this.uiLanguage)).fontColor(this.primaryTextColor()).backgroundColor(this.mutedSurfaceColor()).borderRadius(8)
        .onClick(() => { this.disconnectSession(); })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule));
    }
    .width('100%').height('100%').justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Center);
  }

  floatingPanelTransition(): TransitionEffect {
    return TransitionEffect.OPACITY.combine(
      TransitionEffect.scale({ x: 0.94, y: 0.94, centerX: 0, centerY: 0 }));
  }

  setFloatingPanelCollapsed(keyboard: boolean, collapsed: boolean): void {
    if (!keyboard && collapsed && this.tabletMore) {
      this.setControlMenu('');
      this.tabletMore = false;
      this.remoteToolbarCollapsed = this.tabletToolbarWasCollapsed;
      return;
    }
    // Keep the same top-left anchor and never refocus the IME or release modifiers.
    this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut }, () => {
      if (keyboard) {
        this.keyboardToolsCollapsed = collapsed;
      } else {
        this.remoteToolbarCollapsed = collapsed;
      }
    });
    this.peerPreferences?.set(keyboard ? 'keyboard-tools-collapsed' : 'remote-toolbar-collapsed', collapsed ? '1' : '0');
    if (!keyboard && !collapsed) this.schedulePcToolbarAutoCollapse();
  }

  @Builder
  buildFloatingCollapseButton(keyboard: boolean) {
    Button() {
      if (keyboard) {
        Text(this.isHandheldLandscape() ? '⌃' : '‹').fontSize(24).fontColor(this.primaryTextColor())
      } else {
        Image($r('app.media.remote_keyboard_expand')).width(18).height(18)
          .fillColor(this.controlMenuIconColor('keyboard'))
          .rotate({ angle: this.isPcDevice() ? 180 : 0 })
          .hitTestBehavior(HitTestMode.None)
      }
    }
      .width(34)
      .height(38)
      .padding(0)
      .fontSize(24)
      .fontColor(this.primaryTextColor())
      .backgroundColor(this.isDarkMode ? '#991C222D' : '#99F7F9FD')
      .border({ width: 1, color: this.themeBorderColor() })
      .borderRadius(8)
      .focusable(false)
      .accessibilityText(translate('收起', this.uiLanguage))
      .onClick(() => {
        this.setFloatingPanelCollapsed(keyboard, true);
      })
        .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
  }

  @Builder
  buildFloatingDragHandle(keyboard: boolean) {
    Button('⋮')
      .width(keyboard ? (this.isHandheldLandscape() ? 42 : 24) : 20)
      .constraintSize({ minHeight: 38 })
      .padding(0)
      .fontSize(18)
      .fontColor(this.secondaryTextColor())
      .backgroundColor(Color.Transparent)
      .focusable(false)
      .gesture(
        PanGesture({ fingers: 1, direction: PanDirection.All, distance: 4 })
          .onActionStart(() => {
            if (keyboard) this.beginKeyboardToolsDrag(); else this.beginRemoteToolbarDrag();
          })
          .onActionUpdate((event: GestureEvent) => {
            if (keyboard) {
              this.updateKeyboardToolsDrag(event.offsetX, event.offsetY);
            } else {
              this.updateRemoteToolbarDrag(event.offsetX, event.offsetY);
            }
          })
          .onActionEnd(() => { if (keyboard) this.finishKeyboardToolsDrag(); else this.finishRemoteToolbarDrag(); })
          .onActionCancel(() => { if (keyboard) this.finishKeyboardToolsDrag(); else this.finishRemoteToolbarDrag(); })
      )
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
  }

  setControlMenu(category: string): void {
    if (category.length > 0 && (!this.remotePageVisible || this.isLeavingAfterDisconnect)) return;
    if (category.length > 0 && this.clipboardShortcutActive) this.cancelClipboardShortcut();
    if (category.length === 0 && this.controlMenuClosing) return;
    if (this.showOrientationDialog && category !== 'orientation') this.finishOrientationMenu();
    this.cancelPcToolbarAutoCollapse();
    this.handleNonRemoteHover(true);
    this.releaseVirtualMouseButtons();
    this.cancelActiveTouchGesture();
    if (category !== 'screens' || this.controlMenu !== 'screens') this.resolutionMenuExpanded = false;
    if (category === 'screens') this.refreshDisplayControls();
    const epoch = ++this.controlMenuAnimationEpoch;
    if (category.length === 0) {
      if (this.controlMenu.length === 0 || this.controlMenuProgress === 0) {
        this.resetControlMenuAnimation();
      } else {
        // Keep the category/scrim mounted until the exit finishes so the
        // closing tap and hardware input cannot leak through to the peer.
        this.controlMenuClosing = true;
        this.animateControlMenu(0, epoch);
      }
    } else {
      const mounted = this.controlMenu.length > 0;
      this.controlMenu = category;
      this.controlMenuClosing = false;
      if (mounted) {
        this.animateControlMenu(1, epoch);
      } else {
        this.controlMenuProgress = 0;
        try {
          this.getUIContext().postFrameCallback(new ViewportFrameCallback(() => {
            if (epoch === this.controlMenuAnimationEpoch) this.animateControlMenu(1, epoch);
          }));
        } catch (_error) {
          this.controlMenuProgress = 1;
        }
      }
    }
    RustDeskNapi.appendDiagnosticLog('remote-ui', `control_menu category=${category || 'closed'}`);
  }

  animateControlMenu(progress: number, epoch: number): void {
    if (epoch !== this.controlMenuAnimationEpoch) return;
    try {
      this.getUIContext().animateTo({ duration: 160, curve: Curve.EaseInOut, onFinish: () => {
        if (epoch !== this.controlMenuAnimationEpoch) return;
        if (progress === 0) {
          this.controlMenu = '';
          this.controlMenuClosing = false;
        }
      } }, () => {
        if (epoch === this.controlMenuAnimationEpoch) this.controlMenuProgress = progress;
      });
    } catch (_error) {
      this.controlMenuProgress = progress;
      if (progress === 0) {
        this.controlMenu = '';
        this.controlMenuClosing = false;
      }
    }
  }

  resetControlMenuAnimation(): void {
    this.controlMenuAnimationEpoch++;
    this.controlMenu = '';
    this.controlMenuProgress = 0;
    this.controlMenuClosing = false;
  }

  toggleControlMenu(category: string): void {
    this.setControlMenu(this.controlMenu === category ? '' : category);
  }

  controlMenuIcon(category: string): Resource {
    switch (category) {
      case 'screens': return $r('app.media.remote_menu_screens');
      case 'input': return $r('app.media.remote_menu_input');
      case 'keyboard': return $r('app.media.keyboard_launcher');
      case 'view': return $r('app.media.remote_menu_view');
      case 'disconnect': return $r('app.media.remote_menu_disconnect');
      default: return $r('app.media.remote_menu_more');
    }
  }

  controlMenuSelected(category: string): boolean {
    if (category === 'view' && this.controlMenu === 'orientation') return true;
    return this.controlMenu === category;
  }

  controlMenuIconColor(category: string): ResourceColor {
    if (category === 'disconnect') {
      return this.isDarkMode ? RustDeskTheme.CONTROL_DANGER_ICON_DARK : RustDeskTheme.ERROR;
    }
    if (this.controlMenuSelected(category)) return this.controlSelectedTextColor();
    return this.isDarkMode ? RustDeskTheme.CONTROL_ICON_DARK : RustDeskTheme.CONTROL_ICON;
  }

  @Builder
  buildUnifiedControlItems(vertical: boolean) {
    ForEach(REMOTE_CONTROL_CATEGORIES, (category: string) => {
      this.buildControlCategoryButton(category, vertical)
    }, (category: string) => category)
  }

  @Builder
  buildControlCategoryButton(category: string, vertical: boolean) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 3 }) {
        Image(this.controlMenuIcon(category)).width(20).height(20)
          .fillColor(this.controlMenuIconColor(category))
          .hitTestBehavior(HitTestMode.None)
        Text(translate(remoteControlCategoryLabel(category), this.uiLanguage))
          .fontFamily(RemoteGlassStyle.FONT)
          .fontSize(11).wordBreak(WordBreak.BREAK_ALL)
          .fontWeight(this.controlMenuSelected(category) ? 600 : 500)
          .fontColor(category === 'disconnect' ? this.controlMenuIconColor(category) :
            (this.controlMenuSelected(category) ? this.controlSelectedTextColor() : this.primaryTextColor()))
      }
    }
    .width(this.controlCategoryButtonWidth(category, vertical))
    .height(this.getRemoteToolbarButtonHeight() + 8)
    .padding({ left: 2, right: 2, top: 3, bottom: 3 })
    .backgroundColor(this.controlMenuSelected(category) ? this.controlSelectedBackgroundColor() : Color.Transparent)
    .border({ width: this.controlMenuSelected(category) ? 1 : 0, color: this.controlSelectedBorderColor() })
    .borderRadius(10).focusable(false)
    .accessibilityText(translate(remoteControlCategoryLabel(category), this.uiLanguage))
    .onAreaChange((_oldValue: Area, area: Area) => { this.recordControlMenuAnchor(category, area); })
    .onClick(() => {
      if (category === 'disconnect') {
        this.setControlMenu('');
        this.requestDisconnect();
      } else {
        this.toggleControlMenu(category);
      }
    })
  }

  controlCategoryButtonWidth(category: string, vertical: boolean): number {
    const label = translate(remoteControlCategoryLabel(category), this.uiLanguage);
    let units: number = 0;
    for (let index = 0; index < label.length; index++) units += label.charCodeAt(index) <= 127 ? 7 : 12;
    return Math.max(this.adaptiveToolbarButtonWidth(vertical ? 80 : 38),
      Math.ceil(units * Math.max(1, this.uiFontScale) + 12));
  }

  getControlMenuWidth(): number {
    return this.getControlMenuMetrics().width;
  }

  getControlMenuHeight(): number {
    return this.getControlMenuMetrics().height;
  }

  getVisibleControlMenuItems(): string[] {
    return remoteControlCategoryItems(this.controlMenu, this.controlToolbarOrder).filter((item: string) => {
      if (item === 'virtualMouse' || item === 'orientation') return this.isHandheldDevice();
      if (item === 'mobileActions') return this.isPeerAndroid;
      if (item === 'pan' || item === 'edgePan') return this.canPanViewport();
      if (item === 'splitKeyboard') return this.canUseManualSplitKeyboard() && this.remoteSplitInputMode !== 'hover';
      if (item === 'privacy') return !this.isPeerAndroid;
      return true;
    });
  }

  getControlMenuViewportHeight(): number {
    if (this.foldHoverTop > 0) return this.foldHoverTop;
    const height = this.pageHeight > 0 ? this.pageHeight : 640;
    if (this.showKeyboardPanel && this.controlMenuKeyboardInset > 0 && this.keyboardLayoutHeight > 0) {
      return Math.min(height, Math.max(1, this.keyboardLayoutHeight - this.controlMenuKeyboardInset));
    }
    return height;
  }

  getControlMenuMetrics(): RemoteMenuMetrics {
    const desktopView = this.controlMenu === 'view' && this.isPcDevice();
    const items = this.getVisibleControlMenuItems().length +
      (this.controlMenu === 'more' || this.controlMenu === 'input' ? 2 : desktopView ? 1 : 0);
    return compactControlMenuMetrics(this.controlMenu, this.pageWidth, this.getControlMenuViewportHeight(),
      this.uiFontScale, this.displayCount, items, this.isHandheldDevice(), desktopView, this.desktopViewMode === 'custom',
      this.getControlMenuLabelWidth());
  }

  getControlMenuLabelWidth(): number {
    if (this.controlMenu !== 'view' && this.controlMenu !== 'more') return 0;
    const items = this.getVisibleControlMenuItems();
    const labels = remoteControlMenuWidthLabels(this.controlMenu, items, this.controlMenu === 'view' && this.isPcDevice());
    if (this.controlMenu === 'more' && items.includes('chat')) labels.push(this.chatToolbarLabel());
    let density = 1;
    try { density = this.getUIContext().vp2px(1); } catch (_error) { }
    const key = `${this.controlMenu}|${this.uiLanguage}|${this.uiFontScale}|${density}|${this.pageWidth}|${this.pageHeight}|${labels.join('|')}`;
    if (key === this.controlMenuLabelMeasureKey) return this.controlMenuLabelMeasuredWidth;
    let width = 0;
    try {
      const context = this.getUIContext();
      const measure = context.getMeasureUtils();
      for (const label of labels) {
        const text = translate(label, this.uiLanguage);
        const measured = context.px2vp(measure.measureText({ textContent: text, fontSize: '13fp', fontWeight: 600 }));
        width = Math.max(width, Number.isFinite(measured) && measured > 0 ? measured :
          estimateControlMenuTextWidth(text, this.uiFontScale));
      }
    } catch (_error) {
      for (const label of labels) width = Math.max(width,
        estimateControlMenuTextWidth(translate(label, this.uiLanguage), this.uiFontScale));
    }
    // Plain fields avoid a state/relayout loop; refresh on language, font, density,
    // window geometry or visible/dynamic labels instead of measuring each frame.
    this.controlMenuLabelMeasureKey = key;
    this.controlMenuLabelMeasuredWidth = Math.ceil(width);
    return this.controlMenuLabelMeasuredWidth;
  }

  getControlMenuRowWidth(): number {
    return this.getControlMenuMetrics().contentWidth;
  }

  getControlActionWidth(base: number): number {
    return this.controlMenu ? this.getControlMenuRowWidth() : this.adaptiveToolbarButtonWidth(base);
  }

  getControlActionHeight(): number {
    return this.controlMenu ? this.getControlMenuMetrics().rowHeight : this.getRemoteToolbarButtonHeight();
  }

  getControlActionPadding(): number {
    return this.controlMenu ? this.getControlMenuMetrics().actionPadding : 2;
  }

  recordControlMenuAnchor(category: string, area: Area): void {
    const x = Number(area.globalPosition.x), y = Number(area.globalPosition.y);
    const width = Number(area.width), height = Number(area.height);
    if (![x, y, width, height].every((value: number) => Number.isFinite(value)) || width <= 0 || height <= 0) return;
    const previous = this.controlMenuAnchors.find((entry: RemoteMenuAnchor) => entry.category === category);
    if (previous && Math.abs(previous.x - x) < 0.5 && Math.abs(previous.y - y) < 0.5 &&
      Math.abs(previous.width - width) < 0.5 && Math.abs(previous.height - height) < 0.5) return;
    const next: RemoteMenuAnchor = { category, x, y, width, height };
    this.controlMenuAnchors = this.controlMenuAnchors.filter((entry: RemoteMenuAnchor) => entry.category !== category)
      .concat([next]);
  }

  getControlMenuAnchor(): RemoteMenuAnchor {
    const anchor = this.controlMenuAnchors.find((entry: RemoteMenuAnchor) => entry.category ===
      (this.controlMenu === 'orientation' ? 'view' : this.controlMenu));
    if (anchor) return { category: anchor.category, x: anchor.x - this.controlMenuPageOriginX,
      y: anchor.y - this.controlMenuPageOriginY, width: anchor.width, height: anchor.height };
    return { category: this.controlMenu, x: this.getRemoteToolbarDisplayX(),
      y: this.getRemoteToolbarDisplayY(), width: 48, height: 48 };
  }

  isControlMenuBesideToolbar(): boolean {
    // The unified toolbar is horizontal: menus choose above/below their real
    // button anchor, including after it has been dragged away from its default.
    return false;
  }

  getControlMenuX(): number {
    return placeCompactControlMenu(this.getControlMenuMetrics(), this.getControlMenuAnchor(), this.isControlMenuBesideToolbar()).x;
  }

  getControlMenuY(): number {
    return placeCompactControlMenu(this.getControlMenuMetrics(), this.getControlMenuAnchor(), this.isControlMenuBesideToolbar()).y;
  }

  getGlassMenuState(): RemoteGlassMenuState {
    const state = new RemoteGlassMenuState();
    state.category = this.controlMenu;
    state.items = this.getVisibleControlMenuItems();
    const prototypeKeys: string[] = ['Esc', 'Tab', 'Del', 'Home', 'End', 'PgUp', 'Left', 'Up', 'PgDn',
      'Down', 'Right', 'Enter', 'Ctrl+Alt+Del', 'Ctrl+Shift+Esc', 'Ins', 'Ctrl+Shift+Del', 'Alt+F4'];
    state.keyboardItems = this.keyboardMoreOrder.join('|') === KEYBOARD_MORE_DEFAULT_ORDER.join('|') ? prototypeKeys :
      this.keyboardMoreOrder.includes('Enter') ? this.keyboardMoreOrder.slice() : this.keyboardMoreOrder.concat(['Enter']);
    state.displayCount = this.displayCount; state.currentDisplay = this.currentDisplay;
    const controls = this.remoteDisplayControls;
    state.displayControlsBusy = this.remoteResolutionSwitch !== undefined || this.virtualDisplayRequest !== undefined ||
      controls.resizing || this.displaySwitchRequest !== undefined;
    if (this.controlMenu === 'screens' && !this.fileOnly) {
      state.remoteResolutionLabel = this.hasVideo && this.remoteWidth > 0 && this.remoteHeight > 0 ?
        `${this.remoteWidth} × ${this.remoteHeight}` : '';
      if (controls.display === this.currentDisplay) {
        state.remoteResolutionModes = controls.modes;
        state.remoteActiveMode = controls.activeMode;
        state.resolutionMenuExpanded = this.resolutionMenuExpanded;
      }
      state.canAddVirtualDisplay = controls.virtualAvailable;
      state.addingVirtualDisplay = this.virtualDisplayRequest !== undefined;
      state.changingResolution = this.remoteResolutionSwitch !== undefined;
    }
    state.canExtendDisplay = this.isPcDevice() && this.externalMonitorId >= 0 && this.displayCount > 1;
    state.extendedDisplay = this.extendedRemoteDisplay;
    state.displaySwipe = this.displaySwipeEnabled;
    state.inputMode = this.inputMode; state.virtualMouse = this.showVirtualMouse;
    state.clipboard = this.clipboardSyncEnabled; state.pan = this.isPanMode; state.edgePan = this.edgeAutoPanEnabled;
    state.offerClipboardPermission = this.pcClipboardPermission === 'needs_grant';
    state.fileClipboardSupported = this.fileClipboardStatus.supported;
    state.fileClipboardEnabled = this.fileClipboardStatus.enabled;
    state.fileClipboardOffer = this.fileClipboardStatus.remoteOffer;
    state.fileClipboardPhase = this.fileClipboardStatus.phase;
    state.fileClipboardPercent = this.fileClipboardStatus.total > 0 ? Math.min(100, Math.floor(
      this.fileClipboardStatus.received * 100 / this.fileClipboardStatus.total)) : 0;
    state.splitKeyboard = this.manualSplitKeyboardEnabled && this.remoteSplitInputMode !== 'hover';
    state.zoom = this.isPcDevice() ? this.getDesktopDisplayedPercent() : Math.round(this.zoomScale * 100);
    state.fullscreen = this.isFullScreen;
    state.pip = this.pipPhase === 'active'; state.recording = this.recordingActive;
    state.privacy = this.privacyModeState === 2; state.privacyPending = this.privacyModeState === 1;
    state.monitor = this.showQualityMonitor; state.transferBusy = this.transferActive || this.uploadStaging;
    state.gameMode = this.gameModeEnabled;
    state.highPerformance = this.highPerformanceEnabled;
    state.physicalGamepad = this.physicalGamepadEnabled;
    state.virtualGamepad = this.virtualGamepadEnabled;
    state.canSendCtrlAltDel = this.canSendCtrlAltDel;
    state.modifiers = (this.virtualCtrlSelected ? 1 : 0) | (this.virtualAltSelected ? 2 : 0) |
      (this.virtualShiftSelected ? 4 : 0) | (this.virtualMetaSelected ? 8 : 0);
    state.keyboardTab = this.glassKeyboardTab; state.keyboardOpen = this.showKeyboardPanel;
    state.desktop = this.isPcDevice(); state.desktopViewMode = this.desktopViewMode;
    state.desktopPercent = this.getDesktopDisplayedPercent(); state.desktopCustomPercent = this.desktopCustomPercent;
    state.immersive = this.immersiveWindow;
    state.windowBusy = this.fullscreenTransitioning || this.desktopWindowAdjusting || this.immersiveWindowTransitioning;
    state.followSystem = this.remoteFollowSystemRotation; state.orientation = this.remoteOrientationMode;
    state.projection = this.remoteExternalDisplay;
    state.orientationError = this.orientationMenuError || AppStorage.get<string>('remoteOrientationError') || '';
    return state;
  }

  getGlassMenuMetrics(): RemoteGlassMenuMetrics {
    const state = this.getGlassMenuState();
    const labelWidth = this.getControlMenuLabelWidth();
    const metrics = glassMenuMetrics(state, this.pageWidth, this.getControlMenuViewportHeight(), this.uiFontScale, labelWidth);
    if (state.category !== 'orientation') return metrics;
    const text: string = translate(glassOrientationDescription(state), this.uiLanguage);
    const context = this.getUIContext();
    const key: string = `${text}|${metrics.width}|${this.uiFontScale}|${context.vp2px(1)}`;
    if (key !== this.orientationFooterMeasureKey) {
      let measured: number = metrics.footerHeight;
      try {
        const size = context.getMeasureUtils().measureTextSize({ textContent: text, fontSize: '11fp',
          fontFamily: RemoteGlassStyle.FONT, constraintWidth: context.vp2px(Math.max(1, metrics.width - 24)) });
        const height: number = context.px2vp(Number(size.height));
        if (Number.isFinite(height) && height > 0) measured = Math.ceil(height + 3);
      } catch (_error) {
        // Keep wrapped descriptions visible if native text measurement is unavailable.
        measured = metrics.footerHeight * 3;
      }
      this.orientationFooterMeasureKey = key;
      this.orientationFooterMeasuredHeight = measured;
    }
    return glassMenuMetrics(state, this.pageWidth, this.getControlMenuViewportHeight(), this.uiFontScale,
      labelWidth, this.orientationFooterMeasuredHeight);
  }

  getGlassMenuPlacement(): RemoteGlassMenuPlacement {
    const anchor = this.getControlMenuAnchor();
    return placeGlassMenu(this.getGlassMenuMetrics(), this.pageWidth, this.getControlMenuViewportHeight(),
      anchor.x, anchor.y, anchor.width, anchor.height);
  }

  private openExtendedDisplay(remoteDisplay: number): void {
    if (!this.isPcDevice() || this.externalMonitorId < 0 || !Number.isInteger(remoteDisplay) ||
      remoteDisplay < 0 || remoteDisplay >= this.displayCount || remoteDisplay === this.currentDisplay ||
      this.extendedOpening || this.remoteResolutionSwitch !== undefined) return;
    if (this.extendedRemoteDisplay === remoteDisplay) {
      RustDeskNapi.stopSecondaryDisplay();
      this.extendedRemoteDisplay = -1;
      this.showFileToast('已关闭扩展画面');
      return;
    }
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    if (!context) { this.showFileToast('无法启动扩展窗口'); return; }
    this.extendedOpening = true;
    context.startAbility({ bundleName: context.abilityInfo.bundleName, abilityName: 'ExtendedDisplayAbility',
      parameters: { remoteDisplay: remoteDisplay } }, { displayId: this.externalMonitorId }).then(() => {
      RustDeskNapi.appendDiagnosticLog('multi-display', 'secondary_window_started');
    }).catch((error: BusinessError) => {
      RustDeskNapi.appendDiagnosticLog('multi-display', `secondary_window_failed code=${error.code ?? -1}`);
      this.showFileToast('无法启动扩展窗口，请检查扩展屏连接');
    }).finally(() => { this.extendedOpening = false; });
  }

  handleGlassMenuAction(action: string): void {
    if (!this.remotePageVisible || this.connectionStatus !== ConnectionStatus.CONNECTED ||
      this.controlMenuClosing || !this.controlMenu) return;
    RustDeskNapi.appendDiagnosticLog('remote-ui', `glass_menu_action category=${this.controlMenu} action=${action}`);
    if (this.controlMenu === 'screens') {
      if (action === 'resolutionMenu') {
        this.refreshDisplayControls();
        this.resolutionMenuExpanded = !this.resolutionMenuExpanded;
        return;
      }
      if (action.startsWith('resolution-')) {
        const values = action.substring('resolution-'.length).split('x');
        if (values.length === 2) this.requestDisplayResolution(Number(values[0]), Number(values[1]));
        return;
      }
      if (action === 'addVirtualDisplay') {
        this.confirmVirtualDisplay();
        return;
      }
    }
    if (action.startsWith('extend-')) {
      this.openExtendedDisplay(Number(action.substring('extend-'.length)));
      return;
    }
    if (action.startsWith('tab-')) {
      const tab = action.substring(4);
      if (this.controlMenu === 'keyboard' && ['modifiers', 'function', 'more'].includes(tab)) this.glassKeyboardTab = tab;
      return;
    }
    if (action.startsWith('key-')) { this.sendGlassMenuKey(action.substring(4)); return; }
    if (action.startsWith('display-')) {
      const display = Number(action.substring(8));
      if (Number.isInteger(display) && display >= 0 && display < this.displayCount) {
        this.setControlMenu(''); this.requestDisplaySwitch(display);
      }
      return;
    }
    if (action.startsWith('mode-')) { this.selectInputModeChoice(action.substring(5)); return; }
    if (action.startsWith('view-')) {
      const mode = action.substring(5);
      if (this.isPcDevice() && (mode === 'adaptive' || mode === 'original' || mode === 'custom')) this.selectDesktopViewMode(mode);
      return;
    }
    if (action.startsWith('scale-')) {
      const percent = Number(action.substring(6));
      if (this.isPcDevice() && Number.isFinite(percent)) this.setDesktopCustomPercent(Math.max(25, Math.min(300, percent)));
      return;
    }
    if (action === 'follow-system' || action.startsWith('orientation-')) {
      this.applyGlassOrientationAction(action); return;
    }
    switch (action) {
      case 'displaySwipe': this.setDisplaySwipeEnabled(!this.displaySwipeEnabled); return;
      case 'virtualMouse': this.setVirtualMouseEnabled(!this.showVirtualMouse); return;
      case 'clipboard': this.toggleClipboardSync(); return;
      case 'clipboard-request-access': this.requestPcClipboardPermission(); return;
      case 'clipboard-paste-authorized': this.syncClipboardFromUserPaste(); return;
      case 'clipboard-paste-denied': this.showFileToast('无法读取剪贴板，请检查系统权限后重试'); return;
      case 'file-clipboard-toggle': this.toggleFileClipboard(); return;
      case 'file-clipboard-paste-authorized': this.offerFileFromAuthorizedPasteButton(); return;
      case 'file-clipboard-paste-denied': this.showFileToast('系统未授权读取剪贴板文件'); return;
      case 'file-clipboard-receive': this.receiveFileClipboard(); return;
      case 'file-clipboard-copy': this.copyReceivedFileClipboard(); return;
      case 'file-clipboard-cancel':
        this.clipboardFileAutoPublishSequence = -1;
        RustDeskNapi.fileClipboardCommand(FileClipboardCommand.CANCEL);
        this.refreshFileClipboardStatus();
        return;
      case 'pan': if (this.canPanViewport()) this.setPanMode(!this.isPanMode); return;
      case 'edgePan': if (this.canPanViewport()) this.setEdgeAutoPanEnabled(!this.edgeAutoPanEnabled); return;
      case 'splitKeyboard': this.toggleManualSplitKeyboard(); return;
      case 'monitor': this.showQualityMonitor = !this.showQualityMonitor; return;
      case 'gameMode': this.setGameMode(!this.gameModeEnabled); return;
      case 'highPerformance': this.setHighPerformance(!this.highPerformanceEnabled); return;
      case 'physicalGamepad': this.setGamepadEnabled('physical', !this.physicalGamepadEnabled); return;
      case 'virtualGamepad':
        this.setGamepadEnabled('virtual', !this.virtualGamepadEnabled);
        // The menu suppresses remote input, so close it when enabling the
        // virtual pad instead of leaving the newly enabled controls invisible.
        if (this.virtualGamepadEnabled) this.setControlMenu('');
        return;
      case 'gamepadSettings': this.openGamepadMappingDialog(); return;
      case 'privacy': if (this.privacyModeState !== 1) this.togglePrivacyMode(); return;
      case 'zoomIn': this.adjustZoom(0.25); return;
      case 'zoomOut': this.adjustZoom(-0.25); return;
      case 'zoomReset': this.resetZoomTo100(); return;
      case 'release': this.releaseVirtualModifiers(); return;
      case 'orientation': this.showOrientationMenu(); return;
    }
    this.setControlMenu('');
    switch (action) {
      case 'gestureHelp': this.showGestureHelp = true; break;
      case 'keyboardSettings': this.openKeyboardSettings(); break;
      case 'mouseSettings': this.openMouseSettings(); break;
      case 'mobileActions': if (this.isPeerAndroid) this.setMobileActionsVisible(true); break;
      case 'fullscreen': if (!this.fullscreenTransitioning && !this.immersiveWindowTransitioning && !this.pipSurfaceOwned) {
        if (this.isFullScreen) this.exitFullScreen(); else this.enterFullScreen();
      } break;
      case 'pip': if (this.hasVideo && !this.fullscreenTransitioning && (this.pipPhase === 'idle' || this.pipPhase === 'active')) this.togglePictureInPicture(); break;
      case 'chat': this.openCommunication(); break;
      case 'upload': if (!this.transferActive) this.pickFileForUpload(); break;
      case 'uploadFolder': if (!this.transferActive && !this.uploadStaging) this.pickFolderForUpload(); break;
      case 'download': if (!this.transferActive) this.openRemoteDownloadBrowser(); break;
      case 'recordings': this.recordingDialog.open(); break;
      case 'recording': this.handleGlassRecording(); break;
      case 'sort': this.openToolbarOrderEditor('control', ''); break;
      case 'softKeyboard': this.toggleRemoteKeyboard(); break;
      case 'adjustWindow': this.adjustDesktopWindow(); break;
      case 'immersive': if (!this.fullscreenTransitioning && !this.isFullScreen && !this.pipSurfaceOwned && !this.immersiveWindowTransitioning) this.toggleImmersiveWindow(); break;
    }
  }

  sendGlassMenuKey(key: string): void {
    if (this.controlMenu !== 'keyboard') return;
    switch (key) {
      case 'Ctrl': this.toggleVirtualModifier(VIRTUAL_MODIFIER_CTRL); return;
      case 'Alt': this.toggleVirtualModifier(VIRTUAL_MODIFIER_ALT); return;
      case 'Shift': this.toggleVirtualModifier(VIRTUAL_MODIFIER_SHIFT); return;
      case 'Win/Cmd': this.toggleVirtualModifier(VIRTUAL_MODIFIER_META); return;
      case 'Ctrl+Alt+Del': if (this.canSendCtrlAltDel) this.sendCtrlAltDel(); return;
      case 'Ctrl+Shift+Esc': this.sendPresetShortcut(27, MODIFIER_MASK_CTRL | MODIFIER_MASK_SHIFT, key); return;
      case 'Ctrl+Shift+Del': this.sendPresetShortcut(46, MODIFIER_MASK_CTRL | MODIFIER_MASK_SHIFT, key); return;
      case 'Alt+F4': this.sendPresetShortcut(115, MODIFIER_MASK_ALT, key); return;
    }
    let code = 0;
    switch (key) {
      case 'Esc': code = 27; break; case 'Tab': code = 9; break; case 'Del': code = 46; break;
      case 'Home': code = 36; break; case 'End': code = 35; break; case 'Ins': code = 45; break;
      case 'PgUp': code = 33; break; case 'PgDn': code = 34; break; case 'Enter': code = 13; break;
      case 'Left': code = 37; break; case 'Up': code = 38; break; case 'Right': code = 39; break; case 'Down': code = 40; break;
      default: if (/^F([1-9]|1[0-2])$/.test(key)) code = 111 + Number(key.substring(1)); break;
    }
    if (code > 0) this.sendVirtualControlKey(code, key);
  }

  handleGlassRecording(): void {
    if (this.recordingActive) { SessionRecording.stop(); this.recordingActive = false; this.recordingDialog.open(); return; }
    AlertDialog.show({ title: translate('开始远控录像', this.uiLanguage), message: translate('录像仅包含远端画面，不含音频。期间将请求 VP9 编码；请确认已获得必要授权。最长保存到约 4GB，切换显示器或分辨率后可能自动停止。', this.uiLanguage),
      primaryButton: { value: translate('取消', this.uiLanguage), action: () => {} },
      secondaryButton: { value: translate('开始', this.uiLanguage), action: () => {
        this.recordingActive = SessionRecording.begin(getContext(this) as common.UIAbilityContext);
        if (!this.recordingActive) this.showFileToast('无法开始录像，请检查连接和可用空间');
      } } });
  }

  @Builder
  buildControlMenuOverlay() {
    Stack({ alignContent: Alignment.TopStart }) {
      // Modal scrim consumes the dismiss tap instead of passing it to the peer.
      Column().width('100%').height('100%').backgroundColor(Color.Transparent)
        .opacity(this.controlMenuProgress)
        .onClick(() => { this.setControlMenu(''); })
        .onHover((hovered: boolean) => { this.handleNonRemoteHover(hovered); })
      Column() {
        ForEach([this.controlMenu], (category: string) => {
          RemoteGlassMenu({ state: this.getGlassMenuState(), metrics: this.getGlassMenuMetrics(),
            dark: this.isDarkMode, language: this.uiLanguage,
            onAction: (action: string) => { if (this.controlMenu === category) this.handleGlassMenuAction(action); },
            onOrderEdit: (key: string) => { if (this.controlMenu === category) this.openToolbarOrderEditor(
              key.startsWith('key-') ? 'keyboardMore' : 'control', key.replace('key-', '')); } })
        }, (category: string) => `glass-menu-${category}`)
      }.id('remoteGlassMenu')
      .width(this.getGlassMenuMetrics().width).height(this.getGlassMenuMetrics().height).padding(12)
      .backgroundColor(this.isDarkMode ? RemoteGlassStyle.SURFACE_DARK : RemoteGlassStyle.SURFACE)
      .backgroundBlurStyle(BlurStyle.COMPONENT_ULTRA_THIN, { colorMode: this.isDarkMode ? ThemeColorMode.DARK :
        ThemeColorMode.LIGHT, adaptiveColor: AdaptiveColor.DEFAULT, scale: 0.35 })
      .border({ width: 1, color: this.isDarkMode ? RemoteGlassStyle.BORDER_DARK : RemoteGlassStyle.BORDER }).borderRadius(12)
      .shadow({ radius: 20, color: '#33000000', offsetX: 0, offsetY: 6 })
      .position({ x: this.getGlassMenuPlacement().x, y: this.getGlassMenuPlacement().y })
      .opacity(this.controlMenuProgress)
      .scale({ x: 0.97 + 0.03 * this.controlMenuProgress, y: 0.97 + 0.03 * this.controlMenuProgress })
      .enabled(!this.controlMenuClosing)
      .onHover((hovered: boolean) => { this.handleNonRemoteHover(hovered); })
      if (this.getGlassMenuPlacement().arrowVisible) {
        Polygon().width(16).height(9).points(this.getGlassMenuPlacement().arrowAbove ? [[0, 9], [8, 0], [16, 9]] :
          [[0, 0], [8, 9], [16, 0]])
          .fill(this.isDarkMode ? RemoteGlassStyle.SURFACE_DARK : RemoteGlassStyle.SURFACE)
          .position({ x: this.getGlassMenuPlacement().x + this.getGlassMenuPlacement().arrowX - 8,
            y: this.getGlassMenuPlacement().arrowAbove ? this.getGlassMenuPlacement().y - 8 :
              this.getGlassMenuPlacement().y + this.getGlassMenuMetrics().height - 1 })
          .opacity(this.controlMenuProgress).hitTestBehavior(HitTestMode.None)
      }
    }.width('100%').height('100%').zIndex(68)
  }

  @Builder
  buildCompactDisplayMenu() {
    Scroll() {
      Row({ space: 6 }) {
        ForEach(this.makeDisplayIndexes(), (display: number) => {
          Button(translate(`屏${display + 1}`, this.uiLanguage))
            .width(this.getControlMenuMetrics().displayWidth).constraintSize({ minHeight: this.getControlMenuMetrics().rowHeight })
            .fontSize(12)
            .fontWeight(display === this.currentDisplay ? 600 : 500)
            .fontColor(display === this.currentDisplay ? this.controlSelectedTextColor() : this.primaryTextColor())
            .backgroundColor(display === this.currentDisplay ? this.controlSelectedBackgroundColor() : Color.Transparent)
            .borderRadius(8).focusable(false)
            .accessibilityText(translate(`屏幕 ${display + 1}`, this.uiLanguage))
            .gesture(LongPressGesture({ repeat: false, duration: 550 }).onAction(() => {
              this.openToolbarOrderEditor('control', 'displays');
            }))
            .onClick(() => { this.setControlMenu(''); this.requestDisplaySwitch(display); })
            .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
        }, (display: number) => `compact-display-${display}`)
      }
    }.width('100%').height(this.getControlMenuMetrics().bodyHeight)
      .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
  }

  @Builder
  buildDesktopViewOptions() {
    Column({ space: 2 }) {
      this.buildToolbarButton('适应窗口', 80, this.desktopViewMode === 'adaptive', false, true,
        () => { this.selectDesktopViewMode('adaptive'); })
      this.buildToolbarButton('原始比例', 80, this.desktopViewMode === 'original', false, true,
        () => { this.selectDesktopViewMode('original'); })
      this.buildToolbarButton('自定义', 80, this.desktopViewMode === 'custom', false, true,
        () => { this.selectDesktopViewMode('custom'); })
      Row() {
        Text(translate('显示比例', this.uiLanguage)).fontSize(12).fontColor(this.secondaryTextColor()).layoutWeight(1)
        Text(`${this.getDesktopDisplayedPercent()}%`).fontSize(12).fontColor(this.primaryTextColor())
      }.width('100%').height(this.getControlActionHeight()).padding({ left: 12, right: 12 })
      if (this.desktopViewMode === 'custom') {
        Slider({ value: this.desktopCustomPercent, min: 25, max: 300, step: 5 })
          .width('100%').height(this.getControlActionHeight())
          .onChange((value: number) => { this.setDesktopCustomPercent(value); })
      }
      this.buildToolbarButton(this.desktopWindowAdjusting ? '调整中…' : '调整窗口', 120, false, false,
        !this.isFullScreen && !this.fullscreenTransitioning && !this.immersiveWindowTransitioning &&
        !this.desktopWindowAdjusting && !this.pipSurfaceOwned,
        () => { this.adjustDesktopWindow(); })
      Text(translate('按远端比例调整窗口，不拉伸画面', this.uiLanguage))
        .fontSize(11).minFontSize(10).maxFontSize(11).fontColor(this.secondaryTextColor()).maxLines(2)
        .height(this.getControlActionHeight()).width('100%').padding({ left: 12, right: 12 })
        .heightAdaptivePolicy(TextHeightAdaptivePolicy.MAX_LINES_FIRST)
      Divider().height(1).color(this.themeBorderColor())
    }.width('100%')
  }

  @Builder
  buildControlToolbarItem(item: string, vertical: boolean) {
    if (item === 'displays' && this.displayCount > 1) {
      ForEach(this.makeDisplayIndexes(), (display: number) => {
        Button(translate(`屏${display + 1}`, this.uiLanguage))
          .width(this.adaptiveToolbarButtonWidth(vertical ? 80 : 44))
          .constraintSize({ minHeight: this.getRemoteToolbarButtonHeight() })
          .padding({ left: 2, right: 2 })
          .fontSize(12)
          .fontWeight(display === this.currentDisplay ? RustDeskTheme.FONT_WEIGHT_SEMI_BOLD : 500)
          .fontColor(display === this.currentDisplay ?
            this.controlSelectedTextColor() : this.primaryTextColor())
          .backgroundColor(display === this.currentDisplay ?
            this.controlSelectedBackgroundColor() : this.mutedSurfaceColor())
          .border({ width: 1, color: display === this.currentDisplay ?
            this.controlSelectedBorderColor() : this.themeBorderColor() })
          .borderRadius(8)
          .margin({ right: 8, bottom: 8 })
          .gesture(LongPressGesture({ repeat: false, duration: 550 }).onAction(() => {
            this.openToolbarOrderEditor('control', 'displays');
          }))
          .onClick(() => { this.setControlMenu(''); this.requestDisplaySwitch(display); })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
      }, (display: number) => `${display}-${this.currentDisplay}`)
    } else if (item === 'input') {
      this.buildInputModeButton(vertical ? 80 : 56, vertical, item)
    } else if (item === 'virtualMouse' && this.isHandheldDevice()) {
      this.buildToolbarButton(this.showVirtualMouse ? '关闭虚拟鼠标' : '虚拟鼠标', vertical ? 80 : 82,
        this.showVirtualMouse, false, true, () => {
          this.setVirtualMouseEnabled(!this.showVirtualMouse);
        }, item)
    } else if (item === 'edgePan' && this.canPanViewport()) {
      this.buildEdgeAutoPanButton(vertical ? 80 : 78, item)
    } else if (item === 'keyboard') {
      this.buildToolbarButton('键盘', vertical ? 80 : 56, this.showKeyboardPanel, false, true, () => {
        this.toggleRemoteKeyboard();
      }, item)
    } else if (item === 'mobileActions' && this.isPeerAndroid) {
      this.buildToolbarButton('手机操作', vertical ? 80 : 76, this.showMobileActions, false, true, () => {
        this.setMobileActionsVisible(true);
      }, item)
    } else if (item === 'gestureHelp') {
      this.buildToolbarButton(vertical ? '手势说明' : '手势', vertical ? 80 : 54, false, false, true, () => {
        this.showGestureHelp = true;
      }, item)
    } else if (item === 'pan' && this.canPanViewport()) {
      this.buildToolbarButton(this.isPanMode ? '结束移动' : '移动画面', vertical ? 80 : 78,
        this.isPanMode, false, true, () => { this.setPanMode(!this.isPanMode); }, item)
    } else if (item === 'chat') {
      this.buildToolbarButton(this.chatToolbarLabel(), vertical ? 80 : 76,
        this.communicationCallActive, false, true, () => { this.openCommunication(); }, item)
    } else if (item === 'upload') {
      this.buildToolbarButton('发送文件', vertical ? 80 : 82, false, false, !this.transferActive, () => {
        this.pickFileForUpload();
      }, item)
    } else if (item === 'download') {
      this.buildToolbarButton('取回文件', vertical ? 80 : 82, false, false, !this.transferActive, () => {
        this.openRemoteDownloadBrowser();
      }, item)
    } else if (item === 'uploadFolder') {
      this.buildToolbarButton('发送文件夹', 92, false, false, !this.transferActive && !this.uploadStaging,
        () => { this.pickFolderForUpload(); }, item)
    } else if (item === 'recording') {
      this.buildToolbarButton(this.recordingActive ? '停止录像' : '录像', 80, this.recordingActive, false, true, () => {
        if (this.recordingActive) { SessionRecording.stop(); this.recordingActive = false; this.recordingDialog.open(); }
        else AlertDialog.show({ title: translate('开始远控录像', this.uiLanguage), message: translate('录像仅包含远端画面，不含音频。期间将请求 VP9 编码；请确认已获得必要授权。最长保存到约 4GB，切换显示器或分辨率后可能自动停止。', this.uiLanguage),
          primaryButton: { value: translate('取消', this.uiLanguage), action: () => {} }, secondaryButton: { value: translate('开始', this.uiLanguage), action: () => {
            this.recordingActive = SessionRecording.begin(getContext(this) as common.UIAbilityContext);
            if (!this.recordingActive) this.showFileToast('无法开始录像，请检查连接和可用空间');
          } } });
      }, item)
    } else if (item === 'recordings') {
      this.buildToolbarButton('录像列表', 80, false, false, true, () => { this.recordingDialog.open(); }, item)
    } else if (item === 'clipboard') {
      this.buildToolbarButton(this.clipboardSyncEnabled ? '剪贴板开' : '剪贴板关', vertical ? 80 : 82,
        this.clipboardSyncEnabled, false, true, () => { this.toggleClipboardSync(); }, item)
    } else if (item === 'privacy' && !this.isPeerAndroid) {
      this.buildToolbarButton(this.privacyModeState === 2 ? '关闭隐私屏' :
        (this.privacyModeState === 1 ? '隐私屏处理中' : '隐私屏'), vertical ? 80 : 96,
        this.privacyModeState === 2, false, this.privacyModeState !== 1, () => {
          this.togglePrivacyMode();
        }, item)
    } else if (item === 'splitKeyboard' && this.canUseManualSplitKeyboard() && this.remoteSplitInputMode !== 'hover') {
      this.buildToolbarButton('上画面下键盘', vertical ? 96 : 107,
        this.manualSplitKeyboardEnabled, false, true, () => { this.toggleManualSplitKeyboard(); }, item)
    } else if (item === 'zoomIn') {
      this.buildToolbarButton('+', vertical ? 80 : 40, false, false, true, () => {
        this.adjustZoom(0.25);
      }, item)
    } else if (item === 'zoomOut') {
      this.buildToolbarButton('-', vertical ? 80 : 40, false, false, true, () => {
        this.adjustZoom(-0.25);
      }, item)
    } else if (item === 'fullscreen') {
      this.buildFullscreenButton(vertical ? 80 : 68, item)
    } else if (item === 'pip') {
      this.buildToolbarButton(this.pipPhase === 'active' ? '关闭小窗' :
        this.pipPhase === 'idle' ? '画中画' : '切换中…', vertical ? 80 : 88,
        this.pipSurfaceOwned, false,
        this.hasVideo && !this.fullscreenTransitioning && (this.pipPhase === 'idle' || this.pipPhase === 'active'),
        () => { this.togglePictureInPicture(); }, item)
    } else if (item === 'orientation' && this.isHandheldDevice()) {
      this.buildToolbarButton(this.orientationModeLabel(), 88,
        this.remoteOrientationMode !== RemoteOrientationMode.SYSTEM, false, true, () => {
          this.showOrientationMenu();
        }, item)
    } else if (item === 'disconnect') {
      this.buildToolbarButton('断开', vertical ? 80 : 64, false, true, true, () => {
        this.requestDisconnect();
      }, item)
    }
  }

  openToolbarOrderEditor(kind: string, _item: string): void {
    if (this.controlMenu) this.setControlMenu('');
    this.toolbarOrderEditorKind = kind;
    this.showToolbarOrderEditor = true;
  }

  chatToolbarLabel(): string {
    if (this.communicationUnread > 0) return `聊天 ${this.communicationUnread}`;
    return this.communicationCallActive ? '通话中' : '聊天';
  }

  openCommunication(): void {
    if (this.clipboardShortcutActive) this.cancelClipboardShortcut();
    this.closeRemoteKeyboard();
    this.releaseHeldMouseButtons('open_chat');
    this.releaseVirtualMouseButtons();
    this.stopEdgeAutoPan();
    ConnectionService.releaseModifiers();
    this.showCommunicationPanel = true;
    this.setSystemPointerHidden(false);
    this.applyKeyboardResizeMode();
  }

  closeCommunication(): void {
    RustDeskNapi.takeNativeInputEvents();
    this.showCommunicationPanel = false;
    this.restoreKeyboardAvoidMode();
    this.requestRemoteInputFocus();
  }

  toolbarOrderLabel(item: string): string {
    switch (item) {
      case 'displays': return '屏幕切换';
      case 'input': return '鼠标 / 触摸模式';
      case 'virtualMouse': return '虚拟鼠标';
      case 'gameMode': return '游戏模式';
      case 'highPerformance': return '高性能优先';
      case 'physicalGamepad': return '实体手柄映射';
      case 'virtualGamepad': return '虚拟手柄';
      case 'edgePan': return '边缘跟随';
      case 'keyboard': return '键盘';
      case 'mobileActions': return '手机操作';
      case 'gestureHelp': return '手势说明';
      case 'pan': return '移动画面';
      case 'splitKeyboard': return '上画面下键盘';
      case 'chat': return '聊天与语音';
      case 'upload': return '发送文件';
      case 'download': return '取回文件';
      case 'clipboard': return '剪贴板';
      case 'privacy': return '隐私屏';
      case 'recording': return '开始 / 停止录像';
      case 'uploadFolder': return '发送整个文件夹';
      case 'recordings': return '录像列表';
      case 'zoomIn': return '放大';
      case 'zoomOut': return '缩小';
      case 'fullscreen': return '全屏';
      case 'pip': return '画中画';
      case 'orientation': return '屏幕方向';
      case 'disconnect': return '断开';
      case 'ctrl': return 'Ctrl';
      case 'alt': return 'Alt';
      case 'shift': return 'Shift';
      case 'meta': return 'Win / Cmd';
      case 'function': return 'Fn 功能键';
      case 'more': return '更多按键';
      case 'release': return '释放修饰键';
      case 'Left': return '← 向左';
      case 'Up': return '↑ 向上';
      case 'Down': return '↓ 向下';
      case 'Right': return '→ 向右';
      default: return item;
    }
  }

  moveToolbarOrderItem(kind: string, index: number, target: number): void {
    const source: string[] = kind === 'keyboardMore' ? this.keyboardMoreOrder :
      (kind === 'keyboard' ? this.keyboardToolbarOrder : this.controlToolbarOrder);
    if (!Number.isInteger(index) || !Number.isInteger(target) || index === target ||
      index < 0 || index >= source.length || target < 0 || target >= source.length) return;
    const updated: string[] = source.slice();
    const item: string = updated[index];
    updated.splice(index, 1);
    updated.splice(target, 0, item);
    if (kind === 'keyboardMore') this.keyboardMoreOrder = updated;
    else if (kind === 'keyboard') this.keyboardToolbarOrder = updated;
    else this.controlToolbarOrder = updated;
    this.saveToolbarOrder(kind);
  }

  resetToolbarOrder(kind: string): void {
    if (kind === 'keyboardMore') {
      this.keyboardMoreOrder = KEYBOARD_MORE_DEFAULT_ORDER.slice();
    } else if (kind === 'keyboard') {
      this.keyboardToolbarOrder = KEYBOARD_TOOLBAR_DEFAULT_ORDER.slice();
    } else {
      this.controlToolbarOrder = CONTROL_TOOLBAR_DEFAULT_ORDER.slice();
    }
    this.saveToolbarOrder(kind);
  }

  @Builder
  buildToolbarOrderEditorOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column({ space: 12 }) {
        Row() {
          Column({ space: 2 }) {
            Text(translate(this.toolbarOrderEditorKind === 'keyboardMore' ? '调整“更多”按键顺序' :
              (this.toolbarOrderEditorKind === 'keyboard' ? '调整“键”按钮顺序' : '调整“控”按钮顺序'), this.uiLanguage))
              .fontSize(20)
              .fontWeight(RustDeskTheme.FONT_WEIGHT_BOLD)
              .fontColor(this.primaryTextColor())
            Text(translate('长按条目上下拖动，松手自动保存顺序', this.uiLanguage))
              .fontSize(11)
              .fontColor(this.secondaryTextColor())
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          Button(translate('完成', this.uiLanguage))
            .constraintSize({ minHeight: 34 })
            .fontSize(13)
            .fontColor(Color.White)
            .backgroundColor(RustDeskTheme.ACCENT)
            .borderRadius(8)
            .onClick(() => { this.showToolbarOrderEditor = false; })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
        }
        .width('100%')

        List({ space: 6 }) {
            ForEach(this.toolbarOrderEditorKind === 'keyboardMore' ? this.keyboardMoreOrder :
              (this.toolbarOrderEditorKind === 'keyboard' ? this.keyboardToolbarOrder : this.controlToolbarOrder),
              (item: string, index: number) => {
              ListItem() {
              Row({ space: 8 }) {
                Text(translate(`${index + 1}`, this.uiLanguage))
                  .width(28)
                  .fontSize(12)
                  .fontColor(this.secondaryTextColor())
                  .textAlign(TextAlign.Center)
                Text(translate(this.toolbarOrderLabel(item), this.uiLanguage))
                  .layoutWeight(1)
                  .fontSize(14)
                  .fontColor(this.primaryTextColor())
                Column({ space: 4 }) {
                  Blank().width(16).height(1.5).backgroundColor(this.secondaryTextColor()).borderRadius(1)
                  Blank().width(16).height(1.5).backgroundColor(this.secondaryTextColor()).borderRadius(1)
                  Blank().width(16).height(1.5).backgroundColor(this.secondaryTextColor()).borderRadius(1)
                }
                .width(36)
                .height(42)
                .justifyContent(FlexAlign.Center)
                .opacity(0.65)
                .hitTestBehavior(HitTestMode.None)
              }
              .width('100%')
              .height(48)
              .padding({ left: 6, right: 8 })
              .backgroundColor(this.mutedSurfaceColor())
              .borderRadius(12)
              }
              .accessibilityText(`${this.toolbarOrderLabel(item)}，长按拖动调整顺序`)
            }, (item: string) => `order-${this.toolbarOrderEditorKind}-${item}`)
            .onMove((from: number, to: number) => {
              this.moveToolbarOrderItem(this.toolbarOrderEditorKind, from, to);
            })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)

        Button(translate('恢复默认排序', this.uiLanguage))
          .width('100%')
          .constraintSize({ minHeight: 38 })
          .fontSize(13)
          .fontColor(RustDeskTheme.ACCENT)
          .backgroundColor(this.isDarkMode ? RustDeskTheme.ACCENT_SOFT_DARK : RustDeskTheme.ACCENT_SOFT)
          .borderRadius(8)
          .onClick(() => { this.resetToolbarOrder(this.toolbarOrderEditorKind); })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
      }
      .width(this.isHandheldLandscape() ? 420 : '88%')
      .height(this.isHandheldLandscape() ? '86%' : '72%')
      .padding(16)
      .backgroundColor(this.panelColor())
      .border({ width: 1, color: this.themeBorderColor() })
      .borderRadius(16)
      .shadow({ radius: 24, color: '#66000000', offsetX: 0, offsetY: 8 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#66000000')
    .zIndex(95)
  }

  @Builder
  buildFloatingToolbar() {
    Stack({ alignContent: Alignment.TopStart }) {
    if (this.remoteToolbarCollapsed) {
      Button() {
        if (this.remoteToolbarDockEdge === 'left' || this.remoteToolbarDockEdge === 'right') {
          // The painted tab and its hit target share the same narrow bounds;
          // no larger transparent button may intercept the remote desktop.
          Stack({ alignContent: this.remoteToolbarDockEdge === 'left' ? Alignment.Start : Alignment.End }) {
            Row() {}
              .width('100%')
              .height('100%')
              .backgroundColor('#B3A6A8AC')
              .borderRadius({
                topLeft: this.remoteToolbarDockEdge === 'left' ? 0 : 10,
                bottomLeft: this.remoteToolbarDockEdge === 'left' ? 0 : 10,
                topRight: this.remoteToolbarDockEdge === 'right' ? 0 : 10,
                bottomRight: this.remoteToolbarDockEdge === 'right' ? 0 : 10
              })
              .hitTestBehavior(HitTestMode.None)
          }
          .width('100%')
          .height('100%')
          .hitTestBehavior(HitTestMode.None)
        } else {
          Image($r('app.media.remote_control_launcher'))
            .width(FLOATING_LAUNCHER_ICON_SIZE).height(FLOATING_LAUNCHER_ICON_SIZE)
            .fillColor(this.isDarkMode ? RustDeskTheme.CONTROL_ICON_DARK : RustDeskTheme.CONTROL_ICON)
            .hitTestBehavior(HitTestMode.None)
        }
      }
      .width('100%')
      .height(this.getRemoteToolbarCurrentHeight())
      .padding(0)
      .backgroundColor(Color.Transparent)
      .stateEffect(this.remoteToolbarDockEdge.length === 0)
      .hoverEffect(this.remoteToolbarDockEdge.length > 0 ? HoverEffect.None : HoverEffect.Auto)
      .borderRadius(16)
      .accessibilityText(translate('控', this.uiLanguage))
      .transition(this.floatingPanelTransition())
      .focusable(false)
      .gesture(
        PanGesture({ fingers: 1, direction: PanDirection.All, distance: 4 })
          .onActionStart(() => {
            this.beginRemoteToolbarDrag();
          })
          .onActionUpdate((event: GestureEvent) => {
            this.updateRemoteToolbarDrag(event.offsetX, event.offsetY);
          })
          .onActionEnd(() => { this.finishRemoteToolbarDrag(); })
          .onActionCancel(() => { this.cancelRemoteToolbarDrag(); })
      )
      .onClick(() => {
        this.onRemoteToolbarHandleClick();
      })
      .onHover((isHovering: boolean) => {
        this.handleRemoteToolbarHover(isHovering);
      })
        .attributeModifier(new ButtonShapeModifier(this.remoteToolbarDockEdge.length > 0 ? false : this.roundedRectButtons,
          this.remoteToolbarDockEdge.length > 0 ? 0 : 16,
          this.remoteToolbarDockEdge.length > 0 ? ButtonType.Normal : ButtonType.Capsule))
    } else {
        Row({ space: 4 }) {
          this.buildFloatingDragHandle(false)
          Scroll() {
            Row({ space: 3 }) {
              this.buildUnifiedControlItems(false)
            }
            .height(this.getRemoteToolbarButtonHeight() + 8)
            .alignItems(VerticalAlign.Center)
          }
          .layoutWeight(1)
          .height(this.getRemoteToolbarButtonHeight() + 8)
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          if (this.isPcDevice()) {
            Button({ type: ButtonType.Normal }) {
              Text(translate(this.pcToolbarPinned ? '已固定' : '自动收起', this.uiLanguage))
                .fontSize(10).minFontSize(8).maxFontSize(10).maxLines(2)
                .heightAdaptivePolicy(TextHeightAdaptivePolicy.MIN_FONT_SIZE_FIRST)
                .fontColor(this.pcToolbarPinned ? this.controlSelectedTextColor() : this.primaryTextColor())
            }
              .id('remoteToolbarPinButton')
              .width(this.adaptiveToolbarButtonWidth(64)).height(this.getRemoteToolbarButtonHeight() + 8)
              .padding(2).focusable(false).borderRadius(8)
              .backgroundColor(this.pcToolbarPinned ? this.controlSelectedBackgroundColor() : Color.Transparent)
              .onClick(() => { this.togglePcToolbarPinned(); })
          }
          this.buildFloatingCollapseButton(false)
        }
        .width(this.getRemoteToolbarWidth())
        .height(this.getRemoteToolbarHeight())
        .padding(7)
        .transition(this.floatingPanelTransition())
        .onHover((isHovering: boolean) => {
          this.handleRemoteToolbarHover(isHovering);
        })
    }
    }
    .width(this.getRemoteToolbarCurrentWidth())
    .height(this.getRemoteToolbarCurrentHeight())
    .backgroundColor(this.remoteToolbarCollapsed && this.remoteToolbarDockEdge.length > 0 ? Color.Transparent :
      (this.remoteToolbarCollapsed ? this.floatingLauncherBackgroundColor() :
        (this.isDarkMode ? '#A61B2638' : '#A6FFFFFF')))
    .border({ width: this.remoteToolbarCollapsed && this.remoteToolbarDockEdge.length > 0 ? 0 : 1,
      color: this.isDarkMode ? '#805C93E6' : '#80518BDD' })
    .borderRadius({
      topLeft: this.remoteToolbarCollapsed && this.remoteToolbarDockEdge === 'left' ? 0 : 16,
      bottomLeft: this.remoteToolbarCollapsed && this.remoteToolbarDockEdge === 'left' ? 0 : 16,
      topRight: this.remoteToolbarCollapsed && this.remoteToolbarDockEdge === 'right' ? 0 : 16,
      bottomRight: this.remoteToolbarCollapsed && this.remoteToolbarDockEdge === 'right' ? 0 : 16
    })
    .clip(true)
    .shadow({ radius: this.remoteToolbarCollapsed ? (this.remoteToolbarDockEdge.length > 0 ? 0 : 10) : 12,
      color: '#26000000', offsetX: 0, offsetY: this.remoteToolbarCollapsed ? 3 : 4 })
    .hoverEffect(this.remoteToolbarCollapsed && this.remoteToolbarDockEdge.length > 0 ? HoverEffect.None : HoverEffect.Auto)
    .hitTestBehavior(this.remoteToolbarCollapsed && this.remoteToolbarDockEdge.length > 0 ?
      HitTestMode.None : HitTestMode.Default)
    .position({ x: this.getRemoteToolbarDisplayX(), y: this.getRemoteToolbarDisplayY() })
    .zIndex(60)
  }

  @Builder
  buildFullscreenButton(buttonWidth: number, orderKey: string = '') {
    // Read state in the Button observer, not through @Builder value parameters.
    Button({ type: ButtonType.Normal }) {
      Text(translate(this.fullscreenTransitioning ? '切换中…' : (this.isFullScreen ? '退出全屏' : '全屏'), this.uiLanguage))
        .width('100%').fontSize(13).wordBreak(WordBreak.BREAK_ALL)
        .heightAdaptivePolicy(TextHeightAdaptivePolicy.MAX_LINES_FIRST)
        .textAlign(this.controlMenu ? TextAlign.Start : TextAlign.Center)
        .fontColor(this.isFullScreen ? this.controlSelectedTextColor() : this.primaryTextColor())
    }
      .width(this.getControlActionWidth(buttonWidth))
      .constraintSize({ minHeight: this.getControlActionHeight() })
      .padding({ left: this.getControlActionPadding(), right: this.getControlActionPadding() })
      .fontSize(12)
      .fontWeight(this.isFullScreen ? RustDeskTheme.FONT_WEIGHT_SEMI_BOLD : 500)
      .fontColor(this.isFullScreen ? this.controlSelectedTextColor() : this.primaryTextColor())
      .backgroundColor(this.isFullScreen ? this.controlSelectedBackgroundColor() :
        (this.controlMenu ? Color.Transparent : this.mutedSurfaceColor()))
      .border({ width: this.controlMenu && !this.isFullScreen ? 0 : 1,
        color: this.isFullScreen ? this.controlSelectedBorderColor() : this.themeBorderColor() })
      .borderRadius(8)
      .enabled(!this.fullscreenTransitioning && !this.immersiveWindowTransitioning && !this.pipSurfaceOwned)
      .opacity(this.fullscreenTransitioning ? 0.6 : 1)
      .gesture(LongPressGesture({ repeat: false, duration: 550 }).onAction(() => {
        if (orderKey.length > 0) this.openToolbarOrderEditor('control', orderKey);
      }))
      .onClick(() => {
        if (this.controlMenu.length > 0) this.setControlMenu('');
        if (this.isFullScreen) this.exitFullScreen(); else this.enterFullScreen();
      })
      .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
  }

  @Builder
  buildToolbarButton(label: string, buttonWidth: number, selected: boolean, danger: boolean,
    enabled: boolean, onClick: () => void, orderKey: string = '') {
    Button({ type: ButtonType.Normal }) {
      Text(translate(label, this.uiLanguage)).width('100%')
        .fontSize(this.controlMenu ? 13 : (label === '+' || label === '-' ? 18 : 12))
        .wordBreak(WordBreak.BREAK_ALL).heightAdaptivePolicy(TextHeightAdaptivePolicy.MAX_LINES_FIRST)
        .textAlign(this.controlMenu ? TextAlign.Start : TextAlign.Center)
        .fontWeight(selected ? 600 : 500)
        .fontColor(danger ? RustDeskTheme.ERROR : (selected ? this.controlSelectedTextColor() : this.primaryTextColor()))
    }
      .width(this.getControlActionWidth(buttonWidth))
      .constraintSize({ minHeight: this.getControlActionHeight() })
      .padding({ left: this.getControlActionPadding(), right: this.getControlActionPadding() })
      .fontSize(label === '+' || label === '-' ? 18 : (buttonWidth <= 40 ? 11 : 12))
      .fontWeight(selected ? RustDeskTheme.FONT_WEIGHT_SEMI_BOLD : 500)
      .fontColor(danger ? RustDeskTheme.ERROR :
        (selected ? this.controlSelectedTextColor() : this.primaryTextColor()))
      .backgroundColor(danger ? (this.isDarkMode ? RustDeskTheme.DANGER_SOFT_DARK : '#FDECEC') :
        (selected ? this.controlSelectedBackgroundColor() : (this.controlMenu ? Color.Transparent : this.mutedSurfaceColor())))
      .border({
        width: this.controlMenu && !selected && !danger ? 0 : 1,
        color: selected ? this.controlSelectedBorderColor() :
          (danger ? (this.isDarkMode ? '#805C3B45' : '#F3C6CC') : this.themeBorderColor()),
      })
      .borderRadius(8)
      .enabled(enabled)
      .gesture(LongPressGesture({ repeat: false, duration: 550 }).onAction(() => {
        if (orderKey.length > 0) this.openToolbarOrderEditor('control', orderKey);
      }))
      .onClick(() => {
        const menuWasOpen = this.controlMenu.length > 0;
        onClick();
        if (menuWasOpen && label !== '+' && label !== '-') this.setControlMenu('');
      })
        .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
  }

  @Builder
  buildEdgeAutoPanButton(buttonWidth: number, orderKey: string = '') {
    Button({ type: ButtonType.Normal }) {
      Text(translate(this.edgeAutoPanEnabled ? '边缘跟随开' : '边缘跟随', this.uiLanguage))
        .width('100%').fontSize(13).wordBreak(WordBreak.BREAK_ALL)
        .heightAdaptivePolicy(TextHeightAdaptivePolicy.MAX_LINES_FIRST)
        .textAlign(this.controlMenu ? TextAlign.Start : TextAlign.Center)
        .fontColor(this.edgeAutoPanEnabled ? this.controlSelectedTextColor() : this.primaryTextColor())
    }
      .width(this.getControlActionWidth(buttonWidth))
      .constraintSize({ minHeight: this.getControlActionHeight() })
      .padding({ left: this.getControlActionPadding(), right: this.getControlActionPadding() })
      .fontSize(12)
      .fontWeight(this.edgeAutoPanEnabled ? RustDeskTheme.FONT_WEIGHT_SEMI_BOLD : 500)
      .fontColor(this.edgeAutoPanEnabled ? this.controlSelectedTextColor() : this.primaryTextColor())
      .backgroundColor(this.edgeAutoPanEnabled ? this.controlSelectedBackgroundColor() :
        (this.controlMenu ? Color.Transparent : this.mutedSurfaceColor()))
      .border({
        width: this.controlMenu && !this.edgeAutoPanEnabled ? 0 : 1,
        color: this.edgeAutoPanEnabled ? this.controlSelectedBorderColor() : this.themeBorderColor(),
      })
      .borderRadius(8)
      .enabled(this.inputMode === INPUT_MODE_MOUSE)
      .opacity(this.inputMode === INPUT_MODE_MOUSE ? 1 : 0.55)
      .gesture(LongPressGesture({ repeat: false, duration: 550 }).onAction(() => {
        if (orderKey.length > 0) this.openToolbarOrderEditor('control', orderKey);
      }))
      .onClick(() => {
        this.setEdgeAutoPanEnabled(!this.edgeAutoPanEnabled);
      })
        .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
  }

  @Builder
  buildInputModeIcon(mode: string, size: number, selected: boolean) {
    Shape() {
      if (mode === INPUT_MODE_MOUSE) {
        Path()
          .commands('M 2 1 L 2 18 L 6.5 13.5 L 10 21 L 13 19.5 L 9.5 12.5 L 16 12.5 Z')
          .fill(selected ? this.controlSelectedTextColor() : this.primaryTextColor())
          .stroke(selected ? this.controlSelectedBorderColor() : this.themeBorderColor())
          .strokeWidth(1.2)
      } else {
        Path()
          .commands('M 8 11 L 8 4 C 8 2.7 9 2 10 2 C 11.1 2 12 2.8 12 4 L 12 10 L 13 6.8 C 13.3 5.8 14.2 5.3 15.1 5.6 C 16 5.9 16.4 6.8 16.1 7.7 L 15.3 10.5 L 17 8.2 C 17.6 7.4 18.6 7.3 19.3 7.9 C 20 8.5 20.1 9.5 19.5 10.2 L 16.2 15.5 C 15.1 17.2 13.3 18.2 11.3 18.2 L 9.5 18.2 C 7.8 18.2 6.3 17.4 5.3 16.1 L 2.7 12.7 C 2 11.8 2.1 10.6 3 9.9 C 3.8 9.3 4.9 9.4 5.6 10.1 Z')
          .fill(selected ? this.controlSelectedTextColor() : this.primaryTextColor())
          .stroke(selected ? this.controlSelectedBorderColor() : this.themeBorderColor())
          .strokeWidth(1.1)
      }
    }
    .viewPort({ x: 0, y: 0, width: 22, height: 22 })
    .width(size)
    .height(size)
  }

  @Builder
  buildInputModeButton(buttonWidth: number, vertical: boolean, orderKey: string = '') {
    if (this.controlMenu) {
      this.buildControlInputModeSelector();
    } else {
    Button() {
      if (vertical) {
        Column({ space: 1 }) {
          this.buildInputModeIcon(this.inputMode, 20, true)
          Text(translate(this.inputMode === INPUT_MODE_MOUSE ? '鼠标' : '触摸', this.uiLanguage))
            .fontSize(11)
            .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
            .fontColor(this.controlSelectedTextColor())
        }
        .justifyContent(FlexAlign.Center)
      } else {
        Text(translate(this.inputMode === INPUT_MODE_MOUSE ? '鼠标' : '触摸', this.uiLanguage))
          .width('100%')
          .fontSize(12)
          .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
          .fontColor(this.controlSelectedTextColor())
          .wordBreak(WordBreak.BREAK_ALL)
          .textAlign(TextAlign.Center)
      }
    }
    .width(this.getControlActionWidth(buttonWidth))
    .height(this.controlMenu ? this.getControlActionHeight() :
      (vertical ? this.getRemoteToolbarButtonHeight() + 8 : this.getRemoteToolbarButtonHeight()))
    .padding({ left: this.controlMenu ? 12 : 4, right: this.controlMenu ? 12 : 4, top: 2, bottom: 2 })
    .backgroundColor(this.controlSelectedBackgroundColor())
    .border({ width: 1, color: this.controlSelectedBorderColor() })
    .borderRadius(8)
    .gesture(LongPressGesture({ repeat: false, duration: 550 }).onAction(() => {
      if (orderKey.length > 0) this.openToolbarOrderEditor('control', orderKey);
    }))
    .onClick(() => {
      this.toggleInputMode();
    })
        .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
    }
  }

  selectInputModeChoice(mode: string): void {
    if (mode !== INPUT_MODE_MOUSE && mode !== INPUT_MODE_TOUCH) return;
    if (this.inputMode !== mode) this.setInputMode(mode);
  }

  @Builder
  buildControlInputModeSelector() {
    Column() {
      if (this.getControlMenuMetrics().inputSelectorStacked) {
        Column({ space: 4 }) {
          this.buildControlInputModeChoice(INPUT_MODE_MOUSE);
          this.buildControlInputModeChoice(INPUT_MODE_TOUCH);
        }.width('100%')
      } else {
        Row({ space: 4 }) {
          this.buildControlInputModeChoice(INPUT_MODE_MOUSE);
          this.buildControlInputModeChoice(INPUT_MODE_TOUCH);
        }.width('100%')
      }
    }.width(this.getControlMenuRowWidth()).height(this.getControlMenuMetrics().inputSelectorHeight)
  }

  @Builder
  buildControlInputModeChoice(mode: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 6 }) {
        Image(mode === INPUT_MODE_MOUSE ? $r('app.media.remote_menu_input') : $r('app.media.remote_input_touch'))
          .width(16).height(16).flexShrink(0).hitTestBehavior(HitTestMode.None)
          .fillColor(this.inputMode === mode ? this.controlSelectedTextColor() :
            (this.isDarkMode ? RustDeskTheme.CONTROL_ICON_DARK : RustDeskTheme.CONTROL_ICON))
        Text(translate(mode === INPUT_MODE_MOUSE ? '鼠标' : '触摸', this.uiLanguage))
          .fontSize(13).wordBreak(WordBreak.BREAK_ALL).flexShrink(1)
          .heightAdaptivePolicy(TextHeightAdaptivePolicy.MAX_LINES_FIRST)
          .fontWeight(this.inputMode === mode ? 600 : 500)
          .fontColor(this.inputMode === mode ? this.controlSelectedTextColor() : this.primaryTextColor())
      }.width('100%').justifyContent(FlexAlign.Center).alignItems(VerticalAlign.Center)
    }
    .id(mode === INPUT_MODE_MOUSE ? 'remoteInputMouseChoice' : 'remoteInputTouchChoice')
    .width(this.getControlMenuMetrics().inputSegmentWidth).constraintSize({ minHeight: this.getControlActionHeight() })
    .padding({ left: 8, right: 8 })
    .backgroundColor(this.inputMode === mode ? this.controlSelectedBackgroundColor() : Color.Transparent)
    .border({ width: this.inputMode === mode ? 1 : 0, color: this.controlSelectedBorderColor() })
    .borderRadius(8).focusable(false)
    .accessibilityText(`${translate(mode === INPUT_MODE_MOUSE ? '鼠标模式' : '触摸模式', this.uiLanguage)}${this.inputMode === mode ? ', ' + translate('已选中', this.uiLanguage) : ''}`)
    .gesture(LongPressGesture({ repeat: false, duration: 550 }).onAction(() => {
      this.openToolbarOrderEditor('control', 'input');
    }))
    .onClick(() => { this.selectInputModeChoice(mode); })
    .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
  }

  initializeVirtualMousePosition(force: boolean = false): void {
    if (this.virtualMouseInitialized && !force) return;
    const width: number = this.componentWidth > 0 ? this.componentWidth : 360;
    const height: number = this.componentHeight > 0 ? this.componentHeight : 640;
    this.virtualMouseX = this.clampVirtualMouseX((width - VIRTUAL_MOUSE_WIDTH) / 2);
    this.virtualMouseY = this.clampVirtualMouseY((height - VIRTUAL_MOUSE_HEIGHT) / 2);
    this.virtualMouseInitialized = true;
    this.syncVirtualMouseToCurrentPointer();
  }

  clampVirtualMouseX(value: number): number {
    const width: number = this.componentWidth > 0 ? this.componentWidth : 360;
    return Math.max(0, Math.min(Math.max(0, width - VIRTUAL_MOUSE_WIDTH), value));
  }

  clampVirtualMouseY(value: number): number {
    const height: number = this.componentHeight > 0 ? this.componentHeight : 640;
    return Math.max(0, Math.min(Math.max(0, height - VIRTUAL_MOUSE_HEIGHT), value));
  }

  alignVirtualMouseToRemotePosition(remoteX: number, remoteY: number, reveal: boolean = true): void {
    if (!this.showVirtualMouse || !this.isHandheldDevice() || this.componentWidth <= 0 ||
      this.componentHeight <= 0 || this.remoteWidth <= 0 || this.remoteHeight <= 0) {
      return;
    }
    const visualPoint: RemotePoint = this.remotePointToVisual(remoteX, remoteY);
    const anchorX: number = visualPoint.x - VIRTUAL_MOUSE_POINTER_HOT_X;
    const anchorY: number = visualPoint.y - VIRTUAL_MOUSE_POINTER_HOT_Y;
    this.virtualMouseX = this.clampVirtualMouseX(anchorX);
    this.virtualMouseY = this.clampVirtualMouseY(anchorY);
    // Reveal an existing remote hotspot without sending a move. The panel and
    // arrow share a viewport anchor, so only the canvas can make room for it.
    // Physical mouse events may update the overlay but must never pan here.
    if (reveal && !this.relativeMouseEnabled) {
      const limitX: number = this.getHorizontalPanLimit(this.zoomScale);
      const limitY: number = this.getVerticalPanLimit(this.zoomScale);
      this.offsetX = Math.max(-limitX - VIRTUAL_MOUSE_WIDTH,
        Math.min(limitX + VIRTUAL_MOUSE_POINTER_HOT_X, this.offsetX + this.virtualMouseX - anchorX));
      this.offsetY = Math.max(-limitY - VIRTUAL_MOUSE_HEIGHT,
        Math.min(limitY + VIRTUAL_MOUSE_POINTER_HOT_Y, this.offsetY + this.virtualMouseY - anchorY));
    }
    this.virtualMouseInitialized = true;
  }

  syncVirtualMouseToCurrentPointer(): void {
    if (!this.showVirtualMouse || this.virtualMouseDragActive || !this.pointerInitialized) return;
    if (this.preferAuthoritativeCursor && this.hasAuthoritativeRemoteCursor) {
      this.alignVirtualMouseToRemotePosition(this.remoteCursorAbsX, this.remoteCursorAbsY);
    } else {
      this.alignVirtualMouseToRemotePosition(this.lastAbsX, this.lastAbsY);
    }
  }

  updatePointerFromVirtualMouse(): RemotePoint | undefined {
    const hotX: number = this.virtualMouseOverlayX() + VIRTUAL_MOUSE_POINTER_HOT_X;
    const hotY: number = this.virtualMouseOverlayY() + VIRTUAL_MOUSE_POINTER_HOT_Y;
    if (!this.relativeMouseEnabled) {
      const start: RemotePoint = this.remotePointToVisual(0, 0);
      const end: RemotePoint = this.remotePointToVisual(this.remoteWidth - 1, this.remoteHeight - 1);
      // Do not turn a click on a transient black margin into a click on the
      // last remote pixel. Allow only sub-pixel floating-point rounding.
      if (hotX < start.x - 0.001 || hotX > end.x + 0.001 || hotY < start.y - 0.001 || hotY > end.y + 0.001) {
        return undefined;
      }
    }
    this.markLocalPointerInput();
    const remotePoint: RemotePoint = this.visualPointToRemote(hotX, hotY);
    this.lastAbsX = remotePoint.x;
    this.lastAbsY = remotePoint.y;
    this.pointerInitialized = true;
    if (!this.preferAuthoritativeCursor) {
      this.remoteCursorAbsX = remotePoint.x;
      this.remoteCursorAbsY = remotePoint.y;
    }
    this.updateCursorOverlayFromPosition(remotePoint.x, remotePoint.y);
    return remotePoint;
  }

  beginVirtualMouseMove(): void {
    this.ensurePointerInitialized();
    this.initializeVirtualMousePosition();
    this.syncVirtualMouseToCurrentPointer();
    this.virtualMouseDragStartX = this.virtualMouseX;
    this.virtualMouseDragStartY = this.clampVirtualMouseY(this.virtualMouseY);
    this.virtualMouseLastPanX = 0;
    this.virtualMouseLastPanY = 0;
    this.virtualMouseDragActive = true;
    this.stopEdgeAutoPan();
    this.beginLocalPointerGesture();
  }

  // Return the shared overlay anchor in x and the canvas offset in y. A step
  // spends its distance on anchor travel and/or canvas pan, never both in full.
  moveVirtualMouseAxis(pointer: number, delta: number, viewport: number, controlSize: number,
    hot: number, imageStart: number, imageEnd: number, offset: number, panLimit: number,
    panBeforeViewportEdge: boolean): RemotePoint {
    const bodyLimit: number = Math.max(0, viewport - controlSize);
    const first: number = Math.max(0, imageStart - hot);
    const last: number = Math.min(bodyLimit, imageEnd - hot);
    let anchor: number = Math.max(0, Math.min(bodyLimit, pointer));
    if (delta === 0 || first > last) return { x: anchor, y: offset };
    anchor = Math.max(first, Math.min(last, anchor));
    if (delta > 0) {
      // Begin revealing the bottom margin as the body crosses the image edge,
      // rather than waiting for it to hit the handset edge and detach the arrow.
      const approach: number = panBeforeViewportEdge ? Math.max(0, imageEnd - controlSize) : bodyLimit;
      const freeTravel: number = Math.min(delta, Math.max(0, Math.min(last, approach) - anchor));
      anchor += freeTravel;
      const travelLimit: number = Math.max(0, bodyLimit - anchor);
      const panRoom: number = Math.max(0, offset + panLimit + controlSize);
      const step: number = Math.min(delta - freeTravel, travelLimit + panRoom,
        Math.max(0, imageEnd - anchor - hot));
      const travel: number = Math.max(step - panRoom, Math.min(travelLimit, panBeforeViewportEdge ? step / 2 : step));
      return { x: anchor + travel, y: offset - (step - travel) };
    }
    let remaining: number = -delta;
    // When reversing, recover the extra margin together with the upward drag.
    const backRoom: number = Math.max(0, -panLimit - offset);
    if (backRoom > 0) {
      const travelLimit: number = Math.max(0, anchor - first);
      const step: number = Math.min(remaining, travelLimit + backRoom,
        Math.max(0, anchor + hot - imageStart));
      const back: number = Math.min(backRoom, panBeforeViewportEdge ? Math.max(step / 2, step - travelLimit) : step);
      anchor -= step - back;
      offset += back;
      imageStart += back;
      remaining -= step;
    }
    const travel: number = Math.min(remaining, Math.max(0, anchor - Math.max(0, imageStart - hot)));
    anchor -= travel;
    const pan: number = Math.min(remaining - travel, Math.max(0, anchor + hot - imageStart),
      Math.max(0, panLimit + hot - offset));
    return { x: anchor, y: offset + pan };
  }

  updateVirtualMouseMove(offsetX: number, offsetY: number): void {
    if (this.connectionStatus !== ConnectionStatus.CONNECTED || this.remoteWidth <= 0 || this.remoteHeight <= 0 ||
      this.componentWidth <= 0 || this.componentHeight <= 0) return;
    const deltaX: number = offsetX - this.virtualMouseLastPanX;
    const deltaY: number = offsetY - this.virtualMouseLastPanY;
    this.virtualMouseLastPanX = offsetX;
    this.virtualMouseLastPanY = offsetY;
    if (Math.abs(deltaX) < 0.01 && Math.abs(deltaY) < 0.01) return;
    if (!this.relativeMouseEnabled) {
      const first: RemotePoint = this.remotePointToVisual(0, 0);
      const last: RemotePoint = this.remotePointToVisual(this.remoteWidth - 1, this.remoteHeight - 1);
      const x: RemotePoint = this.moveVirtualMouseAxis(this.virtualMouseX, deltaX, this.componentWidth,
        VIRTUAL_MOUSE_WIDTH, VIRTUAL_MOUSE_POINTER_HOT_X, first.x, last.x, this.offsetX,
        this.getHorizontalPanLimit(this.zoomScale), false);
      const y: RemotePoint = this.moveVirtualMouseAxis(this.virtualMouseY, deltaY, this.componentHeight,
        VIRTUAL_MOUSE_HEIGHT, VIRTUAL_MOUSE_POINTER_HOT_Y, first.y, last.y, this.offsetY,
        this.getVerticalPanLimit(this.zoomScale), true);
      this.virtualMouseX = x.x; this.offsetX = x.y;
      this.virtualMouseY = y.x; this.offsetY = y.y;
      const groupedPoint = this.updatePointerFromVirtualMouse();
      if (!groupedPoint) return;
      ConnectionService.sendMouseEvent(groupedPoint.x, groupedPoint.y, 0);
      this.pointerVirtualMoves++;
      return;
    }
    this.virtualMouseX = this.clampVirtualMouseX(this.virtualMouseDragStartX + offsetX);
    this.virtualMouseY = this.clampVirtualMouseY(this.virtualMouseDragStartY + offsetY);
    const remotePoint: RemotePoint = this.updatePointerFromDelta(deltaX, deltaY);
    ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, 0);
    this.updateEdgeAutoPan(remotePoint.x, remotePoint.y, true);
  }

  finishVirtualMouseMove(): void {
    this.virtualMouseLastPanX = 0;
    this.virtualMouseLastPanY = 0;
    this.virtualMouseDragActive = false;
    this.stopEdgeAutoPan();
    this.endLocalPointerGesture();
  }

  clickVirtualMouseButton(button: string): void {
    if (this.connectionStatus !== ConnectionStatus.CONNECTED || this.remoteWidth <= 0 || this.remoteHeight <= 0 ||
      this.componentWidth <= 0 || this.componentHeight <= 0) return;
    this.clearLongPressTimer();
    this.clearTapTimer();
    this.requestRemoteInputFocus();
    this.ensurePointerInitialized();
    this.initializeVirtualMousePosition();
    const remotePoint = this.updatePointerFromVirtualMouse();
    if (!remotePoint) return;
    if (!this.relativeMouseEnabled) {
      // RustDesk hosts apply position on MOVE; DOWN/UP do not reposition it.
      ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, 0);
      this.pointerVirtualButtonMoves++;
    }
    if (button === 'left') {
      this.sendLeftClick(remotePoint.x, remotePoint.y);
    } else if (button === 'right') {
      this.sendRightDown(remotePoint.x, remotePoint.y);
      this.sendRightUp(remotePoint.x, remotePoint.y, true);
    } else if (button === 'middle') {
      ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, 5);
      ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, 6);
    }
    RustDeskNapi.appendDiagnosticLog('input',
      `virtual_mouse_click button=${button} x=${Math.round(remotePoint.x)} y=${Math.round(remotePoint.y)}`);
  }

  beginVirtualMouseButtonDrag(button: string): void {
    if (this.connectionStatus !== ConnectionStatus.CONNECTED || this.remoteWidth <= 0 || this.remoteHeight <= 0 ||
      this.componentWidth <= 0 || this.componentHeight <= 0) return;
    this.clearLongPressTimer();
    this.clearTapTimer();
    this.requestRemoteInputFocus();
    this.beginVirtualMouseMove();
    const remotePoint = this.updatePointerFromVirtualMouse();
    if (!remotePoint) {
      this.finishVirtualMouseMove();
      return;
    }
    if (!this.relativeMouseEnabled) {
      ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, 0);
      this.pointerVirtualButtonMoves++;
    }
    if (button === 'left') {
      this.virtualMouseLeftDown = true;
      this.sendLeftDown(remotePoint.x, remotePoint.y);
    } else if (button === 'right') {
      this.virtualMouseRightDown = true;
      this.sendRightDown(remotePoint.x, remotePoint.y);
    }
    RustDeskNapi.appendDiagnosticLog('input', `virtual_mouse_press button=${button}`);
  }

  finishVirtualMouseButtonDrag(button: string, cancelled: boolean = false): void {
    if (!cancelled && !this.relativeMouseEnabled &&
      ((button === 'left' && this.virtualMouseLeftDown) || (button === 'right' && this.virtualMouseRightDown))) {
      const remotePoint = this.updatePointerFromVirtualMouse();
      if (remotePoint) {
        ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, 0);
        this.pointerVirtualButtonMoves++;
      }
    }
    if (button === 'left' && this.virtualMouseLeftDown) {
      this.virtualMouseLeftDown = false;
      this.sendLeftUp(this.lastAbsX, this.lastAbsY);
    } else if (button === 'right' && this.virtualMouseRightDown) {
      this.virtualMouseRightDown = false;
      this.sendRightUp(this.lastAbsX, this.lastAbsY);
    }
    this.finishVirtualMouseMove();
    RustDeskNapi.appendDiagnosticLog('input',
      `virtual_mouse_release button=${button} moved=${this.virtualMouseButtonTouchMoved ? 1 : 0} cancelled=${cancelled ? 1 : 0}`);
  }

  resetVirtualMouseButtonTouch(): void {
    this.virtualMouseButtonTouchActive = false;
    this.virtualMouseButtonTouchName = '';
    this.virtualMouseButtonTouchId = -1;
    this.virtualMouseButtonTouchMoved = false;
    this.virtualMouseButtonTouchStartX = 0;
    this.virtualMouseButtonTouchStartY = 0;
  }

  clickVirtualMouseButtonFallback(button: string): void {
    if (this.virtualMouseWindowInactive) return;
    if (Date.now() - this.virtualMouseLastTouchResolvedAt < 240) return;
    this.clickVirtualMouseButton(button);
  }

  handleVirtualMouseButtonTouch(button: string, event: TouchEvent): void {
    event.stopPropagation();
    if (event.type === TouchType.Down) {
      const point = event.changedTouches[0] ?? event.touches[0];
      if (!point || !this.showVirtualMouse || !this.desktopWindowActive || this.virtualMouseWindowInactive || this.virtualMouseButtonTouchActive ||
        this.virtualMouseSideActive !== 0 ||
        this.leftButtonHeld || this.rightButtonHeld) return;
      // Send the actual down edge now. Movement threshold controls motion only.
      this.beginVirtualMouseButtonDrag(button);
      if (!(button === 'left' ? this.virtualMouseLeftDown : this.virtualMouseRightDown)) return;
      this.virtualMouseButtonTouchActive = true;
      this.virtualMouseButtonTouchName = button;
      this.virtualMouseButtonTouchId = point.id;
      this.virtualMouseButtonTouchStartX = point.windowX;
      this.virtualMouseButtonTouchStartY = point.windowY;
      return;
    }
    if (!this.virtualMouseButtonTouchActive || this.virtualMouseButtonTouchName !== button) return;
    const owner = event.changedTouches.find((point: TouchObject) => point.id === this.virtualMouseButtonTouchId);
    if (event.type === TouchType.Move && owner) {
      const offsetX = owner.windowX - this.virtualMouseButtonTouchStartX;
      const offsetY = owner.windowY - this.virtualMouseButtonTouchStartY;
      if (Math.hypot(offsetX, offsetY) >= VIRTUAL_MOUSE_BUTTON_DRAG_THRESHOLD) this.virtualMouseButtonTouchMoved = true;
      if (this.virtualMouseButtonTouchMoved) this.updateVirtualMouseMove(offsetX, offsetY);
      return;
    }
    if ((event.type === TouchType.Up && owner) ||
      (event.type === TouchType.Cancel && (owner || event.changedTouches.length === 0))) {
      this.virtualMouseLastTouchResolvedAt = Date.now();
      this.finishVirtualMouseButtonDrag(button, event.type === TouchType.Cancel);
      this.resetVirtualMouseButtonTouch();
    }
  }

  canUseVirtualMouseSideControls(): boolean {
    return this.remotePageVisible && this.showVirtualMouse && this.desktopWindowActive && !this.virtualMouseWindowInactive &&
      !this.pipSurfaceOwned && !this.displaySwitchActive && this.controlMenu.length === 0 &&
      this.connectionStatus === ConnectionStatus.CONNECTED && !this.virtualMouseButtonTouchActive;
  }

  clearVirtualMouseWheelTimer(): void {
    this.virtualMouseWheelEpoch++;
    if (this.virtualMouseWheelTimer !== -1) clearTimeout(this.virtualMouseWheelTimer);
    this.virtualMouseWheelTimer = -1;
  }

  resetVirtualMouseWheelTouch(): void {
    if (this.virtualMouseSideActive !== 0) this.virtualMouseLastTouchResolvedAt = Date.now();
    this.clearVirtualMouseWheelTimer();
    this.virtualMouseSideActive = 0;
    this.virtualMouseSideTouchId = -1;
    this.virtualMouseSideMoved = false;
  }

  scheduleVirtualMouseWheelRepeat(direction: number, delay: number): void {
    const epoch = this.virtualMouseWheelEpoch;
    this.virtualMouseWheelTimer = setTimeout(() => {
      if (epoch !== this.virtualMouseWheelEpoch || this.virtualMouseSideActive !== direction) return;
      this.virtualMouseWheelTimer = -1;
      if (!this.canUseVirtualMouseSideControls()) { this.resetVirtualMouseWheelTouch(); return; }
      this.sendVirtualMouseWheel(direction);
      this.scheduleVirtualMouseWheelRepeat(direction, VIRTUAL_MOUSE_WHEEL_REPEAT_INTERVAL);
    }, delay);
  }

  clickVirtualMouseWheelFallback(zone: number, event: ClickEvent): void {
    if (event.source === SourceType.TouchScreen || this.virtualMouseSideActive !== 0 ||
      !this.canUseVirtualMouseSideControls() || Date.now() - this.virtualMouseLastTouchResolvedAt < 240) return;
    if (zone === 3) this.clickVirtualMouseButton('middle');
    else if (zone === -1 || zone === 1) this.sendVirtualMouseWheel(zone);
  }

  handleVirtualMouseWheelTouch(zone: number, event: TouchEvent): void {
    event.stopPropagation();
    if (event.type === TouchType.Down) {
      const point = event.changedTouches[0] ?? (event.touches.length === 1 ? event.touches[0] : undefined);
      if (!point || !this.canUseVirtualMouseSideControls() || this.virtualMouseSideActive !== 0) return;
      this.virtualMouseLastTouchResolvedAt = Date.now();
      this.virtualMouseSideTouchId = point.id;
      this.virtualMouseSideActive = zone;
      this.virtualMouseSideStartX = point.windowX;
      this.virtualMouseSideStartY = point.windowY;
      this.virtualMouseSideLastY = point.windowY;
      this.virtualMouseSideMoved = false;
      if (zone === -1 || zone === 1) {
        this.sendVirtualMouseWheel(zone);
        this.scheduleVirtualMouseWheelRepeat(zone, VIRTUAL_MOUSE_WHEEL_HOLD_DELAY);
      }
      return;
    }
    if (this.virtualMouseSideActive === 0) return;
    const changed = event.changedTouches.find((p: TouchObject) => p.id === this.virtualMouseSideTouchId);
    const live = event.touches.find((p: TouchObject) => p.id === this.virtualMouseSideTouchId);
    if (event.type === TouchType.Cancel && (changed || (zone === this.virtualMouseSideActive && event.changedTouches.length === 0))) {
      this.resetVirtualMouseWheelTouch();
      return;
    }
    if (!this.canUseVirtualMouseSideControls()) { this.resetVirtualMouseWheelTouch(); return; }
    if (event.type === TouchType.Up && (changed || (!live && event.changedTouches.length === 0 && zone === this.virtualMouseSideActive))) {
      const middle = zone === 3 && this.virtualMouseSideActive === 3 && !!changed && !this.virtualMouseSideMoved &&
        Math.hypot(changed.windowX - this.virtualMouseSideStartX, changed.windowY - this.virtualMouseSideStartY) < 8;
      this.resetVirtualMouseWheelTouch();
      if (middle) this.clickVirtualMouseButton('middle');
      return;
    }
    const point = changed ?? live;
    if (event.type !== TouchType.Move || !point) return;
    const dx = point.windowX - this.virtualMouseSideStartX;
    const dy = point.windowY - this.virtualMouseSideStartY;
    if (this.virtualMouseSideActive === 3) {
      if (Math.hypot(dx, dy) >= 8) this.virtualMouseSideMoved = true;
      return;
    }
    if (!this.virtualMouseSideMoved) {
      if (Math.abs(dx) > 24 && Math.abs(dy) < 7) { this.resetVirtualMouseWheelTouch(); return; }
      if (Math.abs(dy) < 7) return;
      this.virtualMouseSideMoved = true;
      this.clearVirtualMouseWheelTimer();
    }
    const delta = point.windowY - this.virtualMouseSideLastY;
    const steps = Math.min(3, Math.floor(Math.abs(delta) / VIRTUAL_MOUSE_WHEEL_DRAG_STEP));
    if (steps < 1) return;
    const direction = Math.sign(delta);
    for (let i = 0; i < steps; i++) this.sendVirtualMouseWheel(direction);
    // Drop large jumps rather than queueing a burst after a slow frame.
    this.virtualMouseSideLastY = Math.abs(delta) >= 4 * VIRTUAL_MOUSE_WHEEL_DRAG_STEP ?
      point.windowY : this.virtualMouseSideLastY + direction * steps * VIRTUAL_MOUSE_WHEEL_DRAG_STEP;
  }

  releaseVirtualMouseButtons(): void {
    this.resetVirtualMouseWheelTouch();
    if (this.virtualMouseButtonTouchActive) {
      this.virtualMouseLastTouchResolvedAt = Date.now();
      this.finishVirtualMouseButtonDrag(this.virtualMouseButtonTouchName, true);
      this.resetVirtualMouseButtonTouch();
    }
    if (this.virtualMouseLeftDown) {
      this.virtualMouseLeftDown = false;
      this.sendLeftUp(this.lastAbsX, this.lastAbsY, true);
    }
    if (this.virtualMouseRightDown) {
      this.virtualMouseRightDown = false;
      this.sendRightUp(this.lastAbsX, this.lastAbsY);
    }
    if (this.virtualMouseMiddleDown) {
      this.virtualMouseMiddleDown = false;
      ConnectionService.sendMouseEvent(this.lastAbsX, this.lastAbsY, 6);
    }
  }

  sendVirtualMouseWheel(delta: number): void {
    if (!Number.isFinite(delta) || delta === 0 || this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    const step: RemoteWheelStep = this.remoteWheel.convert(0, Math.sign(delta), 'virtual', -1, Date.now());
    if (step.y === 0) return;
    this.clearLongPressTimer();
    this.clearTapTimer();
    this.requestRemoteInputFocus();
    ConnectionService.sendMouseWheel(0, step.y);
    RustDeskNapi.appendDiagnosticLog('input', `virtual_mouse_wheel delta=${step.y}`);
  }

  virtualMouseOverlayX(): number {
    return this.clampVirtualMouseX(this.virtualMouseX);
  }

  virtualMouseOverlayY(): number {
    return this.clampVirtualMouseY(this.virtualMouseY);
  }

  virtualMousePointerX(): number {
    return this.virtualMouseOverlayX();
  }

  virtualMousePointerY(): number {
    return this.virtualMouseOverlayY();
  }

  @Builder
  buildVirtualMousePointer() {
    Shape() {
      Path()
        .commands('M 1 1 L 1 20 L 6 15 L 10 23 L 14 21 L 10 14 L 18 14 Z')
        .fill('#E6DCEBFF')
        .stroke('#E6243B57')
        .strokeWidth(1)
    }
    .viewPort({ x: 0, y: 0, width: 24, height: 24 })
    .width(24)
    .height(24)
    .position({ x: this.virtualMousePointerX(), y: this.virtualMousePointerY() })
    .zIndex(76)
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  buildVirtualMouseWheelIcon(direction: number) {
    Image(direction < 0 ? $r('app.media.virtual_mouse_wheel_up') :
      (direction > 0 ? $r('app.media.virtual_mouse_wheel_down') : $r('app.media.virtual_mouse_wheel_grip')))
    .width(19)
    .height(19)
    .objectFit(ImageFit.Contain)
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  buildVirtualMouseOverlay() {
    Stack({ alignContent: Alignment.TopStart }) {
      Button('×')
        .width(18)
        .height(18)
        .padding(0)
        .fontSize(13)
        .fontColor(Color.White)
        .backgroundColor('#A62B3C52')
        .border({ width: 0.7, color: '#99DCEBFF' })
        .borderRadius(9)
        .position({ x: 94, y: 0 })
        .onClick(() => { this.setVirtualMouseEnabled(false); })

      Stack({ alignContent: Alignment.TopStart }) {
        Button(translate('左键', this.uiLanguage), { type: ButtonType.Normal })
          .width(40)
          .height(67)
          .padding(0)
          .fontSize(9)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.virtualMouseLeftDown ? '#183D69' : '#F2F7FF')
          .backgroundColor(this.virtualMouseLeftDown ? '#E6DCEBFF' : '#405B7697')
          .border({ width: 0.6, color: '#80DCEBFF' })
          .borderRadius({ topLeft: 27, topRight: 8, bottomLeft: 8, bottomRight: 8 })
          .position({ x: 0, y: 0 })
          .onTouch((event: TouchEvent) => { this.handleVirtualMouseButtonTouch('left', event); })
          .onClick((event: ClickEvent) => {
            if (event.source !== SourceType.TouchScreen && this.desktopWindowActive && this.showVirtualMouse &&
              !this.virtualMouseButtonTouchActive) this.clickVirtualMouseButtonFallback('left');
          })

        Button(translate('右键', this.uiLanguage), { type: ButtonType.Normal })
          .width(40)
          .height(67)
          .padding(0)
          .fontSize(9)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.virtualMouseRightDown ? '#183D69' : '#F2F7FF')
          .backgroundColor(this.virtualMouseRightDown ? '#E6DCEBFF' : '#405B7697')
          .border({ width: 0.6, color: '#80DCEBFF' })
          .borderRadius({ topLeft: 8, topRight: 27, bottomLeft: 8, bottomRight: 8 })
          .position({ x: 40, y: 0 })
          .onTouch((event: TouchEvent) => { this.handleVirtualMouseButtonTouch('right', event); })
          .onClick((event: ClickEvent) => {
            if (event.source !== SourceType.TouchScreen && this.desktopWindowActive && this.showVirtualMouse &&
              !this.virtualMouseButtonTouchActive) this.clickVirtualMouseButtonFallback('right');
          })

        Button({ type: ButtonType.Normal }) {
          Column({ space: 2 }) {
            Text('⠿')
              .fontSize(18)
              .fontColor('#BFDCEBFF')
              .hitTestBehavior(HitTestMode.None)
            Text(translate('移动', this.uiLanguage))
              .fontSize(9)
              .fontWeight(FontWeight.Medium)
              .fontColor('#F2F7FF')
              .hitTestBehavior(HitTestMode.None)
          }
          .hitTestBehavior(HitTestMode.None)
        }
          .width(80)
          .height(51)
          .padding(0)
          .backgroundColor('#263E5674')
          .border({ width: 0.6, color: '#80DCEBFF' })
          .borderRadius({ topLeft: 8, topRight: 8, bottomLeft: 28, bottomRight: 28 })
          .position({ x: 0, y: 69 })
          .gesture(PanGesture({ fingers: 1, direction: PanDirection.All, distance: 2 })
            .onActionStart(() => { this.resetVirtualMouseWheelTouch(); this.beginVirtualMouseMove(); })
            .onActionUpdate((event: GestureEvent) => {
              this.updateVirtualMouseMove(event.offsetX, event.offsetY);
            })
            .onActionEnd(() => { this.finishVirtualMouseMove(); }))
      }
      .width(80)
      .height(120)
      .backgroundColor('#73213146')
      .backdropBlur(8)
      .borderRadius(28)
      .border({ width: 0.8, color: '#B3DCEBFF' })
      .clip(true)
      .shadow({ radius: 5, color: '#33000000', offsetX: 0, offsetY: 2 })
      .position({ x: 14, y: 18 })

      // The middle click is a separate target with a 12-vp gutter to the rail.
      Button(translate('中键', this.uiLanguage), { type: ButtonType.Normal })
        .width(48).height(48).padding(0)
        .fontSize(11).fontWeight(FontWeight.Medium).fontColor('#F2F7FF')
        .backgroundColor(this.virtualMouseSideActive === 3 ? '#CC3569AB' : '#AA263951')
        .border({ width: 0.8, color: '#A3BBD7F3' }).borderRadius(16)
        .backdropBlur(8)
        .position({ x: 104, y: 55 })
        .onTouch((event: TouchEvent) => { this.handleVirtualMouseWheelTouch(3, event); })
        .onClick((event: ClickEvent) => { this.clickVirtualMouseWheelFallback(3, event); })

      // The whole rail takes the scroll gesture, including its neutral grip.
      Stack({ alignContent: Alignment.TopStart }) {
        Button({ type: ButtonType.Normal }) {
          this.buildVirtualMouseWheelIcon(-1)
        }
          .width(52).height(48).padding(0).borderRadius(0)
          .position({ x: 0, y: 1 })
          .backgroundColor(this.virtualMouseSideActive === -1 ? '#AA3569AB' : Color.Transparent)
          .accessibilityText(translate('向上滚动', this.uiLanguage))
          .onTouch((event: TouchEvent) => { this.handleVirtualMouseWheelTouch(-1, event); })
          .onClick((event: ClickEvent) => { this.clickVirtualMouseWheelFallback(-1, event); })
        Column() {
          this.buildVirtualMouseWheelIcon(0)
        }
          .width(52).height(60).justifyContent(FlexAlign.Center)
          .position({ x: 0, y: 49 })
          .backgroundColor(this.virtualMouseSideActive === 2 ? '#553569AB' : Color.Transparent)
          .border({ width: { top: 0.7, bottom: 0.7 }, color: '#66DCEBFF' })
          .onTouch((event: TouchEvent) => { this.handleVirtualMouseWheelTouch(2, event); })
        Button({ type: ButtonType.Normal }) {
          this.buildVirtualMouseWheelIcon(1)
        }
          .width(52).height(48).padding(0).borderRadius(0)
          .position({ x: 0, y: 109 })
          .backgroundColor(this.virtualMouseSideActive === 1 ? '#AA3569AB' : Color.Transparent)
          .accessibilityText(translate('向下滚动', this.uiLanguage))
          .onTouch((event: TouchEvent) => { this.handleVirtualMouseWheelTouch(1, event); })
          .onClick((event: ClickEvent) => { this.clickVirtualMouseWheelFallback(1, event); })
      }
      .width(52).height(158)
      .backgroundColor('#99213146')
      .border({ width: 0.8, color: '#A3BBD7F3' })
      .borderRadius(22).backdropBlur(8)
      .position({ x: 164, y: 0 })
      .clip(true)
    }
    .width(VIRTUAL_MOUSE_WIDTH)
    .height(VIRTUAL_MOUSE_HEIGHT)
    .position({ x: this.virtualMouseOverlayX(), y: this.virtualMouseOverlayY() })
    .zIndex(75)
    .onAppear(() => { this.initializeVirtualMousePosition(); })
    .onDisAppear(() => { this.releaseVirtualMouseButtons(); })
  }

  @Builder
  buildGestureHelpOverlay(mouseSettings: boolean = false) {
    Stack({ alignContent: Alignment.Center }) {
      Column({ space: 14 }) {
        Text(translate(mouseSettings ? '鼠标设置' : '手势操作指南', this.uiLanguage))
          .fontSize(20)
          .fontWeight(RustDeskTheme.FONT_WEIGHT_BOLD)
          .fontColor(this.primaryTextColor())
          .width('100%')

        Scroll() {
          Column({ space: 14 }) {
        if (mouseSettings) {
        Row({ space: 10 }) {
          this.buildInputModeChoice(INPUT_MODE_MOUSE, '鼠标模式')
          this.buildInputModeChoice(INPUT_MODE_TOUCH, '触摸模式')
        }
        .width('100%')

        Row() {
          Column({ space: 3 }) {
            Text(translate('显示本地鼠标指针', this.uiLanguage))
              .fontSize(14)
              .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
              .fontColor(this.primaryTextColor())
              .width('100%')
            Text(translate(this.suppressCompatibilityCursor() ? '当前使用画面中的远端光标，不叠加本地指针' : '仅控制本机物理鼠标指针，不影响远端画面', this.uiLanguage))
              .fontSize(11)
              .fontColor(this.secondaryTextColor())
              .width('100%')
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          Toggle({ type: ToggleType.Switch, isOn: this.showLocalCursor })
            .enabled(this.inputMode === INPUT_MODE_MOUSE && !this.suppressCompatibilityCursor())
            .onChange((isOn: boolean) => {
              this.setLocalCursorPreference(isOn);
            })
        }
        .width('100%')
        .padding({ left: 2, right: 2, top: 2, bottom: 2 })

        this.buildInputCompatibilityOptions()

        if (this.isHandheldDevice()) {
          Row() {
            Column({ space: 3 }) {
              Text(translate('显示虚拟鼠标', this.uiLanguage))
                .fontSize(14)
                .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
                .fontColor(this.primaryTextColor())
                .width('100%')
              Text(translate('显示与 RustDesk 官方一致的左右键、滚轮和拖动区；默认关闭', this.uiLanguage))
                .fontSize(11)
                .fontColor(this.secondaryTextColor())
                .width('100%')
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Toggle({ type: ToggleType.Switch, isOn: this.showVirtualMouse })
              .onChange((isOn: boolean) => {
                this.setVirtualMouseEnabled(isOn);
              })
          }
          .width('100%')
          .padding({ left: 2, right: 2, top: 2, bottom: 2 })
        }

        Row() {
          Column({ space: 3 }) {
            Text(translate('鼠标画面跟随', this.uiLanguage))
              .fontSize(14)
              .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
              .fontColor(this.primaryTextColor())
              .width('100%')
            Text(translate(this.inputMode === INPUT_MODE_MOUSE ?
              '放大后，手指移动鼠标到可视区域中心附近，画面即随手势平移，停手即停；实体鼠标仍在边缘停留后自动平移' : '仅在鼠标模式下生效', this.uiLanguage))
              .fontSize(11)
              .fontColor(this.secondaryTextColor())
              .width('100%')
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          Toggle({ type: ToggleType.Switch, isOn: this.edgeAutoPanEnabled })
            .enabled(this.inputMode === INPUT_MODE_MOUSE)
            .onChange((isOn: boolean) => {
              this.setEdgeAutoPanEnabled(isOn);
            })
        }
        .width('100%')
        .padding({ left: 2, right: 2, top: 2, bottom: 2 })

        } else {
        Row({ space: 8 }) {
          this.buildGestureGuideMode(INPUT_MODE_MOUSE, '鼠标模式')
          this.buildGestureGuideMode(INPUT_MODE_TOUCH, '触摸模式')
        }.width('100%')
        Text(translate('仅切换说明预览，不改变当前输入模式', this.uiLanguage))
          .fontSize(12).fontColor(this.secondaryTextColor()).width('100%')
        if (this.gestureHelpView === INPUT_MODE_MOUSE) {
          this.buildVirtualMouseGuide()
          this.buildGestureGuideCard('单指滑动', '移动鼠标', $r('app.media.guide_drag'), $r('app.media.glass_mouse'))
          this.buildGestureGuideCard('单指轻点', '左键单击', $r('app.media.guide_tap'), $r('app.media.guide_mouse_left'))
          this.buildGestureGuideCard('单指双击', '左键双击', $r('app.media.guide_double_tap'), $r('app.media.guide_mouse_double'))
          this.buildGestureGuideCard('轻点一次，再按住移动', '左键拖拽', $r('app.media.guide_drag'), $r('app.media.glass_folder'))
          this.buildGestureGuideCard('单指长按', '右键单击', $r('app.media.guide_hold'), $r('app.media.guide_mouse_right'))
        } else {
          this.buildGestureGuideCard('单指点按目标', '左键单击', $r('app.media.guide_tap'), $r('app.media.guide_mouse_left'))
          this.buildGestureGuideCard('单指双击目标', '左键双击', $r('app.media.guide_double_tap'), $r('app.media.guide_mouse_double'))
          this.buildGestureGuideCard('按住目标后立即移动', '左键拖拽', $r('app.media.guide_drag'), $r('app.media.glass_folder'))
          this.buildGestureGuideCard('单指长按', '右键单击', $r('app.media.guide_hold'), $r('app.media.guide_mouse_right'))
        }
        this.buildGestureGuideCard('双指轻点', '右键单击', $r('app.media.guide_two_finger'), $r('app.media.guide_mouse_right'))
        this.buildGestureGuideCard('双指平行滑动', '滚动画面内容', $r('app.media.guide_two_scroll'), $r('app.media.guide_scroll'))
        this.buildGestureGuideCard('双指捏合', '缩放画面', $r('app.media.guide_pinch'), $r('app.media.glass_zoom_plus'))
        this.buildGestureGuideCard('三指左右滑动', '切换远端屏幕', $r('app.media.guide_three_finger'), $r('app.media.remote_menu_screens'))
        this.buildGestureGuideCard('全屏三指上滑', '打开键盘', $r('app.media.guide_three_up'), $r('app.media.keyboard_launcher'))
        if (this.gestureHelpView === INPUT_MODE_MOUSE) {
          this.buildGestureHelpSection('虚拟鼠标与画面跟随', $r('app.media.guide_follow'),
            '在“控 → 输入”中开启虚拟鼠标：左右键用于点击，中间为向上滚动、中键和向下滚动，底部移动区用于移动远端指针。放大画面后，单指拖动鼠标以外的区域可平移视野。\n开启边缘跟随后，手机和平板上的触屏指针靠近画面中心时视野随手势平移；停手即停，抬手再滑无需等待。实体鼠标靠近画面边缘并短暂停留后平移。')
        } else {
          this.buildGestureHelpSection('移动放大画面', $r('app.media.guide_pan'),
            '放大后可开启“移动画面”，按钮变为淡蓝色；单指平移视野而不点击远端，双指滚动和捏合缩放仍可使用。')
        }

        this.buildGestureHelpSection('三指切屏', $r('app.media.guide_three_finger'),
          '在“控 → 屏幕”中设置“三指切屏”，默认开启，按远端独立保存。远端有多个屏幕时，在远控画面上三指左滑切换下一屏、右滑切换上一屏，首尾循环。每次抬手只切换一次；双指滚动、捏合缩放和全屏三指上滑打开键盘保持不变。\n适用于触控屏。系统可能接管平板或电脑的多指手势；触控板三指事件未开放给应用时，请使用“控 → 屏幕”按钮切换。')
        this.buildGestureHelpSection('手机 / 平板单独投屏', $r('app.media.guide_projection'),
          '先通过系统控制中心连接无线投屏，再打开顶部投屏胶囊，按系统提示将 芝麻远控 单独投屏。是否提供该入口取决于设备、系统版本和接收端。\n在“控 → 画面 → 屏幕方向”中开启“跟随系统旋转”时遵循系统旋转锁；关闭后可选择自动旋转、固定竖屏或固定横屏。开关和独立方向都保存在本机，重启 App 后仍有效；退出远控恢复原方向。\n单独投屏时方向仍独立设置：默认适配横向外接屏，也可手动固定竖屏或横屏；返回手机后恢复本屏策略。这里只调整本地窗口，不更改远端分辨率。')
        this.buildGestureHelpSection('拖拽与框选', $r('app.media.guide_drag'),
          '鼠标模式：先将远端指针移到起点，轻点一次，第二次按住并拖动，松手结束。框选文件时请从文件列表或桌面的空白处开始；从文件上开始通常是拖动文件。\n触摸模式：在目标位置按住并移动，松手结束。')
        this.buildGestureHelpSection('组合键与本地键盘', $r('app.media.guide_shortcuts'),
          '连接后默认显示折叠的“键”按钮，点击展开；“键”和“控”及其拖动柄均可移动到屏幕任意位置。\n横屏时“键”默认位于左上角，“控”默认位于右上角，两个面板都向下展开。长按任意功能按钮可调整排序。\nCtrl、Alt、Shift、Win/Cmd：点一下选中，相当于按住；再点一下释放，不需要手指一直按着。可以同时选中多个。\n例如 Ctrl+C：点亮 Ctrl，再输入 C，最后再次点击 Ctrl 取消选中。Mac 常用 Cmd+C。Ctrl/Shift 也可配合鼠标多选文件，用完记得释放。\nCtrl+Shift+Esc 等完整组合键按钮：点一次发送整组按键，不会自动弹出本地键盘。\n打开软键盘时保留画面当前比例，按可见区域上移，不会整体缩小。')
        this.buildGestureHelpSection('连续输入与键盘悬浮按钮', $r('app.media.keyboard_launcher'),
          '手机和平板连接后显示独立键盘悬浮按钮，不用展开“控”；可拖到顺手的位置。点一下打开本地键盘，再点一下收起。\n键盘开启后可继续点击远端其他输入框，输入仍直接传给远端，不因点按画面而收起；点击收起按钮、系统返回或输入法收起即可结束。\n全屏三指上滑仍可打开键盘。实体键盘和完整组合键不会自动唤起软键盘。远端输入框没有可靠的焦点通知，需要用户主动打开键盘。')
        this.buildGestureHelpSection('自定义实体键盘映射', $r('app.media.guide_keymap'),
          '在“控 → 输入 → 键盘设置”中打开“自定义键盘映射”。默认关闭，按服务器和远端分别保存。\n可选择或录入源按键，再选择目标按键；首版支持修饰键、F1–F12、方向及编辑键。选中修饰键可让一个普通按键发送一次完整组合键，长按不重复触发组合键。\nMac 预设包括 Ctrl→Command、Ctrl 与 Win/Cmd 互换、F3→Ctrl+↑。选择预设只替换草稿规则，不会自动启用；点击保存后生效，取消不改变现有设置。\n仅映射实际转发的实体按键；中文输入、粘贴和快捷栏按钮保持原意。Fn 等被系统或键盘硬件处理的按键可能无法录入。')
        this.buildGestureHelpSection('实体键盘布局与校准', $r('app.media.guide_calibration'),
          '在“控 → 输入 → 键盘设置”中选择键盘布局。自动只恢复已校准的键盘；系统原样不应用布局校准。\n苹果键盘的 Command / Option 对不上时，选择“苹果布局修正 → 校准 Command / Option”，依提示分别按下并松开左侧两个按键，再保存。\n稳定识别的键盘会记住校准；无法稳定识别时仅用于本次会话。多个键盘可以分别校准；无法识别来源时保持系统原样。更改键盘硬件的 Mac / PC 模式后需重新校准。\n布局只修正实体修饰键，自定义映射中明确设置的对应键优先；中文输入、粘贴和快捷栏保持原意。')
        this.buildGestureHelpSection('悬浮功能栏与移动画面', $r('app.media.guide_toolbar'),
          '竖屏时“控”保持底部横向工具栏；横屏时默认移动到右上角并向下展开。点击收起后保留“控”按钮。\n未开启虚拟鼠标时，画面放大后可使用“移动画面”模式；开启虚拟鼠标后，直接单指拖动画面空白区域即可平移，鼠标本体专门控制远端指针。\n全屏三指上滑用于打开本地键盘，不是滚动手势；滚动请使用双指平行滑动。')
        }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)

        Button(translate(mouseSettings ? '关闭' : '知道了', this.uiLanguage))
          .width('100%')
          .constraintSize({ minHeight: 42 })
          .fontColor(Color.White)
          .backgroundColor(RustDeskTheme.ACCENT)
          .borderRadius(8)
          .onClick(() => {
            if (mouseSettings) this.closeInputSettings();
            else this.dismissGestureHelp();
          })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
      }
      .width(this.isLargeLayout() ? 420 : '88%')
      .height(Math.min(760, Math.max(180, (this.pageHeight > 0 ? this.pageHeight : 640) - 24)))
      .padding(20)
      .backgroundColor(this.panelColor())
      .border({ width: 1, color: this.themeBorderColor() })
      .borderRadius(12)
      .shadow({ radius: 28, color: '#66000000', offsetX: 0, offsetY: 10 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#99000000')
    .zIndex(100)
    .onAppear(() => { if (!mouseSettings) this.gestureHelpView = this.inputMode; })
    .onClick(() => {})
    .onHover((isHovering: boolean) => {
      this.handleNonRemoteHover(isHovering);
    })
  }

  @Builder
  buildGestureGuideMode(mode: string, label: string) {
    Button(translate(label, this.uiLanguage))
      .layoutWeight(1)
      .constraintSize({ minHeight: 42 })
      .fontSize(14)
      .fontWeight(this.gestureHelpView === mode ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.gestureHelpView === mode ? (this.isDarkMode ? '#A8D0FF' : RustDeskTheme.ACCENT) : this.primaryTextColor())
      .backgroundColor(this.gestureHelpView === mode ? (this.isDarkMode ? '#23466F' : '#DCEBFF') :
        (this.isDarkMode ? '#202E42' : '#F3F7FD'))
      .borderRadius(12)
      .accessibilityText(translate(label, this.uiLanguage))
      .onClick(() => { this.gestureHelpView = mode; })
      .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 12, ButtonType.Capsule))
  }

  @Builder
  buildGestureGuideCard(action: string, result: string, gestureIcon: Resource, resultIcon: Resource) {
    Row({ space: 8 }) {
      Column({ space: 5 }) {
        Image(gestureIcon).width(48).height(48).objectFit(ImageFit.Contain)
          .backgroundColor('#E8F0FF').borderRadius(12).accessibilityLevel('no')
        Text(translate(action, this.uiLanguage)).fontSize(13).fontColor(this.primaryTextColor())
          .textAlign(TextAlign.Center).width('100%')
      }.layoutWeight(1)
      Text('→').fontSize(20).fontColor(this.secondaryTextColor()).accessibilityLevel('no')
      Column({ space: 5 }) {
        Image(resultIcon).width(48).height(48).objectFit(ImageFit.Contain)
          .padding(4).backgroundColor('#E8F0FF').borderRadius(12).accessibilityLevel('no')
        Text(translate(result, this.uiLanguage)).fontSize(13).fontColor(this.primaryTextColor())
          .textAlign(TextAlign.Center).width('100%')
      }.layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 10, bottom: 10 })
    .backgroundColor(this.isDarkMode ? '#26364E' : '#F3F7FD')
    .borderRadius(14)
    .accessibilityText(`${translate(action, this.uiLanguage)}，${translate(result, this.uiLanguage)}`)
  }

  @Builder
  buildVirtualMouseGuide() {
    Column({ space: 8 }) {
      Text(translate('虚拟鼠标', this.uiLanguage)).fontSize(15)
        .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD).fontColor(this.primaryTextColor()).width('100%')
      Text(translate('在“控 → 输入”中开启', this.uiLanguage))
        .fontSize(12).fontColor(this.secondaryTextColor()).width('100%')
      Row({ space: 6 }) {
        Column() { this.buildVirtualMouseGuidePart('左键') }.layoutWeight(1)
        Column({ space: 2 }) {
          this.buildVirtualMouseGuidePart('向上滚动')
          this.buildVirtualMouseGuidePart('中键')
          this.buildVirtualMouseGuidePart('向下滚动')
        }.layoutWeight(1)
        Column() { this.buildVirtualMouseGuidePart('右键') }.layoutWeight(1)
      }.width('100%').alignItems(VerticalAlign.Center)
      Text(translate('按住底部移动区：移动鼠标', this.uiLanguage))
        .fontSize(12).fontColor(this.primaryTextColor()).textAlign(TextAlign.Center)
        .width('100%').padding(8).backgroundColor(this.isDarkMode ? '#324967' : '#DCEBFF').borderRadius(9)
    }
    .width('100%').padding(12).backgroundColor(this.isDarkMode ? '#26364E' : '#F3F7FD').borderRadius(14)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  buildVirtualMouseGuidePart(label: string) {
    Text(translate(label, this.uiLanguage)).fontSize(12).fontColor(this.primaryTextColor())
      .textAlign(TextAlign.Center).width('100%')
      .padding({ left: 4, right: 4, top: 7, bottom: 7 })
      .backgroundColor(this.isDarkMode ? '#324967' : '#DCEBFF').borderRadius(8)
  }

  @Builder
  buildGestureHelpSection(title: string, icon: Resource, details: string) {
    Column({ space: 8 }) {
      Text(translate(title, this.uiLanguage))
        .fontSize(15)
        .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
        .fontColor(this.primaryTextColor())
        .width('100%')
      ForEach(translate(details, this.uiLanguage).split('\n'), (paragraph: string) => {
        Row({ space: 10 }) {
          Image(icon).width(38).height(38).padding(4).objectFit(ImageFit.Contain)
            .backgroundColor('#E8F0FF').borderRadius(10).accessibilityLevel('no')
          Text(paragraph)
            .fontSize(13)
            .fontColor(this.primaryTextColor())
            .layoutWeight(1)
        }
        .width('100%')
        .padding(10)
        .alignItems(VerticalAlign.Top)
        .backgroundColor(this.isDarkMode ? '#26364E' : '#F3F7FD')
        .borderRadius(14)
        .accessibilityText(paragraph)
      }, (paragraph: string, index: number) => `${index}-${paragraph}`)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  loadMobileActionsPreference(): void {
    // The peer platform is unknown until connected; restore visibility only
    // after it is confirmed as Android, without sending any remote actions.
    this.mobileActionsPreferred = this.peerPreferences?.get('show-mobile-actions') === '1';
    this.showMobileActions = false;
  }

  syncMobileActionsForPeer(isAndroid: boolean): void {
    this.isPeerAndroid = isAndroid;
    this.showMobileActions = isAndroid && this.mobileActionsPreferred && !this.fileOnly &&
      this.connectionStatus === ConnectionStatus.CONNECTED;
  }

  setMobileActionsVisible(visible: boolean): void {
    if (visible && (!this.isPeerAndroid || this.fileOnly || this.connectionStatus !== ConnectionStatus.CONNECTED)) return;
    this.mobileActionsPreferred = visible;
    this.showMobileActions = visible;
    let saved: boolean = this.peerPreferences?.set('show-mobile-actions', visible ? '1' : '0') ?? false;
    if (saved) saved = this.peerPreferences?.flush() ?? false;
    RustDeskNapi.appendDiagnosticLog('mobile-action', `panel_visible=${visible ? 1 : 0} saved=${saved ? 1 : 0}`);
    if (!saved) this.showFileToast('手机操作状态已切换，但设置未保存');
  }

  sendMobileAction(action: number, label: string): void {
    const result: number = RustDeskNapi.sendMobileAction(action);
    if (result !== 0) {
      this.showFileToast(`${label}发送失败 (${result})`);
      return;
    }
    RustDeskNapi.appendDiagnosticLog('mobile-action', `sent action=${action} label=${label}`);
  }

  getMobileActionsWidth(): number {
    const availableWidth: number = (this.pageWidth > 0 ? this.pageWidth : 360) - 16;
    return Math.min(this.isLargeLayout() ? 430 : 352, Math.max(272, availableWidth));
  }

  getMobileActionsHeight(): number {
    return this.getRemoteToolbarButtonHeight() + 14;
  }

  getMobileActionsBottomInset(): number {
    return this.isFullScreen ? 62 : 68;
  }

  getMobileActionsBaseX(): number {
    return Math.max(8, ((this.pageWidth > 0 ? this.pageWidth : 360) - this.getMobileActionsWidth()) / 2);
  }

  getMobileActionsBaseY(): number {
    const height: number = this.pageHeight > 0 ? this.pageHeight : 640;
    return Math.max(8, height - this.getMobileActionsHeight() - this.getMobileActionsBottomInset());
  }

  clampMobileActionsOffsetX(offset: number): number {
    const width: number = this.pageWidth > 0 ? this.pageWidth : 360;
    const baseX: number = this.getMobileActionsBaseX();
    const minOffset: number = 8 - baseX;
    const maxOffset: number = width - this.getMobileActionsWidth() - 8 - baseX;
    return Math.max(minOffset, Math.min(maxOffset, offset));
  }

  clampMobileActionsOffsetY(offset: number): number {
    const height: number = this.pageHeight > 0 ? this.pageHeight : 640;
    const baseY: number = this.getMobileActionsBaseY();
    const minOffset: number = 8 - baseY;
    const maxOffset: number = height - this.getMobileActionsHeight() - 8 - baseY;
    return Math.max(minOffset, Math.min(maxOffset, offset));
  }

  beginMobileActionsDrag(): void {
    this.mobileActionsDragStartX = this.clampMobileActionsOffsetX(this.mobileActionsOffsetX);
    this.mobileActionsDragStartY = this.clampMobileActionsOffsetY(this.mobileActionsOffsetY);
  }

  updateMobileActionsDrag(offsetX: number, offsetY: number): void {
    this.mobileActionsOffsetX = this.clampMobileActionsOffsetX(this.mobileActionsDragStartX + offsetX);
    this.mobileActionsOffsetY = this.clampMobileActionsOffsetY(this.mobileActionsDragStartY + offsetY);
  }

  @Builder
  buildMobileActionButton(label: string, action: number, danger: boolean = false) {
    Button(translate(label, this.uiLanguage))
      .layoutWeight(1)
      .constraintSize({ minHeight: this.getRemoteToolbarButtonHeight() })
      .padding({ left: 1, right: 1 })
      .fontSize(11)
      .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
      .fontColor(danger ? RustDeskTheme.ERROR : this.primaryTextColor())
      .backgroundColor(danger ? (this.isDarkMode ? RustDeskTheme.DANGER_SOFT_DARK : '#FFF3F3') :
        Color.Transparent)
      .borderRadius(9)
      .onClick(() => {
        this.sendMobileAction(action, label);
      })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 9, ButtonType.Capsule))
  }

  @Builder
  buildMobileActionsOverlay() {
    Row({ space: 2 }) {
      Text('⋮')
        .width(14)
        .fontSize(19)
        .fontColor(this.secondaryTextColor())
        .textAlign(TextAlign.Center)
      this.buildMobileActionButton('返回', MOBILE_ACTION_BACK)
      this.buildMobileActionButton('主页', MOBILE_ACTION_HOME)
      this.buildMobileActionButton('任务', MOBILE_ACTION_RECENTS)
      this.buildMobileActionButton('音量−', MOBILE_ACTION_VOLUME_DOWN)
      this.buildMobileActionButton('音量+', MOBILE_ACTION_VOLUME_UP)
      this.buildMobileActionButton('电源', MOBILE_ACTION_POWER, true)
      Button('⌄')
        .width(34)
        .height(this.getRemoteToolbarButtonHeight())
        .padding(0)
        .fontSize(20)
        .fontColor(this.primaryTextColor())
        .backgroundColor(this.mutedSurfaceColor())
        .borderRadius(9)
        .onClick(() => {
          this.setMobileActionsVisible(false);
        })
        .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 9, ButtonType.Capsule))
    }
    .width(this.getMobileActionsWidth())
    .height(this.getMobileActionsHeight())
    .padding({ left: 5, right: 5, top: 7, bottom: 7 })
    .backgroundColor(this.isDarkMode ? '#F21B2638' : '#F7FFFFFF')
    .border({ width: 1, color: this.isDarkMode ? '#805C93E6' : '#80518BDD' })
    .borderRadius(15)
    .shadow({ radius: 20, color: '#55000000', offsetX: 0, offsetY: 7 })
    .position({
      x: this.getMobileActionsBaseX() + this.clampMobileActionsOffsetX(this.mobileActionsOffsetX),
      y: this.getMobileActionsBaseY() + this.clampMobileActionsOffsetY(this.mobileActionsOffsetY)
    })
    .zIndex(50)
    .gesture(
      PanGesture({ fingers: 1, direction: PanDirection.All, distance: 4 })
        .onActionStart(() => {
          this.beginMobileActionsDrag();
        })
        .onActionUpdate((event: GestureEvent) => {
          this.updateMobileActionsDrag(event.offsetX, event.offsetY);
        })
    )
    .onHover((isHovering: boolean) => {
      this.handleNonRemoteHover(isHovering);
    })
  }

  @Builder
  buildInputModeChoice(mode: string, label: string) {
    Button() {
      Row({ space: 6 }) {
        this.buildInputModeIcon(mode, 20, this.inputMode === mode)
        Text(translate(label, this.uiLanguage))
          .fontSize(13)
          .fontWeight(this.inputMode === mode ? RustDeskTheme.FONT_WEIGHT_SEMI_BOLD : 500)
          .fontColor(this.inputMode === mode ? this.controlSelectedTextColor() : this.primaryTextColor())
      }
      .justifyContent(FlexAlign.Center)
    }
    .layoutWeight(1)
    .height(42)
    .backgroundColor(this.inputMode === mode ? this.controlSelectedBackgroundColor() : this.mutedSurfaceColor())
    .border({
      width: 1,
      color: this.inputMode === mode ? this.controlSelectedBorderColor() : this.themeBorderColor(),
    })
    .borderRadius(8)
    .onClick(() => {
      this.setInputMode(mode);
    })
        .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
  }

  @Builder
  buildKeyboardToolButton(label: string, buttonWidth: number, selected: boolean,
    danger: boolean, enabled: boolean, onClick: () => void, refocusAfterClick: boolean = true,
    orderKey: string = '', orderKind: string = 'keyboard') {
    // Keep physical key names (Home, End, Ctrl...) distinct from UI labels.
    Button(/[\u4e00-\u9fff]/.test(label) ? translate(label, this.uiLanguage) : label)
      .width(this.adaptiveToolbarButtonWidth(buttonWidth))
      .constraintSize({ minHeight: this.getKeyboardToolbarButtonHeight() })
      .padding({ left: 3, right: 3 })
      .fontSize(label === '←' || label === '↑' || label === '↓' || label === '→' ? 20 :
        (label === '释放' ? 11 : (label.length > 10 ? 10 : 12)))

      .fontWeight(this.keyboardToolSelected(label, selected) ? RustDeskTheme.FONT_WEIGHT_SEMI_BOLD : 500)
      .fontColor(danger ? RustDeskTheme.ERROR : (this.keyboardToolSelected(label, selected) ?
        this.controlSelectedTextColor() : this.primaryTextColor()))
      .backgroundColor(danger ? (this.isDarkMode ? RustDeskTheme.DANGER_SOFT_DARK : '#FFF1F2') :
        (this.keyboardToolSelected(label, selected) ? this.controlSelectedBackgroundColor() :
          (this.isDarkMode ? '#991C222D' : '#99F7F9FD')))
      .border({ width: 1, color: this.keyboardToolSelected(label, selected) ?
        this.controlSelectedBorderColor() : this.themeBorderColor() })
      .borderRadius(8)
      .enabled(enabled)
      .opacity(enabled ? 1 : 0.5)
      .focusable(false)
      .accessibilityText(translate(orderKey.length > 0 ? this.toolbarOrderLabel(orderKey) : label, this.uiLanguage))
      .gesture(LongPressGesture({ repeat: false, duration: 550 }).onAction(() => {
        if (orderKey.length > 0) this.openToolbarOrderEditor(orderKind, orderKey);
      }))
      .onClick(() => {
        onClick();
        if (refocusAfterClick) {
          this.refocusRemoteKeyboard();
        }
      })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 8, ButtonType.Capsule))
  }

  @Builder
  buildKeyboardToolbarItems(vertical: boolean) {
    ForEach(this.keyboardToolbarOrder, (item: string) => {
      this.buildKeyboardToolbarItem(item, vertical)
    }, (item: string) => `keyboard-${item}`)
  }

  @Builder
  buildKeyboardToolbarItem(item: string, vertical: boolean) {
    if (item === 'ctrl') {
      this.buildKeyboardToolButton('Ctrl', vertical ? 96 : this.keyboardMainButtonWidth(58, 46),
        this.virtualCtrlSelected, false, true, () => {
          this.toggleVirtualModifier(VIRTUAL_MODIFIER_CTRL);
        }, true, item)
    } else if (item === 'alt') {
      this.buildKeyboardToolButton('Alt', vertical ? 96 : this.keyboardMainButtonWidth(54, 44),
        this.virtualAltSelected, false, true, () => {
          this.toggleVirtualModifier(VIRTUAL_MODIFIER_ALT);
        }, true, item)
    } else if (item === 'shift') {
      this.buildKeyboardToolButton('Shift', vertical ? 96 : this.keyboardMainButtonWidth(62, 52),
        this.virtualShiftSelected, false, true, () => {
          this.toggleVirtualModifier(VIRTUAL_MODIFIER_SHIFT);
        }, true, item)
    } else if (item === 'meta') {
      this.buildKeyboardToolButton('Win/Cmd', vertical ? 96 : this.keyboardMainButtonWidth(76, 68),
        this.virtualMetaSelected, false, true, () => {
          this.toggleVirtualModifier(VIRTUAL_MODIFIER_META);
        }, true, item)
    } else if (item === 'function') {
      this.buildKeyboardToolButton('Fn', vertical ? 96 : this.keyboardMainButtonWidth(48, 42),
        this.showKeyboardFunctionKeys, false, true, () => {
          this.showKeyboardFunctionKeys = !this.showKeyboardFunctionKeys;
          if (this.showKeyboardFunctionKeys) this.showKeyboardMoreKeys = false;
        }, true, item)
    } else if (item === 'more') {
      this.buildKeyboardToolButton('更多', vertical ? 96 : this.keyboardMainButtonWidth(54, 46),
        this.showKeyboardMoreKeys, false, true, () => {
          this.showKeyboardMoreKeys = !this.showKeyboardMoreKeys;
          if (this.showKeyboardMoreKeys) this.showKeyboardFunctionKeys = false;
        }, true, item)
    } else if (item === 'release') {
      this.buildKeyboardToolButton('释放', vertical ? 96 : 48, false, false, true, () => {
        this.releaseVirtualModifiers();
      }, false, item)
    }
  }

  @Builder
  buildKeyboardSupplementalItems(vertical: boolean) {
    if (this.showKeyboardFunctionKeys) {
      if (vertical) {
        ForEach(this.makeFunctionKeyCodes(), (code: number) => {
          this.buildKeyboardToolButton(`F${code - 111}`, 96, false, false, true, () => {
            this.sendVirtualControlKey(code, `F${code - 111}`);
          })
        }, (code: number) => `function-${code}`)
      } else {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.makeFunctionKeyCodes(), (code: number) => {
              this.buildKeyboardToolButton(`F${code - 111}`, 48, false, false, true, () => {
                this.sendVirtualControlKey(code, `F${code - 111}`);
              })
            }, (code: number) => `function-${code}`)
          }
          .height(this.getKeyboardToolbarButtonHeight())
        }
        .width('100%').height(this.getKeyboardToolbarButtonHeight())
        .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      }
    }
    if (this.showKeyboardMoreKeys) {
      if (vertical) {
        this.buildKeyboardMoreItems(true)
      } else {
        Scroll() {
          Row({ space: 6 }) { this.buildKeyboardMoreItems(false) }
          .height(this.getKeyboardToolbarButtonHeight())
        }
        .width('100%').height(this.getKeyboardToolbarButtonHeight())
        .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      }
    }
  }

  @Builder
  buildKeyboardMoreItems(vertical: boolean) {
    ForEach(this.keyboardMoreOrder, (item: string) => {
      this.buildKeyboardMoreItem(item, vertical)
    }, (item: string) => `keyboard-more-${item}-${this.canSendCtrlAltDel ? 1 : 0}`)
  }

  @Builder
  buildKeyboardMoreItem(item: string, vertical: boolean) {
    if (item === 'Left') {
      this.buildKeyboardToolButton('←', vertical ? 96 : 48, false, false, true, () => {
        this.sendVirtualControlKey(37, 'Left');
      }, false, item, 'keyboardMore')
    } else if (item === 'Up') {
      this.buildKeyboardToolButton('↑', vertical ? 96 : 48, false, false, true, () => {
        this.sendVirtualControlKey(38, 'Up');
      }, false, item, 'keyboardMore')
    } else if (item === 'Down') {
      this.buildKeyboardToolButton('↓', vertical ? 96 : 48, false, false, true, () => {
        this.sendVirtualControlKey(40, 'Down');
      }, false, item, 'keyboardMore')
    } else if (item === 'Right') {
      this.buildKeyboardToolButton('→', vertical ? 96 : 48, false, false, true, () => {
        this.sendVirtualControlKey(39, 'Right');
      }, false, item, 'keyboardMore')
    } else if (item === 'Esc') {
    this.buildKeyboardToolButton('Esc', vertical ? 96 : 50, false, false, true, () => {
      this.sendVirtualControlKey(27, 'Esc');
    }, true, item, 'keyboardMore')
    } else if (item === 'Tab') {
    this.buildKeyboardToolButton('Tab', vertical ? 96 : 50, false, false, true, () => {
      this.sendVirtualControlKey(9, 'Tab');
    }, true, item, 'keyboardMore')
    } else if (item === 'Home') {
    this.buildKeyboardToolButton('Home', vertical ? 96 : 58, false, false, true, () => {
      this.sendVirtualControlKey(36, 'Home');
    }, true, item, 'keyboardMore')
    } else if (item === 'End') {
    this.buildKeyboardToolButton('End', vertical ? 96 : 50, false, false, true, () => {
      this.sendVirtualControlKey(35, 'End');
    }, true, item, 'keyboardMore')
    } else if (item === 'Ins') {
    this.buildKeyboardToolButton('Ins', vertical ? 96 : 48, false, false, true, () => {
      this.sendVirtualControlKey(45, 'Insert');
    }, true, item, 'keyboardMore')
    } else if (item === 'Del') {
    this.buildKeyboardToolButton('Del', vertical ? 96 : 48, false, false, true, () => {
      this.sendVirtualControlKey(46, 'Delete');
    }, true, item, 'keyboardMore')
    } else if (item === 'PgUp') {
    this.buildKeyboardToolButton('PgUp', vertical ? 96 : 58, false, false, true, () => {
      this.sendVirtualControlKey(33, 'PageUp');
    }, true, item, 'keyboardMore')
    } else if (item === 'PgDn') {
    this.buildKeyboardToolButton('PgDn', vertical ? 96 : 58, false, false, true, () => {
      this.sendVirtualControlKey(34, 'PageDown');
    }, true, item, 'keyboardMore')
    } else if (item === 'Ctrl+Shift+Esc') {
    this.buildKeyboardToolButton('Ctrl+Shift+Esc', vertical ? 96 : 112, false, false, true, () => {
      this.sendPresetShortcut(27, MODIFIER_MASK_CTRL | MODIFIER_MASK_SHIFT, 'Ctrl+Shift+Esc');
    }, false, item, 'keyboardMore')
    } else if (item === 'Ctrl+Shift+Del') {
    this.buildKeyboardToolButton('Ctrl+Shift+Del', vertical ? 96 : 112, false, false, true, () => {
      this.sendPresetShortcut(46, MODIFIER_MASK_CTRL | MODIFIER_MASK_SHIFT, 'Ctrl+Shift+Del');
    }, false, item, 'keyboardMore')
    } else if (item === 'Alt+F4') {
    this.buildKeyboardToolButton('Alt+F4', vertical ? 96 : 72, false, false, true, () => {
      this.sendPresetShortcut(115, MODIFIER_MASK_ALT, 'Alt+F4');
    }, false, item, 'keyboardMore')
    } else if (item === 'Ctrl+Alt+Del') {
    if (this.canSendCtrlAltDel) {
      this.buildKeyboardToolButton('Ctrl+Alt+Del', vertical ? 96 : 104, false, true, true, () => {
        this.sendCtrlAltDel();
      }, false, item, 'keyboardMore')
    }
    }
  }

  @Builder
  buildKeyboardShortcutOverlay() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.keyboardToolsCollapsed) {
        Button() {
          Row({ space: 3 }) {
            Text(translate('键', this.uiLanguage))
              .fontSize(16)
              .maxLines(1)
              .minFontSize(11)
              .maxFontSize(16)
              .heightAdaptivePolicy(TextHeightAdaptivePolicy.MIN_FONT_SIZE_FIRST)
              .fontWeight(RustDeskTheme.FONT_WEIGHT_SEMI_BOLD)
              .fontColor(this.controlSelectedTextColor())
            if (this.virtualCtrlSelected || this.virtualAltSelected ||
              this.virtualShiftSelected || this.virtualMetaSelected) {
              Circle().width(5).height(5).fill(this.controlSelectedTextColor())
            }
          }
        }
        .width(56)
        .height(this.getKeyboardToolsCollapsedSize())
        .padding(0)
        .backgroundColor(Color.Transparent)
        .borderRadius(16)
        .transition(this.floatingPanelTransition())
        .focusable(false)
        .gesture(PanGesture({ fingers: 1, direction: PanDirection.All, distance: 4 })
          .onActionStart(() => { this.beginKeyboardToolsDrag(); })
          .onActionUpdate((event: GestureEvent) => {
            this.updateKeyboardToolsDrag(event.offsetX, event.offsetY);
          })
          .onActionEnd(() => { this.finishKeyboardToolsDrag(); })
          .onActionCancel(() => { this.finishKeyboardToolsDrag(); }))
        .onClick(() => { this.setFloatingPanelCollapsed(true, false); })
        .onHover((isHovering: boolean) => { this.handleNonRemoteHover(isHovering); })
        .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 16, ButtonType.Capsule))
      } else if (this.isHandheldLandscape()) {
        Column({ space: 5 }) {
          Row({ space: 4 }) {
            this.buildFloatingDragHandle(true)
            Blank()
            this.buildFloatingCollapseButton(true)
          }
          .width('100%')
          .height(38)
          Scroll() {
            Column({ space: 6 }) {
              this.buildKeyboardToolbarItems(true)
              this.buildKeyboardSupplementalItems(true)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
          }
          .layoutWeight(1)
          .width('100%')
          .scrollable(ScrollDirection.Vertical)
          .scrollBar(BarState.Off)
        }
        .width(this.getKeyboardToolsWidth())
        .height(this.getKeyboardToolsHeight())
        .padding(8)
        .transition(this.floatingPanelTransition())
      } else {
        Column({ space: 6 }) {
          Row({ space: 4 }) {
            this.buildFloatingDragHandle(true)
            Scroll() {
              Row({ space: 6 }) {
                this.buildKeyboardToolbarItems(false)
              }
              .height(this.getKeyboardToolbarButtonHeight())
              .alignItems(VerticalAlign.Center)
            }
            .layoutWeight(1)
            .height(this.getKeyboardToolbarButtonHeight())
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            this.buildFloatingCollapseButton(true)
          }
          .width('100%')
          .height(this.getKeyboardToolbarButtonHeight())
          .alignItems(VerticalAlign.Center)
          this.buildKeyboardSupplementalItems(false)
        }
        .width(this.getKeyboardToolsWidth())
        .height(this.getKeyboardToolsHeight())
        .padding(8)
        .transition(this.floatingPanelTransition())
      }
    }
    .width(this.getKeyboardToolsCurrentWidth())
    .height(this.getKeyboardToolsCurrentHeight())
    .backgroundColor(this.isDarkMode ? '#A61B2638' : '#A6FFFFFF')
    .border({ width: 1, color: this.isDarkMode ? '#805C93E6' : '#80518BDD' })
    .borderRadius(16)
    .clip(true)
    .shadow({ radius: 12, color: '#26000000', offsetX: 0, offsetY: 4 })
    .position({ x: this.getKeyboardToolsX(), y: this.getKeyboardToolsY() })
    .zIndex(65)
  }

  @Builder
  buildKeyboardLauncher() {
    Button({ type: ButtonType.Normal }) {
      Image($r('app.media.keyboard_launcher'))
        .width(FLOATING_LAUNCHER_ICON_SIZE).height(FLOATING_LAUNCHER_ICON_SIZE)
        .fillColor(this.showKeyboardPanel ? this.controlSelectedTextColor() :
          (this.isDarkMode ? RustDeskTheme.CONTROL_ICON_DARK : RustDeskTheme.CONTROL_ICON))
        .hitTestBehavior(HitTestMode.None)
    }
    .id('remoteKeyboardLauncher')
    .width(FLOATING_LAUNCHER_WIDTH).height(FLOATING_LAUNCHER_HEIGHT).padding(0)
    .borderRadius(16)
    .backgroundColor(this.showKeyboardPanel ? this.controlSelectedBackgroundColor() :
      this.floatingLauncherBackgroundColor())
    .border({ width: 1, color: this.showKeyboardPanel ? this.controlSelectedBorderColor() :
      (this.isDarkMode ? '#805C93E6' : '#80518BDD') })
    .shadow({ radius: 10, color: '#26000000', offsetX: 0, offsetY: 3 })
    .focusable(false)
    .accessibilityText(translate(this.showKeyboardPanel ? '收起键盘' : '打开键盘', this.uiLanguage))
    .position({ x: this.getKeyboardLauncherDisplayX(), y: this.getKeyboardLauncherDisplayY() })
    .zIndex(70)
    .gesture(PanGesture({ fingers: 1, direction: PanDirection.All, distance: 6 })
      .onActionStart(() => {
        this.keyboardLauncherDragStartX = this.getKeyboardLauncherDisplayX() - this.getKeyboardLauncherBase(true);
        this.keyboardLauncherDragStartY = this.getKeyboardLauncherDisplayY() - this.getKeyboardLauncherBase(false);
      })
      .onActionUpdate((event: GestureEvent) => {
        this.keyboardLauncherOffsetX = this.clampKeyboardLauncherOffset(
          this.keyboardLauncherDragStartX + event.offsetX, true);
        this.keyboardLauncherOffsetY = this.clampKeyboardLauncherOffset(
          this.keyboardLauncherDragStartY + event.offsetY, false);
      }))
    .onClick(() => { this.toggleRemoteKeyboard(); })
    .onHover((isHovering: boolean) => { this.handleNonRemoteHover(isHovering); })
    .attributeModifier(new ButtonShapeModifier(this.roundedRectButtons, 16, ButtonType.Capsule))
  }

  floatingLauncherBackgroundColor(): ResourceColor {
    return this.isDarkMode ? '#D91B2638' : '#D9FFFFFF';
  }

  getKeyboardLauncherBase(horizontal: boolean): number {
    const width: number = this.pageWidth > 0 ? this.pageWidth : 360;
    const height: number = this.getKeyboardUsablePageHeight();
    if (horizontal) return Math.max(8, width - FLOATING_LAUNCHER_WIDTH - 12);
    return Math.max(8, height - (this.isHandheldLandscape() ? 118 : this.getRemoteToolbarHeight() + 78));
  }

  getKeyboardUsablePageHeight(): number {
    const measured: number = this.pageHeight > 0 ? this.pageHeight : 640;
    if (!this.showKeyboardPanel || this.keyboardLayoutHeight <= 0 || !(this.controlMenuKeyboardInset > 0)) return measured;
    return Math.max(1, Math.min(measured, this.keyboardLayoutHeight - this.controlMenuKeyboardInset));
  }

  clampKeyboardLauncherOffset(offset: number, horizontal: boolean): number {
    const dimension: number = horizontal ? (this.pageWidth > 0 ? this.pageWidth : 360) :
      this.getKeyboardUsablePageHeight();
    const size: number = horizontal ? FLOATING_LAUNCHER_WIDTH : FLOATING_LAUNCHER_HEIGHT;
    const base: number = this.getKeyboardLauncherBase(horizontal);
    return Math.max(8 - base, Math.min(Math.max(8, dimension - size - 8) - base, offset));
  }

  @Builder
  buildKeyboardCapture(captureGeneration: number) {
    TextInput({ text: this.keyboardInput, controller: this.remoteKeyboardController })
      .id('remoteKeyboardCapture')
      .width(2)
      .height(2)
      .padding(0)
      .fontSize(1)
      .fontColor(Color.Transparent)
      .caretColor(Color.Transparent)
      .backgroundColor(Color.Transparent)
      .border({ width: 0 })
      .opacity(0.01)
      .focusable(true)
      .defaultFocus(true)
      .enablePreviewText(true)
      .onEditChange((editing: boolean) => {
        if (!this.isCurrentKeyboardCapture(captureGeneration)) return;
        this.handleRemoteKeyboardEditingChange(editing);
      })
      .onKeyPreIme((event: KeyEvent) => {
        if (!this.isCurrentKeyboardCapture(captureGeneration)) return false;
        // Only navigation bypasses the hidden text field. Letters, Enter and
        // Backspace retain the IME's composition/commit path.
        if (!isNavigationControlKey(this.mapControlKeyCode(event.keyCode))) return false;
        return this.handleRemoteKey(event);
      })
      .onBlur(() => {
        if (!this.isCurrentKeyboardCapture(captureGeneration)) return;
        this.releaseRemoteNavigationKeys('keyboard_blur');
        this.keyboardComposing = false;
        this.keyboardSubmitPending = false;
        this.handleRemoteKeyboardEditingChange(false);
      })
      .onChange((value: string, previewText?: PreviewText) => {
        if (!this.isCurrentKeyboardCapture(captureGeneration)) return;
        this.handleDirectKeyboardChange(value, previewText);
      })
      .onPaste((value: string, event: PasteEvent) => {
        if (!this.isCurrentKeyboardCapture(captureGeneration)) return;
        this.handleRemoteKeyboardPaste(value, event);
      })
      .onSubmit((_key: EnterKeyType, event: SubmitEvent) => {
        if (!this.isCurrentKeyboardCapture(captureGeneration)) return;
        this.handleRemoteKeyboardSubmit(event);
      })
      .position({ x: 0, y: 0 })
  }

  gameConsoleWidth(): number {
    const expandedWidth = 248 + Math.max(0, this.uiFontScale - 1) * 50;
    const collapsedWidth = 146 + Math.max(0, this.uiFontScale - 1) * 28;
    return Math.max(1, Math.min(this.gameConsoleExpanded ? Math.min(320, expandedWidth) : Math.min(190, collapsedWidth), this.qualityViewportWidth));
  }

  gameConsoleMaxY(): number {
    const visibleHeight = this.gameConsoleExpanded ? Math.min(210, this.qualityViewportHeight) : Math.min(44, this.qualityViewportHeight);
    return Math.max(0, this.qualityViewportHeight - visibleHeight);
  }

  gameConsoleUseTwoColumns(): boolean {
    return this.gameConsoleWidth() >= 220 && this.uiFontScale <= 1.35;
  }

  toggleGameConsole(): void {
    if (this.gameScreenEditing || Date.now() - this.gameConsoleDragAt <= 250) return;
    try {
      this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
        this.gameConsoleExpanded = !this.gameConsoleExpanded;
      });
    } catch (_error) {
      this.gameConsoleExpanded = !this.gameConsoleExpanded;
    }
  }

  gameConsoleActionLabel(key: string): string {
    if (key === 'virtual') return '虚拟手柄';
    if (key === 'screen') return '屏幕按键';
    if (key === 'edit') return '编辑按键';
    return '相对鼠标';
  }

  gameConsoleActionAccessibility(key: string): string {
    if (key === 'virtual') return this.virtualGamepadEnabled ? '隐藏虚拟手柄' : '显示虚拟手柄';
    if (key === 'screen') return this.gameScreenEnabled ? '隐藏屏幕按键' : '显示屏幕按键';
    if (key === 'edit') return '编辑屏幕按键';
    return this.relativeMouseEnabled ? '关闭相对鼠标' : '开启相对鼠标';
  }

  gameConsoleActionIcon(key: string): Resource {
    if (key === 'virtual') return $r('app.media.game_console_gamepad');
    if (key === 'screen') return $r('app.media.game_console_keys');
    if (key === 'edit') return $r('app.media.game_console_edit');
    return $r('app.media.glass_mouse');
  }

  gameConsoleActionSelected(key: string): boolean {
    if (key === 'virtual') return this.virtualGamepadEnabled;
    if (key === 'screen') return this.gameScreenEnabled;
    return key === 'relative' && this.relativeMouseEnabled;
  }

  handleGameConsoleAction(key: string): void {
    if (key === 'virtual') this.setGamepadEnabled('virtual', !this.virtualGamepadEnabled);
    else if (key === 'screen') this.toggleGameScreenControls(!this.gameScreenEnabled);
    else if (key === 'edit') this.beginGameScreenEdit();
    else if (key === 'relative' && this.relativeMouseSupported) this.setRelativeMouse(!this.relativeMouseEnabled);
  }

  @Builder
  buildGameConsoleAction(key: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 5 }) {
        Image(this.gameConsoleActionIcon(key)).width(17).height(17).flexShrink(0)
          .fillColor(this.gameConsoleActionSelected(key) ? this.controlSelectedTextColor() :
            (this.isDarkMode ? RustDeskTheme.CONTROL_ICON_DARK : RustDeskTheme.CONTROL_ICON))
          .hitTestBehavior(HitTestMode.None)
        Text(translate(this.gameConsoleActionLabel(key), this.uiLanguage)).fontFamily(RemoteGlassStyle.FONT)
          .fontSize(12).minFontSize(10).maxFontSize(12).maxLines(2).wordBreak(WordBreak.BREAK_ALL)
          .heightAdaptivePolicy(TextHeightAdaptivePolicy.MAX_LINES_FIRST).layoutWeight(1)
          .fontWeight(this.gameConsoleActionSelected(key) ? 600 : 500)
          .fontColor(this.gameConsoleActionSelected(key) ? this.controlSelectedTextColor() : this.primaryTextColor())
      }.width('100%').alignItems(VerticalAlign.Center)
    }.id(`game-console-${key}`).layoutWeight(1).constraintSize({ minHeight: 42 })
      .padding({ left: 7, right: 7, top: 4, bottom: 4 }).focusable(false)
      .backgroundColor(this.gameConsoleActionSelected(key) ? this.controlSelectedBackgroundColor() :
        (this.isDarkMode ? RemoteGlassStyle.KEY_DARK : RemoteGlassStyle.KEY))
      .border({ width: 1, color: this.gameConsoleActionSelected(key) ? this.controlSelectedBorderColor() : this.themeBorderColor() })
      .borderRadius(10).enabled(key !== 'relative' || this.relativeMouseSupported)
      .opacity(key === 'relative' && !this.relativeMouseSupported ? 0.5 : 1)
      .accessibilityText(translate(this.gameConsoleActionAccessibility(key), this.uiLanguage))
      .onClick(() => { this.handleGameConsoleAction(key); })
  }

  @Builder
  buildGameConsole() {
    Column({ space: 5 }) {
      Row({ space: 4 }) {
        Text('⋮⋮').fontSize(16).fontColor(this.secondaryTextColor()).width(24).height(34).textAlign(TextAlign.Center)
          .gesture(PanGesture({ fingers: 1, direction: PanDirection.All, distance: 4 })
            .onActionStart(() => {
              this.gameConsoleDragX = Math.max(0, Math.min(this.gameConsoleX, this.qualityViewportWidth - this.gameConsoleWidth()));
              this.gameConsoleDragY = Math.max(0, Math.min(this.gameConsoleY, this.gameConsoleMaxY()));
            })
            .onActionUpdate((event: GestureEvent) => {
              this.gameConsoleX = Math.max(0, Math.min(this.qualityViewportWidth - this.gameConsoleWidth(), this.gameConsoleDragX + event.offsetX));
              this.gameConsoleY = Math.max(0, Math.min(this.gameConsoleMaxY(), this.gameConsoleDragY + event.offsetY));
              this.gameConsoleDragAt = Date.now();
            }))
        Image($r('app.media.game_console_gamepad')).width(19).height(19)
          .fillColor(this.isDarkMode ? RustDeskTheme.CONTROL_ICON_DARK : RustDeskTheme.CONTROL_ICON)
          .hitTestBehavior(HitTestMode.None)
        Text(translate('游戏', this.uiLanguage)).fontFamily(RemoteGlassStyle.FONT).fontColor(this.primaryTextColor())
          .fontSize(13).fontWeight(FontWeight.Bold).maxLines(1).minFontSize(10).maxFontSize(13).layoutWeight(1)
          .onClick(() => { this.toggleGameConsole(); })
        Button({ type: ButtonType.Normal }) {
          Image($r('app.media.glass_chevron')).width(16).height(16)
            .fillColor(this.isDarkMode ? RustDeskTheme.CONTROL_ICON_DARK : RustDeskTheme.CONTROL_ICON)
            .rotate({ angle: this.gameConsoleExpanded ? 90 : 270 }).hitTestBehavior(HitTestMode.None)
        }.id('game-console-collapse').width(32).height(34).padding(0).focusable(false)
          .backgroundColor(Color.Transparent).borderRadius(8).enabled(!this.gameScreenEditing)
          .accessibilityText(translate(this.gameConsoleExpanded ? '收起' : '展开', this.uiLanguage))
          .onClick(() => { this.toggleGameConsole(); })
      }.width('100%').constraintSize({ minHeight: 34 })
      if (this.gameConsoleExpanded) {
        Scroll() {
          Column({ space: 7 }) {
            Text(`${this.fpsText} · ${this.delayText} · ${this.routeText}`).fontFamily(RemoteGlassStyle.FONT)
              .fontSize(11).fontColor(this.secondaryTextColor()).width('100%').maxLines(2).wordBreak(WordBreak.BREAK_ALL)
            if (!this.gameScreenEditing) {
              if (this.gameConsoleUseTwoColumns()) {
                Row({ space: 6 }) { this.buildGameConsoleAction('virtual'); this.buildGameConsoleAction('screen'); }.width('100%')
                Row({ space: 6 }) { this.buildGameConsoleAction('edit'); this.buildGameConsoleAction('relative'); }.width('100%')
              } else {
                Row() { this.buildGameConsoleAction('virtual'); }.width('100%')
                Row() { this.buildGameConsoleAction('screen'); }.width('100%')
                Row() { this.buildGameConsoleAction('edit'); }.width('100%')
                Row() { this.buildGameConsoleAction('relative'); }.width('100%')
              }
              if (this.gameScreenConfig.profiles[this.gameScreenConfig.active].keys.length === 0) {
                Text(translate('当前方案没有屏幕按键，请先编辑并添加', this.uiLanguage))
                  .fontSize(11).fontColor(this.secondaryTextColor()).width('100%').wordBreak(WordBreak.BREAK_ALL)
              }
              if (!this.relativeMouseSupported) {
                Text(translate('当前远端不支持相对鼠标', this.uiLanguage)).fontSize(11)
                  .fontColor(this.secondaryTextColor()).width('100%').wordBreak(WordBreak.BREAK_ALL)
              }
              Row({ space: 6 }) {
                Text(translate('鼠标灵敏度', this.uiLanguage)).fontSize(11).fontColor(this.secondaryTextColor())
                  .layoutWeight(1).wordBreak(WordBreak.BREAK_ALL)
                Text(`${this.gameRelativeSensitivity}%`).fontSize(11).fontColor(this.secondaryTextColor())
              }.width('100%')
              Slider({ value: this.gameRelativeSensitivity, min: 25, max: 200, step: 5 }).width('100%').height(28)
                .onChange((value: number) => {
                  this.gameRelativeSensitivity = Math.round(value / 5) * 5;
                  this.peerPreferences?.set('game-relative-sensitivity', this.gameRelativeSensitivity.toString());
                })
              Button({ type: ButtonType.Normal }) {
                Row({ space: 7 }) {
                  Image($r('app.media.game_console_gamepad')).width(17).height(17)
                    .fillColor(this.isDarkMode ? RustDeskTheme.CONTROL_ICON_DARK : RustDeskTheme.CONTROL_ICON)
                    .hitTestBehavior(HitTestMode.None)
                  Text(translate('手柄映射设置', this.uiLanguage)).fontSize(12).fontColor(this.primaryTextColor())
                    .layoutWeight(1).wordBreak(WordBreak.BREAK_ALL).heightAdaptivePolicy(TextHeightAdaptivePolicy.MAX_LINES_FIRST)
                  Image($r('app.media.glass_chevron')).width(14).height(14).fillColor(this.secondaryTextColor())
                    .hitTestBehavior(HitTestMode.None)
                }.width('100%')
              }.id('game-console-mapping').width('100%').constraintSize({ minHeight: 42 }).padding({ left: 8, right: 8 })
                .backgroundColor(this.isDarkMode ? RemoteGlassStyle.KEY_DARK : RemoteGlassStyle.KEY)
                .border({ width: 1, color: this.themeBorderColor() }).borderRadius(10).focusable(false)
                .accessibilityText(translate('手柄映射设置', this.uiLanguage)).onClick(() => { this.openGamepadMappingDialog(); })
            } else {
              Text(translate('拖动按键调整位置，点击按键后修改', this.uiLanguage))
                .fontSize(11).fontColor(this.secondaryTextColor()).width('100%').wordBreak(WordBreak.BREAK_ALL)
              Select(this.gameScreenConfig.profiles.map((profile): SelectOption => ({ value: profile.name })))
                .selected(this.gameScreenConfig.active).value(this.gameScreenConfig.profiles[this.gameScreenConfig.active].name)
                .fontColor(this.primaryTextColor()).backgroundColor(this.isDarkMode ? RemoteGlassStyle.KEY_DARK : RemoteGlassStyle.KEY)
                .width('100%').onSelect((index: number) => {
                  if (index >= 0 && index < 3) { this.gameScreenConfig.active = index; this.gameScreenSelected = -1; this.screenGameClone(); }
                })
              TextInput({ text: this.gameScreenConfig.profiles[this.gameScreenConfig.active].name, placeholder: translate('方案名称', this.uiLanguage) })
                .fontColor(this.primaryTextColor()).placeholderColor(this.secondaryTextColor())
                .backgroundColor(this.isDarkMode ? RemoteGlassStyle.KEY_DARK : RemoteGlassStyle.KEY)
                .width('100%').height(36).maxLength(16).onChange((value: string) => {
                  const name: string = value.trim();
                  this.gameScreenConfig.profiles[this.gameScreenConfig.active].name = name || `方案 ${this.gameScreenConfig.active + 1}`;
                })
              if (this.gameScreenConfig.profiles[this.gameScreenConfig.active].keys.length === 0) {
                Button(translate('加载默认按键', this.uiLanguage)).fontSize(11).width('100%')
                  .fontColor(this.primaryTextColor()).backgroundColor(this.isDarkMode ? RemoteGlassStyle.KEY_DARK : RemoteGlassStyle.KEY)
                  .border({ width: 1, color: this.themeBorderColor() }).borderRadius(9)
                  .onClick(() => { this.loadDefaultGameScreenKeys(); })
              }
              Row({ space: 5 }) {
                Button(translate('添加按键', this.uiLanguage)).fontSize(11).layoutWeight(1)
                  .fontColor(this.primaryTextColor()).backgroundColor(this.isDarkMode ? RemoteGlassStyle.KEY_DARK : RemoteGlassStyle.KEY)
                  .border({ width: 1, color: this.themeBorderColor() }).borderRadius(9).onClick(() => { this.addGameScreenKey(); })
                Button(translate('删除', this.uiLanguage)).fontSize(11).layoutWeight(1).enabled(this.gameScreenSelected >= 0)
                  .fontColor(this.primaryTextColor()).backgroundColor(this.isDarkMode ? RemoteGlassStyle.KEY_DARK : RemoteGlassStyle.KEY)
                  .border({ width: 1, color: this.themeBorderColor() }).borderRadius(9)
                  .onClick(() => {
                    const profile = this.gameScreenConfig.profiles[this.gameScreenConfig.active];
                    profile.keys = profile.keys.filter((key: ScreenGameKey) => key.id !== this.gameScreenSelected);
                    this.gameScreenSelected = -1; this.screenGameClone();
                  })
              }.width('100%')
              if (this.screenGameSelectedKey()) {
                Text(translate('按键功能', this.uiLanguage)).fontSize(11).fontColor(this.primaryTextColor()).width('100%')
                Select(GAMEPAD_TARGETS.filter((target: GamepadTarget) => target.value !== 'none')
                  .map((target: GamepadTarget): SelectOption => ({ value: translate(target.label, this.uiLanguage) })))
                  .value(translate(GAMEPAD_TARGETS.find((target: GamepadTarget) => target.value === this.screenGameSelectedKey()?.target)?.label ?? '', this.uiLanguage))
                  .fontColor(this.primaryTextColor()).backgroundColor(this.isDarkMode ? RemoteGlassStyle.KEY_DARK : RemoteGlassStyle.KEY)
                  .width('100%').onSelect((index: number) => {
                    const key: ScreenGameKey | undefined = this.screenGameSelectedKey();
                    const choices: GamepadTarget[] = GAMEPAD_TARGETS.filter((target: GamepadTarget) => target.value !== 'none');
                    if (key && index >= 0 && index < choices.length) { key.target = choices[index].value; this.screenGameClone(); }
                  })
                Text(translate(`大小 ${this.screenGameSelectedKey()?.size ?? 52}`, this.uiLanguage)).fontSize(11).fontColor(this.primaryTextColor()).width('100%')
                Slider({ value: this.screenGameSelectedKey()?.size ?? 52, min: 36, max: 100, step: 1 }).width('100%')
                  .onChange((value: number) => { const key: ScreenGameKey | undefined = this.screenGameSelectedKey();
                    if (key) { key.size = Math.round(value); this.screenGameClone(); } })
                Text(translate(`不透明度 ${this.screenGameSelectedKey()?.opacity ?? 70}%`, this.uiLanguage)).fontSize(11).fontColor(this.primaryTextColor()).width('100%')
                Slider({ value: this.screenGameSelectedKey()?.opacity ?? 70, min: 20, max: 100, step: 1 }).width('100%')
                  .onChange((value: number) => { const key: ScreenGameKey | undefined = this.screenGameSelectedKey();
                    if (key) { key.opacity = Math.round(value); this.screenGameClone(); } })
              }
              Row({ space: 5 }) {
                Button(translate('取消', this.uiLanguage)).fontSize(11).layoutWeight(1)
                  .fontColor(this.primaryTextColor()).backgroundColor(this.isDarkMode ? RemoteGlassStyle.KEY_DARK : RemoteGlassStyle.KEY)
                  .border({ width: 1, color: this.themeBorderColor() }).borderRadius(9).onClick(() => { this.finishGameScreenEdit(false); })
                Button(translate('保存', this.uiLanguage)).fontSize(11).layoutWeight(1)
                  .fontColor(this.controlSelectedTextColor()).backgroundColor(this.controlSelectedBackgroundColor())
                  .border({ width: 1, color: this.controlSelectedBorderColor() }).borderRadius(9).onClick(() => { this.finishGameScreenEdit(true); })
              }.width('100%')
            }
          }.width('100%')
        }.width('100%').constraintSize({ maxHeight: Math.max(1, this.qualityViewportHeight -
          Math.max(0, Math.min(this.gameConsoleY, this.gameConsoleMaxY())) - 52) })
          .scrollBar(BarState.Auto)
      }
    }.id('game-console').width(this.gameConsoleWidth()).padding(8)
      .backgroundColor(this.isDarkMode ? '#A61B2638' : '#A6FFFFFF')
      .backgroundBlurStyle(BlurStyle.COMPONENT_ULTRA_THIN, { colorMode: this.isDarkMode ? ThemeColorMode.DARK :
        ThemeColorMode.LIGHT, adaptiveColor: AdaptiveColor.DEFAULT, scale: 0.35 })
      .border({ width: 1, color: this.isDarkMode ? '#805C93E6' : '#80518BDD' }).borderRadius(16)
      .shadow({ radius: 12, color: '#26000000', offsetX: 0, offsetY: 4 })
      .position({ x: Math.max(0, Math.min(this.gameConsoleX, this.qualityViewportWidth - this.gameConsoleWidth())),
        y: Math.max(0, Math.min(this.gameConsoleY, this.gameConsoleMaxY())) })
      .zIndex(45).hitTestBehavior(HitTestMode.Default)
      .onHover((hovered: boolean) => { this.handleNonRemoteHover(hovered); })
  }

  @Builder
  buildDraggableQualityMonitor() {
    Scroll() {
      if (this.showQualityMonitor) {
        this.buildStatsPanel();
      } else {
        this.buildStatsPanelRestoreButton();
      }
    }
    .width(this.getQualityMonitorWidth())
    .height(this.getQualityMonitorHeight())
    .scrollBar(BarState.Off)
    .scrollable(this.showQualityMonitor ? ScrollDirection.Vertical : ScrollDirection.None)
    .clip(true)
    .borderRadius(this.showQualityMonitor ? 6 : 15)
    .position({ x: this.getQualityMonitorX(), y: this.getQualityMonitorY() })
    .zIndex(40)
    .gesture(PanGesture({ fingers: 1, direction: PanDirection.All, distance: 6 })
      .onActionStart(() => {
        this.qualityDragStartX = this.getQualityMonitorX();
        this.qualityDragStartY = this.getQualityMonitorY();
        this.qualityLastDragAt = Date.now();
      })
      .onActionUpdate((event: GestureEvent) => {
        this.updateQualityMonitorDrag(event.offsetX, event.offsetY);
      })
      .onActionEnd(() => { this.qualityLastDragAt = Date.now(); })
      .onActionCancel(() => { this.qualityLastDragAt = Date.now(); }))
  }

  getQualityMonitorWidth(): number {
    const scale = Number.isFinite(this.uiFontScale) ? Math.max(1, this.uiFontScale) : 1;
    return Math.min(380, (this.showQualityMonitor ? 194 : 64) * scale,
      Math.max(1, this.qualityViewportWidth - 16));
  }

  getQualityMonitorHeight(): number {
    const scale = Number.isFinite(this.uiFontScale) ? Math.max(1, this.uiFontScale) : 1;
    return Math.min((this.showQualityMonitor ? 212 : 30) * scale,
      Math.max(1, this.qualityViewportHeight - 16));
  }

  getQualityMonitorX(): number {
    const max: number = Math.max(0, this.qualityViewportWidth - this.getQualityMonitorWidth() - 8);
    return Math.max(Math.min(8, max), Math.min(max,
      this.qualityMonitorX < 0 ? (this.isFullScreen && !this.isHandheldDevice() ? 8 : max - 2) :
        this.qualityMonitorX));
  }

  getQualityMonitorY(): number {
    const max: number = Math.max(0, this.qualityViewportHeight - this.getQualityMonitorHeight() - 8);
    return Math.max(Math.min(8, max), Math.min(max,
      this.qualityMonitorY < 0 ? (this.isFullScreen ? 58 : 10) : this.qualityMonitorY));
  }

  updateQualityMonitorDrag(x: number, y: number): void {
    this.qualityMonitorX = Math.max(0, this.qualityDragStartX + x);
    this.qualityMonitorY = Math.max(0, this.qualityDragStartY + y);
    this.qualityMonitorX = this.getQualityMonitorX();
    this.qualityMonitorY = this.getQualityMonitorY();
    this.qualityLastDragAt = Date.now();
  }

  setQualityMonitorExpanded(expanded: boolean): void {
    if (Date.now() - this.qualityLastDragAt < 250) return;
    this.qualityMonitorX = this.getQualityMonitorX();
    this.qualityMonitorY = this.getQualityMonitorY();
    this.showQualityMonitor = expanded;
  }

  @Builder
  buildStatsPanel() {
    Column({ space: 2 }) {
      Row() {
        Text(translate('连接信息', this.uiLanguage))
          .fontSize(11)
          .fontWeight(600)
          .fontColor('#FFF2F2F2')
        Blank()
        Text('×')
          .width(24)
          .height(22)
          .fontSize(18)
          .fontColor('#FFD2D2D2')
          .textAlign(TextAlign.Center)
          .borderRadius(11)
          .onClick(() => {
            this.setQualityMonitorExpanded(false);
          })
      }
      .width('100%')
      .constraintSize({ minHeight: 22 })

      ConnectionQualityRow({ label: '画面接收速率', value: this.speedText })
      ConnectionQualityRow({ label: '实际帧率', value: this.fpsText })
      ConnectionQualityRow({ label: '请求帧率', value: this.requestedFpsText })
      ConnectionQualityRow({ label: '请求码率比例', value: this.requestedBitrateText })
      if (this.gameModeEnabled && !this.highPerformanceEnabled) {
        ConnectionQualityRow({ label: '游戏目标帧率', value: this.gameModeEffectiveFps > 0 ? `${this.gameModeEffectiveFps} FPS` : '-' })
      }
      ConnectionQualityRow({ label: '延迟', value: this.delayText, valueColor: this.delayTextColor() })
      ConnectionQualityRow({ label: '连接', value: this.routeText })
      if (this.gameModeEnabled) {
        ConnectionQualityRow({ label: '游戏链路策略', value: this.gameTransportText })
      }
      ConnectionQualityRow({ label: '远端目标码率', value: this.targetBitrateText })
      ConnectionQualityRow({ label: '编码', value: this.codecNameText })
      ConnectionQualityRow({ label: '解码', value: this.decoderText })
      ConnectionQualityRow({ label: '动态范围', value: this.hdrText })
      ConnectionQualityRow({ label: '安全', value: this.securityText(), valueColor: this.securityTextColor() })
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 8, bottom: 8 })
    .backgroundColor('#96000000')
    .borderRadius(6)
    .zIndex(40)
  }

  @Builder
  buildStatsPanelRestoreButton() {
    Row({ space: 4 }) {
      Text('ⓘ')
        .fontSize(13)
        .fontColor('#FFF2F2F2')
      Text(translate('信息', this.uiLanguage))
        .fontSize(11)
        .fontColor('#FFF2F2F2')
    }
    .constraintSize({ minHeight: 30 })
    .width('100%')
    .padding({ left: 10, right: 10 })
    .backgroundColor('#80000000')
    .borderRadius(15)
    .zIndex(40)
    .onClick(() => {
      this.setQualityMonitorExpanded(true);
    })
  }

  delayTextColor(): ResourceColor {
    if (this.delayMs <= 0) return Color.White
    if (this.delayMs < 80) return '#FF5DDF91'
    if (this.delayMs <= 180) return '#FFFFC857'
    return '#FFFF6B6B'
  }

  securityText(): string {
    if (this.peerSecurityState === 1) return '端到端加密'
    if (this.peerSecurityState === 2) return '未加密'
    if (this.peerSecurityState === 3) return '验证失败'
    return '检测中'
  }

  securityTextColor(): ResourceColor {
    if (this.peerSecurityState === 1) return '#FF5DDF91'
    if (this.peerSecurityState === 2 || this.peerSecurityState === 3) return '#FFFFC857'
    return Color.White
  }

  cursorOverlayScale(): ScaleOptions {
    // The canvas still projects the cursor's location. Cancel its zoom only
    // on the artwork, with the actual click hotspot as the fixed point.
    const inverseZoom: number = 1 / Math.max(0.01, this.zoomScale);
    return { x: inverseZoom, y: inverseZoom, centerX: this.cursorHotspotX, centerY: this.cursorHotspotY };
  }

  @Builder
  buildCursorOverlay() {
    if (this.cursorPixelMap !== undefined) {
      Image(this.cursorPixelMap)
        .width(this.cursorImageWidth)
        .height(this.cursorImageHeight)
        .objectFit(ImageFit.Fill)
        .interpolation(ImageInterpolation.None)
        .zIndex(11)
        .hitTestBehavior(HitTestMode.None)
        .position({ x: this.cursorX, y: this.cursorY })
        .scale(this.cursorOverlayScale())
    } else {
      // The path starts at (1,1) inside this viewport, without Stack centering.
      Shape() {
        Path()
          .commands('M 1 1 L 1 21 L 6.5 15.5 L 10.5 24 L 14 22.2 L 10 14.5 L 18 14.5 Z')
          .fill(Color.White)
          .stroke('#E6000000')
          .strokeWidth(1.4)
          .hitTestBehavior(HitTestMode.None)
      }
      .viewPort({ x: 0, y: 0, width: FALLBACK_CURSOR_WIDTH, height: FALLBACK_CURSOR_HEIGHT })
      .width(FALLBACK_CURSOR_WIDTH)
      .height(FALLBACK_CURSOR_HEIGHT)
      .zIndex(11)
      .hitTestBehavior(HitTestMode.None)
      .position({ x: this.cursorX, y: this.cursorY })
      .scale(this.cursorOverlayScale())
    }
  }

  togglePictureInPicture(): void {
    if (!this.pictureInPicture || this.isLeavingAfterDisconnect ||
      this.connectionStatus !== ConnectionStatus.CONNECTED || this.fullscreenTransitioning || this.immersiveWindowTransitioning) return;
    if (this.pipPhase === 'active') {
      this.pictureInPicture.stop();
      return;
    }
    if (this.pipPhase !== 'idle' || !this.hasVideo || this.fileOnly) return;
    if (this.clipboardShortcutActive) this.cancelClipboardShortcut();
    this.closeRemoteKeyboard();
    this.releaseHeldMouseButtons('pip');
    this.releaseVirtualMouseButtons();
    this.releaseRemoteNavigationKeys('pip');
    ConnectionService.releaseModifiers();
    this.cancelActiveTouchGesture();
    this.stopEdgeAutoPan();
    this.pointerOverRemoteViewport = false;
    this.setSystemPointerHidden(false);
    if (this.surfaceRebindTimer !== -1) {
      clearTimeout(this.surfaceRebindTimer);
      this.surfaceRebindTimer = -1;
      // A pending resize may already have paused the render writer.
      this.rebindSurfaceAfterLayoutChange();
    }
    this.pictureInPicture.start(getContext(this) as common.UIAbilityContext,
      this.xComponentController, this.remoteWidth, this.remoteHeight);
  }

  restoreSurfaceAfterPictureInPicture(): void {
    // Closing PiP is not disconnecting. Restore only after the system has
    // returned the XComponent; never steal it from a newer PiP request.
    const generation = this.videoSessionGeneration;
    const display = this.currentDisplay;
    setTimeout(() => {
      if (!this.videoTaskCurrent(generation, display) || RemoteSessionBackgroundTask.isAppBackground()) return;
      this.surfaceId = this.readCurrentSurfaceId();
      this.scheduleSurfaceRebindIfSizeChanged(true);
      this.requestVideoRefreshAfterSurfaceRebind();
      this.startFramePolling();
      RustDeskNapi.appendDiagnosticLog('pip', 'main_surface_restored');
    }, 180);
  }

  enterFullScreen(): void {
    if (this.isFullScreen || this.fullscreenTransitioning) return;
    this.releaseRemoteNavigationKeys('fullscreen');
    this.resetKeyboardCaptureBuffer();
    this.showKeyboardPanel = false;
    this.restoreKeyboardAvoidMode();
    this.showGestureHelp = false;
    this.requestFullscreen(true);
  }

  exitFullScreen(): void {
    if (!this.isFullScreen || this.fullscreenTransitioning) return;
    this.closeRemoteKeyboard();
    this.requestFullscreen(false);
  }

  requestFullscreen(enabled: boolean): void {
    if (this.desktopWindowAdjusting) return;
    if (this.pipSurfaceOwned) return;
    if (this.immersiveWindowTransitioning) return;
    if (this.fullscreenTransitioning || !this.remotePageVisible || this.isLeavingAfterDisconnect ||
      this.isFullScreen === enabled) return;
    const previous = this.isFullScreen;
    const requestId = ++this.fullscreenRequestId;
    const started = Date.now();
    this.fullscreenTransitioning = true;
    this.isFullScreen = enabled;
    RustDeskNapi.appendDiagnosticLog('fullscreen',
      `switch_requested id=${requestId} from=${previous} to=${enabled} viewport=${Math.round(this.componentWidth)}x${Math.round(this.componentHeight)}`);
    RemoteFullscreenPolicy.apply(enabled).then(() => {
      if (requestId !== this.fullscreenRequestId || !this.remotePageVisible || this.isLeavingAfterDisconnect) return;
      RustDeskNapi.appendDiagnosticLog('fullscreen',
        `switch_completed id=${requestId} enabled=${enabled} elapsed_ms=${Date.now() - started} surface=${Math.round(this.getDisplayWidth())}x${Math.round(this.getDisplayHeight())}`);
      this.scheduleSurfaceRebindIfSizeChanged();
    }).catch((error: BusinessError) => {
      if (requestId !== this.fullscreenRequestId || !this.remotePageVisible || this.isLeavingAfterDisconnect) return;
      this.isFullScreen = previous;
      RustDeskNapi.appendDiagnosticLog('fullscreen',
        `switch_failed id=${requestId} restored=${previous} code=${error.code ?? -1} elapsed_ms=${Date.now() - started}`);
      this.showFileToast('全屏切换失败，请稍后重试');
    }).finally(() => {
      if (requestId === this.fullscreenRequestId) this.fullscreenTransitioning = false;
    });
  }

  restoreFullscreenOnLeave(): void {
    if (!this.isFullScreen && !this.fullscreenTransitioning) return;
    ++this.fullscreenRequestId;
    this.isFullScreen = false;
    this.fullscreenTransitioning = false;
    RustDeskNapi.appendDiagnosticLog('fullscreen', 'leave_restore_requested');
    // Queued after any in-flight operation. Never roll cleanup back to fullscreen.
    RemoteFullscreenPolicy.apply(false, false).then(() => {
      RustDeskNapi.appendDiagnosticLog('fullscreen', 'leave_restore_completed');
    }).catch((error: BusinessError) => {
      RustDeskNapi.appendDiagnosticLog('fullscreen', `leave_restore_failed code=${error.code ?? -1}`);
    });
  }

  @Builder
  buildDisplaySwitcher() {
    if (this.displayCount > 1) {
      Row({ space: 6 }) {
        ForEach(this.makeDisplayIndexes(), (display: number) => {
          Button(translate(`屏幕 ${display + 1}`, this.uiLanguage))
            .constraintSize({ minHeight: 34 })
            .fontSize(12)
            .fontColor(display === this.currentDisplay ? this.controlSelectedTextColor() : Color.White)
            .backgroundColor(display === this.currentDisplay ?
              this.controlSelectedBackgroundColor() : '#80000000')
            .border({
              width: 1,
              color: display === this.currentDisplay ? this.controlSelectedBorderColor() : '#66FFFFFF',
            })
            .borderRadius(17)
            .onClick(() => {
              this.requestDisplaySwitch(display);
            })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons, 17, ButtonType.Capsule))
        })
      }
      .padding(6)
      .backgroundColor('#99000000')
      .borderRadius(22)
      .margin({ top: 6, bottom: 6 });
    }
  }

  resetToolbarTimer(): void {
    if (this.toolbarTimer !== -1) { clearTimeout(this.toolbarTimer); }
    this.toolbarOpacity = 1.0;
    this.showToolbar = true;
  }

  isLargeLayout(): boolean {
    return this.pageWidth >= 840;
  }

  isHandheldDevice(): boolean {
    return deviceInfo.deviceType === 'phone' || deviceInfo.deviceType === 'tablet';
  }

  isHandheldLandscape(): boolean {
    const height: number = this.showKeyboardPanel && this.keyboardLayoutHeight > 0 ?
      this.keyboardLayoutHeight : this.pageHeight;
    return this.isHandheldDevice() && this.pageWidth > height && height > 0;
  }

  getRemoteCanvasHeight(): number | string {
    if (this.foldHoverTop > 0) return '100%';
    return this.keyboardViewportHeight > 0 ? this.keyboardViewportHeight : '100%';
  }

  snapshotRemoteKeyboardViewport(): void {
    this.keyboardLayoutWidth = this.pageWidth;
    this.keyboardLayoutHeight = this.pageHeight;
    this.keyboardViewportHeight = this.isHandheldDevice() ?
      (this.componentHeight > 0 ? this.componentHeight : this.pageHeight) : 0;
    this.keyboardManualPan = false;
    this.keyboardManualShiftY = 0;
    this.selectKeyboardInputAnchor();
    this.keyboardWindowWidth = 0;
    this.keyboardWindowHeight = 0;
    try {
      const rect = this.remoteKeyboardWindow?.getWindowProperties().windowRect;
      if (rect && rect.width > 0 && rect.height > 0) {
        this.keyboardWindowWidth = rect.width;
        this.keyboardWindowHeight = rect.height;
      }
    } catch (_e) {
      // Width-based invalidation still works if the window has been destroyed.
    }
  }

  hasKeyboardViewportSizeChanged(): boolean {
    if (!this.showKeyboardPanel || this.keyboardLayoutWidth <= 0) return false;
    if (Math.abs(this.pageWidth - this.keyboardLayoutWidth) > 32) return true;
    if (this.keyboardWindowWidth <= 0 || this.keyboardWindowHeight <= 0) return false;
    try {
      const rect = this.remoteKeyboardWindow?.getWindowProperties().windowRect;
      return !!rect && rect.width > 0 && rect.height > 0 &&
        (Math.abs(rect.width - this.keyboardWindowWidth) > 8 ||
          Math.abs(rect.height - this.keyboardWindowHeight) > 8);
    } catch (_e) {
      return false;
    }
  }

  rememberKeyboardInputAnchor(remoteX: number, remoteY: number, completed: boolean): void {
    // Store the actual dispatched click, independently of cursor echoes/hover.
    // Relative input does not give us an authoritative absolute click position.
    if (this.relativeMouseEnabled || this.remoteWidth <= 0 || this.remoteHeight <= 0 ||
      !Number.isFinite(remoteX) || !Number.isFinite(remoteY) || remoteX < 0 || remoteY < 0 ||
      remoteX >= this.remoteWidth || remoteY >= this.remoteHeight) return;
    this.keyboardInputAnchor = { x: remoteX, y: remoteY, width: this.remoteWidth, height: this.remoteHeight,
      display: this.currentDisplay, time: Date.now() };
    // Never shift between down and up: the release must hit the same content.
    if (completed && this.showKeyboardPanel) {
      this.selectKeyboardInputAnchor();
      this.keyboardManualPan = false;
      this.traceRemoteKeyboardState('input_anchor_updated');
    }
  }

  clearKeyboardInputAnchor(reason: string): void {
    const hadAnchor: boolean = this.keyboardInputAnchor !== undefined || this.keyboardFocusAvailable;
    this.keyboardInputAnchor = undefined;
    this.keyboardFocusAvailable = false;
    this.keyboardFocusSource = 'visible_bottom';
    this.keyboardManualPan = false;
    this.keyboardManualShiftY = 0;
    if (this.viewportPanFramePending) this.discardViewportPanFrame();
    if (hadAnchor) RustDeskNapi.appendDiagnosticLog('input-keyboard', `anchor_reset reason=${reason}`);
  }

  selectKeyboardInputAnchor(): void {
    const anchor = this.keyboardInputAnchor;
    const clicked: boolean = anchor !== undefined && anchor.width === this.remoteWidth &&
      anchor.height === this.remoteHeight && anchor.display === this.currentDisplay;
    const knownPointer: boolean = this.pointerInitialized &&
      (this.hasAuthoritativeRemoteCursor || this.lastLocalPointerInputAt > 0) &&
      Number.isFinite(this.lastAbsX) && Number.isFinite(this.lastAbsY) &&
      this.lastAbsX >= 0 && this.lastAbsX < this.remoteWidth && this.lastAbsY >= 0 && this.lastAbsY < this.remoteHeight;
    this.keyboardFocusAvailable = !this.relativeMouseEnabled && this.remoteWidth > 0 && this.remoteHeight > 0 &&
      (clicked || knownPointer);
    this.keyboardFocusSource = this.keyboardFocusAvailable ? (clicked ? 'last_click' : 'pointer') : 'visible_bottom';
    this.keyboardFocusRemoteX = this.keyboardFocusAvailable ? Math.max(0, Math.min(this.remoteWidth - 1,
      clicked && anchor ? anchor.x : this.lastAbsX)) : 0;
    this.keyboardFocusRemoteY = this.keyboardFocusAvailable ? Math.max(0, Math.min(this.remoteHeight - 1,
      clicked && anchor ? anchor.y : this.lastAbsY)) : 0;
  }

  getKeyboardAvoidance(): KeyboardAvoidanceInfo {
    const result: KeyboardAvoidanceInfo = { shiftY: 0, visibleHeight: 0, hiddenHeight: 0, maxManualLift: 0, focusY: 0,
      source: 'none', reason: 'inactive' };
    if (!this.showKeyboardPanel || !this.isHandheldDevice() || this.keyboardViewportHeight <= 0 ||
      !Number.isFinite(this.qualityViewportHeight) || this.qualityViewportHeight <= 0) return result;
    const visibleHeight: number = Math.min(this.qualityViewportHeight, this.getKeyboardViewportMaxHeight());
    const hiddenHeight: number = Math.max(0, this.keyboardViewportHeight - visibleHeight);
    result.visibleHeight = visibleHeight;
    result.hiddenHeight = hiddenHeight;
    result.reason = 'no_occlusion';
    if (hiddenHeight <= 0.5) return result;
    const bottom: number = this.remotePointToVisual(0, this.remoteHeight).y;
    // Manual adjustment must also reach content below the old viewport when
    // zoomed, while remaining temporary and never moving below the original Y.
    result.maxManualLift = Math.max(hiddenHeight, Number.isFinite(bottom) ? bottom - visibleHeight : 0);
    if (this.keyboardManualPan) {
      result.source = 'manual';
      result.reason = 'user_pan';
      result.shiftY = Math.max(-result.maxManualLift, Math.min(0, this.keyboardManualShiftY));
      return result;
    }
    // Without an input anchor, reveal the bottom of the currently visible
    // picture. Assuming the canvas centre was the caret produced only -11vp
    // for the reported 742vp canvas / 334vp IME, leaving lower inputs hidden.
    let focusY: number = Math.max(0, Math.min(this.keyboardViewportHeight, bottom));
    result.source = 'visible_bottom';
    result.reason = 'no_input_anchor';
    if (this.keyboardFocusAvailable) {
      const point = this.remotePointToVisual(this.keyboardFocusRemoteX, this.keyboardFocusRemoteY);
      if (Number.isFinite(point.x) && Number.isFinite(point.y) && point.x >= 0 && point.x <= this.componentWidth &&
        point.y >= 0 && point.y <= this.keyboardViewportHeight) {
        focusY = point.y;
        result.source = this.keyboardFocusSource;
        result.reason = 'input_anchor';
      } else result.reason = 'anchor_outside_view';
    }
    if (!Number.isFinite(focusY)) { result.reason = 'invalid_geometry'; return result; }
    result.focusY = focusY;
    const margin: number = Math.min(48, visibleHeight / 4);
    // The full-size canvas is top-aligned. Apply one absolute upward shift,
    // never an implicit half-height centering plus a second correction.
    result.shiftY = Math.max(-hiddenHeight, Math.min(0, visibleHeight - margin - focusY));
    if (result.shiftY === 0) result.reason = 'already_visible';
    return result;
  }

  getKeyboardCanvasShiftY(): number {
    if (this.foldHoverTop > 0) return 0;
    return this.getKeyboardAvoidance().shiftY;
  }

  getKeyboardViewportMaxHeight(): number {
    if (this.foldHoverTop > 0) return this.foldHoverTop;
    if (this.showKeyboardPanel && this.isHandheldDevice() && this.keyboardViewportHeight > 0 &&
      this.controlMenuKeyboardInset > 0) {
      // Use the original canvas, not an already resized height: no double inset.
      return Math.max(1, this.keyboardViewportHeight - this.controlMenuKeyboardInset);
    }
    return this.pageHeight > 0 ? this.pageHeight : 640;
  }

  handleHandheldLayoutChange(): void {
    if (!this.isHandheldDevice() || this.pageWidth <= 0 || this.pageHeight <= 0) return;
    const landscape: boolean = this.isHandheldLandscape();
    if (!this.handheldLayoutInitialized || landscape !== this.lastHandheldLandscape) {
      this.handheldLayoutInitialized = true;
      this.lastHandheldLandscape = landscape;
      // Rotation and IME layout never override the user's shortcut collapse choice.
      this.keyboardToolsOffsetX = 0;
      this.keyboardToolsOffsetY = 0;
      this.keyboardLauncherOffsetX = 0;
      this.keyboardLauncherOffsetY = 0;
      this.virtualMouseInitialized = false;
      if (this.showVirtualMouse) this.initializeVirtualMousePosition(true);
      RustDeskNapi.appendDiagnosticLog('remote-ui',
        `handheld_orientation=${landscape ? 'landscape' : 'portrait'} keyboard_positions_reset=1 control_position_preserved=1`);
    }
  }

  private readonly foldStatusListener = (status: display.FoldStatus): void => {
    if (status !== display.FoldStatus.FOLD_STATUS_HALF_FOLDED) this.foldAngles = [];
    this.refreshFoldHoverLayout();
  };
  private readonly foldDisplayListener = (_mode: display.FoldDisplayMode): void => { this.refreshFoldHoverLayout(); };
  private readonly foldDisplayGeometryListener = (_id: number): void => { this.refreshFoldHoverLayout(); };
  private readonly foldAngleListener = (angles: number[]): void => {
    this.foldAngles = angles.slice();
    this.refreshFoldHoverLayout();
  };

  startFoldHoverTracking(): void {
    if (this.foldHoverListening || !this.isHandheldDevice()) return;
    try {
      if (!display.isFoldable()) return;
      this.foldHoverListening = true;
      display.on('foldStatusChange', this.foldStatusListener);
      display.on('foldDisplayModeChange', this.foldDisplayListener);
      display.on('change', this.foldDisplayGeometryListener);
    } catch (_error) {
      this.stopFoldHoverTracking();
      return;
    }
    // Some devices only report discrete postures. Use the crease and inner
    // window guards even when no angle samples are delivered.
    try { display.on('foldAngleChange', this.foldAngleListener); } catch (_error) {}
    this.refreshFoldHoverLayout();
  }

  stopFoldHoverTracking(): void {
    if (!this.foldHoverListening) return;
    this.foldHoverListening = false;
    try { display.off('foldStatusChange', this.foldStatusListener); } catch (_error) {}
    try { display.off('foldDisplayModeChange', this.foldDisplayListener); } catch (_error) {}
    try { display.off('change', this.foldDisplayGeometryListener); } catch (_error) {}
    try { display.off('foldAngleChange', this.foldAngleListener); } catch (_error) {}
    this.foldAngles = [];
    this.refreshFoldHoverLayout();
  }

  readFoldHoverLayout(): FoldHoverLayout | undefined {
    if (!this.foldHoverListening || !this.remotePageVisible || this.connectionStatus !== ConnectionStatus.CONNECTED ||
      this.fileOnly || this.remoteExternalDisplay || this.pipSurfaceOwned) return undefined;
    try {
      const half = display.getFoldStatus() === display.FoldStatus.FOLD_STATUS_HALF_FOLDED;
      const inner = display.getFoldDisplayMode() === display.FoldDisplayMode.FOLD_DISPLAY_MODE_FULL;
      if (!isFoldHoverPosture(half, inner, this.foldAngles)) return undefined;
      return this.readHorizontalFoldLayout(this.getSplitInputPageHeight());
    } catch (_error) { return undefined; }
  }

  readHorizontalFoldLayout(height: number): FoldHoverLayout | undefined {
    if (!this.foldHoverListening) return undefined;
    try {
      const host = this.remoteKeyboardWindow?.getWindowProperties();
      if (!host) return undefined;
      let crease: display.FoldCreaseRegion | undefined;
      try { crease = display.getDisplayByIdSync(host.displayId).getLiveCreaseRegion(); } catch (_error) {}
      if (!crease || crease.creaseRects.length === 0) crease = display.getCurrentFoldCreaseRegion();
      if (!crease || host.displayId !== crease.displayId || crease.creaseRects.length !== 1) return undefined;
      const rect = crease.creaseRects[0];
      const ui = this.getUIContext();
      return foldHoverLayout(this.pageWidth, height, {
        x: ui.px2vp(rect.left - host.windowRect.left) - this.controlMenuPageOriginX,
        y: ui.px2vp(rect.top - host.windowRect.top) - this.controlMenuPageOriginY,
        width: ui.px2vp(rect.width), height: ui.px2vp(rect.height)
      });
    } catch (_error) { return undefined; }
  }

  canUseManualSplitKeyboard(): boolean {
    return this.isHandheldDevice() && !this.fileOnly && !this.remoteExternalDisplay && !this.pipSurfaceOwned &&
      this.pageWidth >= 240 && this.getSplitInputPageHeight() >= 200;
  }

  getSplitInputPageHeight(): number {
    return this.showKeyboardPanel ? Math.max(this.pageHeight, this.keyboardLayoutHeight) : this.pageHeight;
  }

  readManualSplitKeyboardLayout(): FoldHoverLayout | undefined {
    if (this.tabletDefaultSplit) {
      this.manualSplitKeyboardEnabled = useTabletDeck(deviceInfo.deviceType, true, this.pageWidth, this.getSplitInputPageHeight());
    }
    if (!this.manualSplitKeyboardEnabled || !this.remotePageVisible ||
      this.connectionStatus !== ConnectionStatus.CONNECTED || !this.canUseManualSplitKeyboard()) return undefined;
    const height = this.getSplitInputPageHeight();
    const inset = this.showKeyboardPanel ? this.controlMenuKeyboardInset : 0;
    return manualSplitKeyboardLayout(this.pageWidth, height, inset, this.readHorizontalFoldLayout(height));
  }

  toggleManualSplitKeyboard(): void {
    if (this.remoteSplitInputMode === 'hover' || !this.canUseManualSplitKeyboard() ||
      this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    this.tabletDefaultSplit = false;
    this.manualSplitKeyboardEnabled = !this.manualSplitKeyboardEnabled;
    RustDeskNapi.setOption(MANUAL_SPLIT_KEYBOARD_OPTION, this.manualSplitKeyboardEnabled ? '1' : '0');
    this.setControlMenu('');
    this.refreshFoldHoverLayout();
    if (this.manualSplitKeyboardEnabled && this.remoteSplitInputMode === 'manual' && !this.showKeyboardPanel && !this.tabletDeck) {
      this.openRemoteKeyboard();
    }
  }

  closeManualSplitKeyboard(): void {
    // This button exits the active manual split; a stale click cannot re-enable it.
    if (this.remoteSplitInputMode === 'manual' && this.manualSplitKeyboardEnabled) {
      this.toggleManualSplitKeyboard();
    }
  }

  refreshFoldHoverLayout(): void {
    const next = this.readFoldHoverLayout();
    if (!next) {
      if (this.foldHoverTimer !== -1) clearTimeout(this.foldHoverTimer);
      this.foldHoverTimer = -1;
    } else {
      if (this.remoteSplitInputMode === 'hover') {
        this.applyFoldHoverLayout(next, 'hover');
        return;
      }
      if (this.foldHoverTimer === -1) {
        this.foldHoverTimer = setTimeout(() => {
          this.foldHoverTimer = -1;
          const stable = this.readFoldHoverLayout();
          if (stable) this.applyFoldHoverLayout(stable, 'hover');
        }, 300);
      }
    }
    const manual = this.readManualSplitKeyboardLayout();
    if (manual) this.applyFoldHoverLayout(manual, 'manual');
    else if (this.foldHoverTop > 0 || this.tabletWorkspace) this.applyFoldHoverLayout(undefined, 'none');
  }

  applyFoldHoverLayout(next: FoldHoverLayout | undefined, mode: RemoteSplitInputMode = 'hover'): void {
    const selected: RemoteSplitInputMode = next ? mode : 'none';
    const previous = this.remoteSplitInputMode;
    const deck = useTabletDeck(deviceInfo.deviceType, selected === 'manual', this.pageWidth, this.getSplitInputPageHeight());
    const workspace = deck || (this.tabletWorkspace && selected === 'none' && !this.manualSplitKeyboardEnabled &&
      this.remotePageVisible && this.connectionStatus === ConnectionStatus.CONNECTED && this.canUseManualSplitKeyboard() &&
      useTabletDeck(deviceInfo.deviceType, true, this.pageWidth, this.getSplitInputPageHeight()));
    if (this.tabletMore && (!workspace || deck !== this.tabletDeck)) {
      this.tabletMore = false;
      this.remoteToolbarCollapsed = this.tabletToolbarWasCollapsed;
    }
    this.tabletWorkspace = workspace;
    if (!workspace || deck !== this.tabletDeck) this.tabletViewOpen = false;
    const switching = previous !== selected || deck !== this.tabletDeck;
    // Changing the layout from the menu must not discard composing IME text.
    const retainIme = this.showKeyboardPanel && switching && (previous === 'none' || previous === selected) && selected === 'manual';
    if (switching) {
      this.foldHoverPadOpen = false;
      this.releaseFoldHoverInputs();
      this.cancelActiveTouchGesture();
      this.ignoreTouchUntilNextDown = true;
      this.relativePointerSampleValid = false;
      RustDeskNapi.appendDiagnosticLog('remote-ui', `split_input mode=${selected}`);
    } else if (next && (this.foldHoverTop !== next.top || this.foldHoverLowerStart !== next.lowerStart ||
      this.foldHoverLowerHeight !== next.lowerHeight)) {
      this.releaseFoldPadPointer();
    }
    if (deck && !this.tabletDeck) this.tabletMac = (RustDeskNapi.getInputCapabilities() & 8) !== 0;
    this.tabletDeck = deck;
    this.remoteSplitInputMode = selected;
    this.foldHoverTop = next?.top ?? 0;
    this.foldHoverLowerStart = next?.lowerStart ?? 0;
    this.foldHoverLowerHeight = next?.lowerHeight ?? 0;
    if (switching && this.showKeyboardPanel) {
      if (retainIme) {
        // Preserve the originally saved avoid mode, so closing restores it.
        try { this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.NONE); } catch (_error) {}
      } else {
        this.closeRemoteKeyboard();
      }
    }
  }

  releaseFoldHoverInputs(): void {
    this.clearTapTimer();
    this.clearLongPressTimer();
    this.stopEdgeAutoPan();
    this.releaseFoldPadPointer();
    this.releaseVirtualModifiers();
    this.releaseRemoteNavigationKeys('fold_hover_release');
  }

  releaseFoldPadPointer(): void {
    if (this.tabletWheelTimer >= 0) clearTimeout(this.tabletWheelTimer);
    this.tabletWheelTimer = -1;
    this.clearFoldPadTap();
    if (this.foldPadButton === 1) this.sendLeftUp(this.lastAbsX, this.lastAbsY);
    else if (this.foldPadButton === 2) this.sendRightUp(this.lastAbsX, this.lastAbsY);
    this.foldPadButton = 0;
    this.foldPadButtonTouchId = -1;
    this.finishFoldPadGesture();
  }

  finishFoldPadGesture(): void {
    if (this.tabletPadDragging) this.sendLeftUp(this.lastAbsX, this.lastAbsY);
    this.tabletPadDragging = false;
    if (this.foldPadTouchId >= 0 || this.foldPadScroll || this.foldPadRejected) this.endLocalPointerGesture();
    this.foldPadTouchId = -1;
    this.foldPadSecondId = -1;
    this.foldPadScroll = false;
    this.foldPadMoved = false;
    this.foldPadPairCanTap = false;
    this.foldPadScrolling = false;
    this.foldPadRejected = false;
  }

  setFoldHoverPadOpen(open: boolean): void {
    if (this.foldHoverPadOpen === open) return;
    this.foldHoverPadOpen = open;
    if (!open) this.releaseFoldHoverInputs();
  }

  foldHoverCanInput(): boolean {
    return this.foldHoverTop > 0 && !this.showKeyboardPanel && !this.virtualMouseWindowInactive &&
      this.connectionStatus === ConnectionStatus.CONNECTED;
  }

  splitTrackpadCanInput(): boolean {
    return this.remotePageVisible && this.foldHoverCanInput() && (this.foldHoverPadOpen || (!this.tabletDeck && this.remoteSplitInputMode === 'manual')) &&
      this.remoteWidth > 0 && this.remoteHeight > 0 && !this.displaySwitchActive && !this.pipSurfaceOwned &&
      !this.controlMenu && !this.tabletViewOpen && !this.showRemoteFileBrowser && !this.showCommunicationPanel;
  }

  handleTabletKey(key: string): void {
    if (!this.tabletDeck || !this.remotePageVisible || !this.foldHoverCanInput() || this.displaySwitchActive ||
      this.controlMenu || this.tabletViewOpen || this.showRemoteFileBrowser || this.showCommunicationPanel || this.pipSurfaceOwned) return;
    const command = TABLET_COMMANDS.indexOf(key);
    if (command >= 0) {
      this.releaseVirtualModifiers();
      const redo = this.tabletMac && command === 4;
      ConnectionService.sendShortcutKey((redo ? 'Z' : TABLET_LETTERS[command]).charCodeAt(0),
        this.tabletMac ? MODIFIER_MASK_META | (redo ? MODIFIER_MASK_SHIFT : 0) : MODIFIER_MASK_CTRL);
      return;
    }
    this.handleFoldHoverKey(key);
    if (!tabletModifier(key)) this.releaseVirtualModifiers();
  }

  handleFoldHoverKey(key: string): void {
    if (!this.foldHoverCanInput()) return;
    if (key === 'Ctrl') { this.toggleVirtualModifier(VIRTUAL_MODIFIER_CTRL); return; }
    if (key === 'Alt') { this.toggleVirtualModifier(VIRTUAL_MODIFIER_ALT); return; }
    if (key === 'Shift') { this.toggleVirtualModifier(VIRTUAL_MODIFIER_SHIFT); return; }
    if (key === 'Win/Cmd') { this.toggleVirtualModifier(VIRTUAL_MODIFIER_META); return; }
    const control = key === '↵' ? 13 : key === '⌫' ? 8 : key === 'Esc' ? 27 : key === 'Tab' ? 9 :
      key === 'PgUp' ? 33 : key === 'PgDn' ? 34 :
      key === 'Home' ? 36 : key === 'End' ? 35 : key === 'Delete' ? 46 : key === '←' ? 37 :
      key === '↑' ? 38 : key === '→' ? 39 : key === '↓' ? 40 : key === ' ' ? 32 : 0;
    if (control > 0) { ConnectionService.sendKeyEvent(control, 2); return; }
    const fn = key.startsWith('F') ? Number(key.slice(1)) : 0;
    if (fn >= 1 && fn <= 12) { ConnectionService.sendKeyEvent(111 + fn, 2); return; }
    if (key.length !== 1) return;
    const vk = this.getPrintableShortcutKeyCode(key);
    if (this.virtualCtrlSelected || this.virtualAltSelected || this.virtualMetaSelected) {
      if (vk > 0) ConnectionService.sendShortcutKey(vk, this.getVirtualModifierMask());
      return;
    }
    if (this.virtualShiftSelected && vk > 0 && key >= '0' && key <= '9') {
      ConnectionService.sendShortcutKey(vk, this.getVirtualModifierMask());
      return;
    }
    this.sendKeyboardTextSegment(this.virtualShiftSelected ? key : key.toLowerCase());
  }

  syncFoldPadPointer(): void {
    if (!this.relativeMouseEnabled) ConnectionService.sendMouseEvent(this.lastAbsX, this.lastAbsY, 0);
  }

  clearFoldPadTap(): void {
    if (this.foldPadTapTimer !== -1) clearTimeout(this.foldPadTapTimer);
    this.foldPadTapTimer = -1;
  }

  canClickFoldPad(): boolean {
    return this.splitTrackpadCanInput() && this.foldPadButton === 0 && !this.leftButtonHeld && !this.rightButtonHeld;
  }

  flushFoldPadTap(): void {
    if (this.foldPadTapTimer === -1) return;
    this.clearFoldPadTap();
    if (!this.canClickFoldPad() ||
      this.lastAbsX !== this.foldPadTapRemoteX || this.lastAbsY !== this.foldPadTapRemoteY) return;
    this.syncFoldPadPointer();
    this.sendLeftClick(this.lastAbsX, this.lastAbsY);
  }

  tapFoldPad(x: number, y: number, now: number): void {
    if (this.foldPadTapTimer !== -1 && now >= this.foldPadTapAt &&
      now - this.foldPadTapAt <= FOLD_PAD_DOUBLE_TAP_MS &&
      Math.hypot(x - this.foldPadTapX, y - this.foldPadTapY) <= FOLD_PAD_DOUBLE_TAP_SLOP &&
      this.lastAbsX === this.foldPadTapRemoteX && this.lastAbsY === this.foldPadTapRemoteY) {
      this.clearFoldPadTap();
      this.syncFoldPadPointer();
      // RustDesk transmits button edges; send the two presses together at one hotspot.
      this.sendLeftClick(this.lastAbsX, this.lastAbsY);
      this.sendLeftClick(this.lastAbsX, this.lastAbsY);
      return;
    }
    this.flushFoldPadTap();
    this.foldPadTapAt = now;
    this.foldPadTapX = x;
    this.foldPadTapY = y;
    this.foldPadTapRemoteX = this.lastAbsX;
    this.foldPadTapRemoteY = this.lastAbsY;
    const timer: number = setTimeout(() => {
      if (this.foldPadTapTimer === timer) this.flushFoldPadTap();
    }, FOLD_PAD_DOUBLE_TAP_MS);
    this.foldPadTapTimer = timer;
  }

  scheduleTabletWheel(direction: number, delay: number): void {
    const ticket = setTimeout(() => {
      if (this.tabletWheelTimer !== ticket) return;
      this.tabletWheelTimer = -1;
      if (this.foldPadButton !== 3 || !this.tabletDeck || !this.splitTrackpadCanInput()) {
        this.releaseFoldPadPointer();
        return;
      }
      this.tabletWheelMoved = true;
      this.sendVirtualMouseWheel(direction);
      this.scheduleTabletWheel(direction, 105);
    }, delay);
    this.tabletWheelTimer = ticket;
  }

  handleTabletWheel(event: TouchEvent, height: number): void {
    event.stopPropagation();
    if (event.type === TouchType.Cancel || !this.tabletDeck || !this.splitTrackpadCanInput()) {
      this.releaseFoldPadPointer();
      return;
    }
    if (event.type === TouchType.Down) {
      const point = event.changedTouches[0] ?? event.touches[0];
      if (!point || this.foldPadTouchId >= 0 || this.foldPadScroll || !this.canClickFoldPad()) return;
      this.flushFoldPadTap();
      this.ensurePointerInitialized();
      this.syncFoldPadPointer();
      this.foldPadButton = 3;
      this.foldPadButtonTouchId = point.id;
      this.tabletWheelStart = this.tabletWheelLast = point.windowY;
      this.tabletWheelMoved = false;
      this.scheduleTabletWheel(point.y < height / 2 ? -1 : 1, 450);
      return;
    }
    if (this.foldPadButton !== 3) return;
    const point = (event.type === TouchType.Up ? event.changedTouches : event.touches)
      .find((p: TouchObject) => p.id === this.foldPadButtonTouchId);
    if (!point) {
      if (event.touches.length === 0) this.releaseFoldPadPointer();
      return;
    }
    if (Math.abs(point.windowY - this.tabletWheelStart) > 4 || this.tabletWheelTimer < 0) {
      if (this.tabletWheelTimer >= 0) clearTimeout(this.tabletWheelTimer);
      this.tabletWheelTimer = -1;
      this.tabletWheelMoved = true;
      const delta = point.windowY - this.tabletWheelLast;
      if (Math.abs(delta) >= 5) {
        this.tabletWheelLast = point.windowY;
        const count = Math.min(4, Math.max(1, Math.floor(Math.abs(delta) / 12)));
        for (let i = 0; i < count; ++i) this.sendVirtualMouseWheel(Math.sign(delta));
      }
    }
    if (event.type === TouchType.Up) {
      const click = !this.tabletWheelMoved;
      this.releaseFoldPadPointer();
      if (click) {
        this.syncFoldPadPointer();
        ConnectionService.sendMouseEvent(this.lastAbsX, this.lastAbsY, 5);
        ConnectionService.sendMouseEvent(this.lastAbsX, this.lastAbsY, 6);
      }
    }
  }

  handleFoldPadButton(button: number, event: TouchEvent): void {
    event.stopPropagation();
    if (!this.splitTrackpadCanInput()) { this.releaseFoldPadPointer(); return; }
    if (event.type === TouchType.Down && this.foldPadButton === 0 && !this.leftButtonHeld && !this.rightButtonHeld) {
      const point = event.changedTouches[0] ?? event.touches[0];
      if (!point) return;
      this.flushFoldPadTap();
      this.ensurePointerInitialized();
      this.foldPadButton = button;
      this.foldPadButtonTouchId = point.id;
      this.foldPadMoved = true;
      this.foldPadPairCanTap = false;
      this.syncFoldPadPointer();
      if (button === 1) this.sendLeftDown(this.lastAbsX, this.lastAbsY, false);
      else this.sendRightDown(this.lastAbsX, this.lastAbsY);
    } else if (this.foldPadButton === button && (event.type === TouchType.Up || event.type === TouchType.Cancel) &&
      (event.changedTouches.some((point: TouchObject) => point.id === this.foldPadButtonTouchId) ||
        (event.type === TouchType.Cancel && event.changedTouches.length === 0))) {
      if (event.type === TouchType.Up) this.syncFoldPadPointer();
      if (button === 1) this.sendLeftUp(this.lastAbsX, this.lastAbsY);
      else this.sendRightUp(this.lastAbsX, this.lastAbsY);
      this.foldPadButton = 0;
      this.foldPadButtonTouchId = -1;
    }
  }

  beginFoldPadContact(incoming: TouchObject, touches: TouchObject[], now: number): void {
    if (this.tabletPadDragging || this.foldPadButton === 3) return;
    if (this.foldPadRejected || incoming.id === this.foldPadButtonTouchId ||
      incoming.id === this.foldPadTouchId || incoming.id === this.foldPadSecondId) return;
    if (this.foldPadScroll) {
      this.foldPadRejected = true;
      return;
    }
    if (this.foldPadTouchId < 0) {
      this.beginLocalPointerGesture();
      this.ensurePointerInitialized();
      this.foldPadGestureAt = now;
      this.foldPadTouchId = incoming.id;
      this.foldPadStartX = this.foldPadLastX = incoming.windowX;
      this.foldPadStartY = this.foldPadLastY = incoming.windowY;
      this.foldPadMoved = this.foldPadButton !== 0;
      return;
    }
    if (this.foldPadButton !== 0) return;
    const first = touches.find((p: TouchObject) => p.id === this.foldPadTouchId);
    if (!first) return;
    this.flushFoldPadTap();
    this.foldPadSecondId = incoming.id;
    this.foldPadScroll = true;
    this.foldPadPairCanTap = !this.foldPadMoved && now - this.foldPadGestureAt <= FOLD_PAD_PAIR_JOIN_MS &&
      Math.hypot(first.windowX - this.foldPadStartX, first.windowY - this.foldPadStartY) < FOLD_PAD_TAP_SLOP;
    this.foldPadPairFirstX = first.windowX;
    this.foldPadPairFirstY = first.windowY;
    this.foldPadPairSecondX = incoming.windowX;
    this.foldPadPairSecondY = incoming.windowY;
    this.foldPadLastX = (first.windowX + incoming.windowX) / 2;
    this.foldPadLastY = (first.windowY + incoming.windowY) / 2;
  }

  handleFoldPadTouch(event: TouchEvent): void {
    event.stopPropagation();
    if (event.type === TouchType.Cancel || !this.splitTrackpadCanInput()) { this.releaseFoldPadPointer(); return; }
    const now: number = Date.now();
    const touches = event.touches;
    const changed = event.changedTouches;
    if (event.type === TouchType.Down) {
      const incoming = changed.length > 0 ? changed : (touches.length === 1 ? touches : []);
      for (const contact of incoming) this.beginFoldPadContact(contact, touches, now);
      return;
    }
    if (this.foldPadRejected) {
      if (event.type === TouchType.Up &&
        touches.every((p: TouchObject) => p.id === this.foldPadButtonTouchId || changed.some((c: TouchObject) => c.id === p.id))) {
        this.finishFoldPadGesture();
      }
      return;
    }
    const firstUp = changed.find((p: TouchObject) => p.id === this.foldPadTouchId);
    const secondUp = changed.find((p: TouchObject) => p.id === this.foldPadSecondId);
    const first = touches.find((p: TouchObject) => p.id === this.foldPadTouchId);
    const second = touches.find((p: TouchObject) => p.id === this.foldPadSecondId);
    const firstLifted = this.foldPadTouchId >= 0 && (!!firstUp || (changed.length === 0 && !first));
    const secondLifted = this.foldPadSecondId >= 0 && (!!secondUp || (changed.length === 0 && !second));
    if (this.foldPadScroll) {
      const firstSample = event.type === TouchType.Up ? (firstUp ?? first) : first;
      const secondSample = event.type === TouchType.Up ? (secondUp ?? second) : second;
      const moved = (firstSample !== undefined &&
        Math.hypot(firstSample.windowX - this.foldPadPairFirstX, firstSample.windowY - this.foldPadPairFirstY) >= FOLD_PAD_TAP_SLOP) ||
        (secondSample !== undefined &&
        Math.hypot(secondSample.windowX - this.foldPadPairSecondX, secondSample.windowY - this.foldPadPairSecondY) >= FOLD_PAD_TAP_SLOP);
      if (moved) this.foldPadPairCanTap = false;
      if (event.type === TouchType.Move && first && second && this.foldPadButton === 0 && (moved || this.foldPadScrolling)) {
        if (!this.foldPadScrolling) this.remoteWheel.reset();
        this.foldPadScrolling = true;
        const x = (first.windowX + second.windowX) / 2;
        const y = (first.windowY + second.windowY) / 2;
        this.sendTouchScroll(x - this.foldPadLastX, y - this.foldPadLastY);
        this.foldPadLastX = x;
        this.foldPadLastY = y;
      }
      if (event.type !== TouchType.Up || (!firstLifted && !secondLifted)) return;
      if ((firstLifted && !firstUp) || (secondLifted && !secondUp)) this.foldPadPairCanTap = false;
      if (firstLifted) this.foldPadTouchId = -1;
      if (secondLifted) this.foldPadSecondId = -1;
      if (this.foldPadTouchId >= 0 || this.foldPadSecondId >= 0) return;
      const click = this.foldPadPairCanTap && now - this.foldPadGestureAt <= FOLD_PAD_TAP_MAX_MS && this.canClickFoldPad();
      this.finishFoldPadGesture();
      if (click) {
        this.syncFoldPadPointer();
        this.sendRightDown(this.lastAbsX, this.lastAbsY);
        this.sendRightUp(this.lastAbsX, this.lastAbsY);
      }
      return;
    }
    if (event.type === TouchType.Move && first) {
      if (!this.foldPadMoved &&
        Math.hypot(first.windowX - this.foldPadStartX, first.windowY - this.foldPadStartY) < FOLD_PAD_TAP_SLOP) return;
      this.flushFoldPadTap();
      if (this.tabletDeck && !this.foldPadMoved && now - this.foldPadGestureAt >= 380 && this.canClickFoldPad()) {
        this.syncFoldPadPointer();
        this.sendLeftDown(this.lastAbsX, this.lastAbsY, false);
        this.tabletPadDragging = true;
      }
      this.foldPadMoved = true;
      const dx = first.windowX - this.foldPadLastX;
      const dy = first.windowY - this.foldPadLastY;
      this.foldPadLastX = first.windowX;
      this.foldPadLastY = first.windowY;
      if (this.relativeMouseEnabled) ConnectionService.sendRelativeMouseDelta(dx, dy);
      else {
        this.updatePointerFromDelta(dx / Math.max(0.01, this.zoomScale), dy / Math.max(0.01, this.zoomScale));
        this.syncFoldPadPointer();
      }
    } else if (event.type === TouchType.Up && firstLifted) {
      const click = !this.foldPadMoved && (this.tabletDeck || now - this.foldPadGestureAt <= FOLD_PAD_TAP_MAX_MS) &&
        this.canClickFoldPad();
      this.finishFoldPadGesture();
      if (click && firstUp &&
        Math.hypot(firstUp.windowX - this.foldPadStartX, firstUp.windowY - this.foldPadStartY) < FOLD_PAD_TAP_SLOP) {
        if (this.tabletDeck && now - this.foldPadGestureAt > 510) {
          this.syncFoldPadPointer();
          this.sendRightDown(this.lastAbsX, this.lastAbsY);
          this.sendRightUp(this.lastAbsX, this.lastAbsY);
        } else this.tapFoldPad(firstUp.windowX, firstUp.windowY, now);
      }
    }
  }

  startToolbarTimer(): void {
    if (this.toolbarTimer !== -1) { clearTimeout(this.toolbarTimer); }
    this.toolbarTimer = setTimeout(() => {
      this.toolbarOpacity = 0.0;
      this.showToolbar = false;
    }, 5000);
  }

  getDisplayWidth(): number {
    if (this.componentWidth <= 0 || this.componentHeight <= 0 || this.remoteWidth <= 0 || this.remoteHeight <= 0) {
      return this.componentWidth > 0 ? this.componentWidth : 1;
    }
    let scale: number = Math.min(this.componentWidth / this.remoteWidth, this.componentHeight / this.remoteHeight);
    return Math.max(1, this.remoteWidth * scale);
  }

  getDisplayHeight(): number {
    if (this.componentWidth <= 0 || this.componentHeight <= 0 || this.remoteWidth <= 0 || this.remoteHeight <= 0) {
      return this.componentHeight > 0 ? this.componentHeight : 1;
    }
    let scale: number = Math.min(this.componentWidth / this.remoteWidth, this.componentHeight / this.remoteHeight);
    return Math.max(1, this.remoteHeight * scale);
  }

  inputModeOptionKey(): string {
    let peerKey: string = this.connectedPeerId.replace(/[^0-9A-Za-z_-]/g, '');
    return peerKey.length > 0 ? `mobile-input-mode-${peerKey}` : 'mobile-input-mode-default';
  }

  loadGamepadPreferences(): void {
    this.gamepadMapping = decodeGamepadMapping(this.peerPreferences?.get('gamepad-map-v1') ?? '');
    const savedScreenConfig: string = this.peerPreferences?.get('game-screen-controls-v1') ?? '';
    this.gameScreenConfig = decodeScreenGameConfig(savedScreenConfig);
    this.gameScreenDefaultLayoutPending = savedScreenConfig.length === 0;
    this.gameScreenKeysProfile = -1;
    this.syncGameScreenKeys();
    this.gameScreenEnabled = this.peerPreferences?.get('game-screen-enabled') === '1';
    const sensitivity: number = Number(this.peerPreferences?.get('game-relative-sensitivity') || '100');
    this.gameRelativeSensitivity = Number.isFinite(sensitivity) ? Math.max(25, Math.min(200, sensitivity)) : 100;
    this.gamepadMapper = new GamepadMapper((target: string, down: boolean) => { this.sendGamepadTarget(target, down) },
      (x: number, y: number) => { this.moveGamepadPointer(x, y) });
    this.gamepadMapper.setMapping(this.gamepadMapping);
    this.physicalGamepadEnabled = !this.fileOnly && this.peerPreferences?.get('gamepad-physical') === '1';
    this.virtualGamepadEnabled = !this.fileOnly && this.peerPreferences?.get('gamepad-virtual') === '1';
    this.refreshGameScreenAvoidance();
    RustDeskNapi.appendDiagnosticLog('game-mode', `screen_layout_loaded configured=${savedScreenConfig.length > 0 ? 1 : 0} ` +
      `profile=${this.gameScreenConfig.active + 1} keys=${this.gameScreenConfig.profiles[this.gameScreenConfig.active].keys.length} ` +
      `screen_enabled=${this.gameScreenEnabled ? 1 : 0} virtual_enabled=${this.virtualGamepadEnabled ? 1 : 0}`);
    if (this.physicalGamepadEnabled || this.virtualGamepadEnabled || (this.gameScreenEnabled && this.gameModeEnabled)) this.startGamepadPolling();
  }

  gamepadCanForward(): boolean {
    return this.remotePageVisible && !this.fileOnly && this.connectionStatus === ConnectionStatus.CONNECTED &&
      this.desktopWindowActive && !RemoteSessionBackgroundTask.isAppBackground() && !this.pipSurfaceOwned &&
      !this.controlMenu && !this.displaySwitchActive && !this.showKeyboardPanel && !this.showGestureHelp &&
      !this.showRemoteFileBrowser && !this.showCommunicationPanel && !this.showToolbarOrderEditor &&
      !this.showMobileActions && !this.disconnectConfirmationVisible && !this.showGamepadMappingDialog &&
      !this.showKeyboardMappingDialog && !this.showKeyboardCalibration && !this.showKeyboardSettings &&
      !this.showMouseSettings && !this.showOrientationDialog && !this.gameScreenEditing;
  }

  setGamepadEnabled(kind: string, enabled: boolean): void {
    if (this.fileOnly || this.connectionStatus !== ConnectionStatus.CONNECTED || (kind !== 'physical' && kind !== 'virtual')) return;
    this.gamepadMapper?.releaseAll();
    if (kind === 'physical') {
      this.physicalGamepadEnabled = enabled;
      if (!enabled && this.gamepadNativeStarted) {
        RustDeskNapi.stopGamepadMonitor(); this.gamepadNativeStarted = false;
      }
    } else this.virtualGamepadEnabled = enabled;
    this.refreshGameScreenAvoidance();
    let saved: boolean = this.peerPreferences?.set(kind === 'physical' ? 'gamepad-physical' : 'gamepad-virtual', enabled ? '1' : '0') ?? false;
    if (saved) saved = this.peerPreferences?.flush() ?? false;
    RustDeskNapi.appendDiagnosticLog('gamepad', `toggle kind=${kind} enabled=${enabled ? 1 : 0} saved=${saved ? 1 : 0}`);
    if (!saved) this.showFileToast('手柄模式已切换，但设置未保存');
    if (this.physicalGamepadEnabled || this.virtualGamepadEnabled || (this.gameScreenEnabled && this.gameModeEnabled)) this.startGamepadPolling();
    else this.stopGamepadPolling();
  }

  startGamepadPolling(): void {
    if (this.gamepadTimer !== -1) return;
    const generation: number = ++this.gamepadGeneration;
    const poll = (): void => {
      if (generation !== this.gamepadGeneration || !this.remotePageVisible) return;
      this.gamepadTimer = -1;
      if (!this.physicalGamepadEnabled && !this.virtualGamepadEnabled && !(this.gameScreenEnabled && this.gameModeEnabled)) {
        this.stopGamepadPolling(); return;
      }
      if (!this.gamepadCanForward()) {
        this.gamepadMapper?.releaseAll();
        if (this.gamepadNativeStarted) { RustDeskNapi.stopGamepadMonitor(); this.gamepadNativeStarted = false; }
        this.gamepadTimer = setTimeout(poll, 100);
        return;
      }
      const now: number = Date.now();
      if (this.physicalGamepadEnabled && !this.gamepadNativeStarted && now >= this.gamepadRetryAt) {
        const result: number = RustDeskNapi.startGamepadMonitor();
        if (result === 0) this.gamepadNativeStarted = true;
        else if (result === -1 || result === -2) {
          this.physicalGamepadEnabled = false;
          this.peerPreferences?.set('gamepad-physical', '0'); this.peerPreferences?.flush();
          RustDeskNapi.appendDiagnosticLog('gamepad', `physical_unavailable result=${result}`);
          this.showFileToast('当前系统无法使用实体手柄，虚拟手柄仍可使用');
        } else this.gamepadRetryAt = now + 1000;
      }
      if (this.gamepadNativeStarted) {
        const events: GamepadInputEvent[] = RustDeskNapi.takeGamepadEvents();
        for (const event of events) {
          if (event.kind === 0 && (event.action === 0 || event.action === 1)) {
            this.gamepadMapper?.button(event.device, event.control, event.action === 0);
          } else if (event.kind === 1) {
            this.gamepadMapper?.axis(event.device, event.control, event.x, event.y);
          } else if (event.kind === 2) {
            this.gamepadMapper?.releaseDevice(event.device);
          } else if (event.kind === 3) {
            this.gamepadMapper?.releaseAll();
            // A reset can mean overflow or a session-generation change. Restart
            // the monitor only after the current connection is eligible again.
            RustDeskNapi.stopGamepadMonitor(); this.gamepadNativeStarted = false;
            this.gamepadRetryAt = now + 1000;
            RustDeskNapi.appendDiagnosticLog('gamepad', 'input_reset reason=queue_or_session');
            break;
          }
        }
      }
      this.gamepadMapper?.tick(now);
      this.gamepadTimer = setTimeout(poll, 16);
    };
    this.gamepadTimer = setTimeout(poll, 16);
  }

  stopGamepadPolling(): void {
    this.gamepadGeneration++;
    if (this.gamepadTimer !== -1) clearTimeout(this.gamepadTimer);
    this.gamepadTimer = -1;
    this.gamepadMapper?.releaseAll();
    if (this.gamepadNativeStarted) RustDeskNapi.stopGamepadMonitor();
    this.gamepadNativeStarted = false;
    this.gamepadRetryAt = 0;
  }

  gamepadVirtualButton(code: number, down: boolean): void {
    if (down && (!this.gamepadCanForward() || !this.gameScreenCoexistFits || !this.gamepadFloatingControlsPlan().fits)) return;
    this.gamepadMapper?.button(-1, code, down);
  }

  gameScreenButton(id: number, target: string, down: boolean): void {
    if (down && (!this.gameModeEnabled || !this.gameScreenEnabled || !this.gamepadCanForward())) return;
    this.gamepadMapper?.screenButton(id, target, down);
  }

  screenGameClone(): void {
    this.gameScreenConfig = decodeScreenGameConfig(JSON.stringify(this.gameScreenConfig));
    this.syncGameScreenKeys();
  }

  prepareDefaultGameScreenLayout(): void {
    if (!this.gameScreenDefaultLayoutPending || this.qualityViewportWidth <= 0 || this.qualityViewportHeight <= 0 ||
      this.gameScreenEditing) return;
    this.gameScreenDefaultLayoutPending = false;
    this.gameScreenConfig.profiles[0].keys = defaultScreenGameKeys(this.qualityViewportWidth, this.qualityViewportHeight);
    this.screenGameClone();
  }

  syncGameScreenKeys(): void {
    const profile: number = this.gameScreenConfig.active;
    const source: ScreenGameKey[] = this.gameScreenConfig.profiles[profile].keys;
    const previous: GameScreenRenderKey[] = this.gameScreenKeysProfile === profile ? this.gameScreenKeys : [];
    const next: GameScreenRenderKey[] = source.map((key: ScreenGameKey): GameScreenRenderKey => {
      const existing: GameScreenRenderKey | undefined = previous.find((item: GameScreenRenderKey) => item.id === key.id);
      if (existing) { existing.apply(key); return existing; }
      return new GameScreenRenderKey(key);
    });
    const changed: boolean = next.length !== previous.length || next.some((item: GameScreenRenderKey, index: number) => item !== previous[index]);
    this.gameScreenKeysProfile = profile;
    if (changed || previous !== this.gameScreenKeys) this.gameScreenKeys = next;
    this.refreshGameScreenAvoidance();
  }

  refreshGameScreenAvoidance(): void {
    const active: boolean = this.gameModeEnabled && this.gameScreenEnabled && this.virtualGamepadEnabled &&
      !this.gameScreenEditing && this.qualityViewportWidth >= 240 && this.qualityViewportHeight >= 160;
    const plan: ScreenKeyAvoidanceResult | undefined = active ?
      avoidVirtualGamepad(this.gameScreenConfig.profiles[this.gameScreenConfig.active].keys,
        this.qualityViewportWidth, this.qualityViewportHeight) : undefined;
    const fits: boolean = !active || (plan !== undefined && plan.fits);
    const compact: boolean = active && plan !== undefined && plan.fits && plan.resized > 0;
    const oldFits: boolean = this.gameScreenCoexistFits;
    const oldCompact: boolean = this.gameScreenCoexistCompact;
    let changed: boolean = false;
    for (const item of this.gameScreenKeys) {
      const placement: ScreenKeyPlacement | undefined = active && plan?.fits ?
        plan.placements.find((value: ScreenKeyPlacement): boolean => value.id === item.id) : undefined;
      if (item.renderX !== (placement?.x ?? -1) || item.renderY !== (placement?.y ?? -1) ||
        item.renderSize !== (placement?.size ?? 0)) changed = true;
    }
    // A moving button must not leave its remote key held down.
    if (changed && !this.gameScreenEditing) this.gamepadMapper?.releaseDevice(-2);
    for (const item of this.gameScreenKeys) {
      const placement: ScreenKeyPlacement | undefined = active && plan?.fits ?
        plan.placements.find((value: ScreenKeyPlacement): boolean => value.id === item.id) : undefined;
      item.renderX = placement?.x ?? -1;
      item.renderY = placement?.y ?? -1;
      item.renderSize = placement?.size ?? 0;
    }
    this.gameScreenCoexistFits = fits;
    this.gameScreenCoexistCompact = compact;
    const signature: string = `${active ? 1 : 0}:${fits ? 1 : 0}:${compact ? 1 : 0}:${plan?.moved ?? 0}`;
    if (signature !== this.gameScreenAvoidanceLogState) {
      this.gameScreenAvoidanceLogState = signature;
      RustDeskNapi.appendDiagnosticLog('game-mode', `control_layout coexist=${active ? 1 : 0} fits=${fits ? 1 : 0} ` +
        `compact=${compact ? 1 : 0} moved=${plan?.moved ?? 0} keys=${this.gameScreenKeys.length}`);
    }
    if (active && this.remotePageVisible && this.connectionStatus === ConnectionStatus.CONNECTED) {
      if (!fits && oldFits) this.showFileToast('屏幕空间不足，虚拟手柄暂时隐藏；请放大窗口或减少屏幕按键');
      else if (compact && !oldCompact) this.showFileToast('屏幕空间有限，按键已临时缩小');
    }
  }

  screenGameSelectedKey(): ScreenGameKey | undefined {
    return this.gameScreenConfig.profiles[this.gameScreenConfig.active].keys.find((key: ScreenGameKey) => key.id === this.gameScreenSelected);
  }

  moveGameScreenKey(id: number, x: number, y: number): void {
    if (!this.gameScreenEditing) return;
    const key: ScreenGameKey | undefined = this.gameScreenConfig.profiles[this.gameScreenConfig.active].keys.find((item: ScreenGameKey) => item.id === id);
    if (!key) return;
    key.x = Math.round(x * 1000) / 1000; key.y = Math.round(y * 1000) / 1000;
    this.screenGameClone();
  }

  beginGameScreenEdit(): void {
    if (this.gameScreenEditing) return;
    this.prepareDefaultGameScreenLayout();
    this.gamepadMapper?.releaseAll();
    this.gameScreenBeforeEdit = JSON.stringify(this.gameScreenConfig);
    this.gameScreenEnabledBeforeEdit = this.gameScreenEnabled;
    this.gameScreenEnabled = true;
    this.gameScreenSelected = -1;
    this.gameScreenEditing = true;
    this.refreshGameScreenAvoidance();
    RustDeskNapi.appendDiagnosticLog('game-mode', `screen_edit_started profile=${this.gameScreenConfig.active + 1} ` +
      `keys=${this.gameScreenConfig.profiles[this.gameScreenConfig.active].keys.length}`);
    this.startGamepadPolling();
  }

  loadDefaultGameScreenKeys(): void {
    if (!this.gameScreenEditing) return;
    const profile = this.gameScreenConfig.profiles[this.gameScreenConfig.active];
    // Only fill an empty profile; never overwrite existing user mappings.
    if (profile.keys.length > 0) return;
    profile.keys = defaultScreenGameKeys(this.qualityViewportWidth, this.qualityViewportHeight);
    this.gameScreenSelected = -1;
    this.screenGameClone();
    RustDeskNapi.appendDiagnosticLog('game-mode', `screen_preset_loaded profile=${this.gameScreenConfig.active + 1} keys=${profile.keys.length}`);
  }

  finishGameScreenEdit(save: boolean): void {
    if (!this.gameScreenEditing) return;
    const preferences = this.peerPreferences;
    const previous: string = preferences?.get('game-screen-controls-v1') || JSON.stringify(defaultScreenGameConfig());
    if (save) {
      const next: string = JSON.stringify(this.gameScreenConfig);
      let saved: boolean = preferences?.set('game-screen-controls-v1', next) ?? false;
      if (saved) saved = preferences?.set('game-screen-enabled', '1') ?? false;
      if (saved) saved = preferences?.flush() ?? false;
      if (!saved) {
        preferences?.set('game-screen-controls-v1', previous);
        preferences?.set('game-screen-enabled', this.gameScreenEnabledBeforeEdit ? '1' : '0');
        this.showFileToast('屏幕按键保存失败，请重试'); return;
      }
      this.gameScreenDefaultLayoutPending = false;
      RustDeskNapi.appendDiagnosticLog('game-mode', `screen_layout_saved profile=${this.gameScreenConfig.active + 1} keys=${this.gameScreenConfig.profiles[this.gameScreenConfig.active].keys.length}`);
    } else {
      this.gameScreenConfig = decodeScreenGameConfig(this.gameScreenBeforeEdit);
      this.syncGameScreenKeys();
      this.gameScreenEnabled = this.gameScreenEnabledBeforeEdit;
    }
    this.gamepadMapper?.releaseAll();
    this.gameScreenEditing = false; this.gameScreenSelected = -1;
    this.refreshGameScreenAvoidance();
    if (!this.gameScreenEnabled && !this.physicalGamepadEnabled && !this.virtualGamepadEnabled) this.stopGamepadPolling();
  }

  addGameScreenKey(): void {
    const keys: ScreenGameKey[] = this.gameScreenConfig.profiles[this.gameScreenConfig.active].keys;
    if (keys.length >= 12) { this.showFileToast('每个方案最多 12 个屏幕按键'); return; }
    let id: number = 1;
    while (keys.some((key: ScreenGameKey) => key.id === id)) id++;
    keys.push({ id, target: 'k:44', x: 0.7, y: 0.55, size: 52, opacity: 70 });
    this.gameScreenSelected = id; this.screenGameClone();
    RustDeskNapi.appendDiagnosticLog('game-mode', `screen_key_added profile=${this.gameScreenConfig.active + 1} keys=${keys.length}`);
  }

  toggleGameScreenControls(enabled: boolean): void {
    if (enabled) this.prepareDefaultGameScreenLayout();
    this.gamepadMapper?.releaseAll();
    this.gameScreenEnabled = enabled;
    this.refreshGameScreenAvoidance();
    let saved: boolean = this.peerPreferences?.set('game-screen-enabled', enabled ? '1' : '0') ?? false;
    if (saved) saved = this.peerPreferences?.flush() ?? false;
    if (!saved) this.showFileToast('屏幕按键状态未保存');
    else if (enabled && this.gameScreenConfig.profiles[this.gameScreenConfig.active].keys.length === 0) {
      this.showFileToast('当前方案没有屏幕按键，请先编辑并添加');
    }
    RustDeskNapi.appendDiagnosticLog('game-mode', `screen_controls_toggle enabled=${enabled ? 1 : 0} ` +
      `keys=${this.gameScreenConfig.profiles[this.gameScreenConfig.active].keys.length} saved=${saved ? 1 : 0}`);
    if (enabled) this.startGamepadPolling();
    else if (!this.physicalGamepadEnabled && !this.virtualGamepadEnabled) this.stopGamepadPolling();
  }

  gamepadVirtualAxis(axis: number, x: number, y: number): void {
    if (!this.gamepadCanForward() || !this.gameScreenCoexistFits || !this.gamepadFloatingControlsPlan().fits) { x = 0; y = 0; }
    this.gamepadMapper?.axis(-1, axis, x, y);
  }

  sendGamepadTarget(target: string, down: boolean): void {
    // Releases remain allowed while an overlay or local app takes focus.
    if (!this.remotePageVisible || this.connectionStatus !== ConnectionStatus.CONNECTED ||
      (down && !this.gamepadCanForward())) return;
    const action: number = down ? 0 : 1;
    if (target.startsWith('k:')) {
      const hid: number = Number(target.substring(2));
      if (Number.isInteger(hid) && hid >= 4 && hid <= 82) {
        ConnectionService.sendPhysicalKeyEvent(hid, action, undefined, false, 'gamepad');
      }
    } else if (target.startsWith('m:')) {
      const code: number = Number(target.substring(2));
      if ([16, 17, 18].includes(code)) ConnectionService.sendKeyEvent(code, action, 20000 + code);
    } else if (target === 'mouse:left' || target === 'mouse:right') {
      this.ensurePointerInitialized();
      const mouseAction: number = target === 'mouse:left' ? (down ? 1 : 2) : (down ? 3 : 4);
      ConnectionService.sendMouseEvent(this.lastAbsX, this.lastAbsY, mouseAction);
    }
  }

  moveGamepadPointer(x: number, y: number): void {
    if (!this.gamepadCanForward() || this.remoteWidth <= 0 || this.remoteHeight <= 0) return;
    const point: RemotePoint = this.updatePointerFromDelta(x, y);
    if (!this.relativeMouseEnabled) ConnectionService.sendMouseEvent(point.x, point.y, 0);
  }

  openGamepadMappingDialog(): void {
    const preferences = this.peerPreferences;
    if (!preferences || this.showGamepadMappingDialog || this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    this.gamepadMapper?.releaseAll();
    if (this.gamepadNativeStarted) { RustDeskNapi.stopGamepadMonitor(); this.gamepadNativeStarted = false; }
    this.setControlMenu('');
    this.showGamepadMappingDialog = true;
    try {
      this.gamepadMappingDialog = new CustomDialogController({
        builder: GamepadMappingDialog({ initial: this.gamepadMapping,
          onClose: () => { this.showGamepadMappingDialog = false },
          onSave: (mapping: GamepadMapping): boolean => {
            if (!this.remotePageVisible || this.peerPreferences !== preferences ||
              this.connectionStatus !== ConnectionStatus.CONNECTED || !validGamepadMapping(mapping)) return false;
            const previous: string = preferences.get('gamepad-map-v1') || JSON.stringify(defaultGamepadMapping());
            const next: string = JSON.stringify(mapping);
            if (!preferences.set('gamepad-map-v1', next)) return false;
            if (!preferences.flush()) { preferences.set('gamepad-map-v1', previous); return false; }
            this.gamepadMapping = decodeGamepadMapping(next);
            this.gamepadMapper?.setMapping(this.gamepadMapping);
            RustDeskNapi.appendDiagnosticLog('gamepad', 'mapping_saved');
            return true;
          } }),
        customStyle: true, autoCancel: false,
        cancel: () => { this.showGamepadMappingDialog = false }
      });
      this.gamepadMappingDialog.open();
    } catch (_error) {
      this.showGamepadMappingDialog = false;
      RustDeskNapi.appendDiagnosticLog('gamepad', 'mapping_editor_open_failed');
      this.showFileToast('无法打开手柄设置，请重试');
    }
  }

  loadGameModePreference(): void {
    this.gameModeEnabled = !this.fileOnly && this.peerPreferences?.get('game-mode') === '1';
    this.gameModePolicy.reset();
    this.gameModeAppliedFps = 0;
    this.gameModeRetryAfter = 0;
    this.gameModeEffectiveFps = 0;
    const result: number = RustDeskNapi.setGameMode(this.gameModeEnabled);
    ConnectionService.setGameTransportEnabled(this.gameModeEnabled);
    RustDeskNapi.appendDiagnosticLog('game-mode', `restore enabled=${this.gameModeEnabled ? 1 : 0} result=${result}`);
  }

  loadHighPerformancePreference(): void {
    this.highPerformanceEnabled = !this.fileOnly && this.peerPreferences?.get('high-performance-priority') === '1';
    const result: number = RustDeskNapi.setHighPerformance(this.highPerformanceEnabled);
    RustDeskNapi.appendDiagnosticLog('performance', `priority_restore enabled=${this.highPerformanceEnabled ? 1 : 0} result=${result}`);
  }

  setHighPerformance(enabled: boolean): void {
    if (this.fileOnly || this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    const previous: boolean = this.highPerformanceEnabled;
    const result: number = RustDeskNapi.setHighPerformance(enabled);
    if (result !== 0) {
      RustDeskNapi.setHighPerformance(previous);
      RustDeskNapi.appendDiagnosticLog('performance', `priority_toggle_failed result=${result}`);
      this.showFileToast('高性能模式切换失败，请重试');
      return;
    }
    this.highPerformanceEnabled = enabled;
    this.gameModePolicy.reset();
    this.gameModeAppliedFps = 0;
    this.gameModeRetryAfter = 0;
    if (!enabled && this.gameModeEnabled) {
      this.gameModeAppliedFps = RustDeskNapi.setGameFps(this.gameModePolicy.fps()) === 0 ? this.gameModePolicy.fps() : 0;
    }
    let saved: boolean = this.peerPreferences?.set('high-performance-priority', enabled ? '1' : '0') ?? false;
    if (saved) saved = this.peerPreferences?.flush() ?? false;
    RustDeskNapi.appendDiagnosticLog('performance', `priority_toggle enabled=${enabled ? 1 : 0} saved=${saved ? 1 : 0}`);
    const publicRelay: boolean = enabled && RustDeskNapi.isUsingPublicServer() && ConnectionService.getConnectionRoute() !== 1;
    this.showFileToast(!saved ? '高性能模式已切换，但设置未保存' : publicRelay ?
      '公共中继仍按原有规则限制码率和帧率' : enabled ?
      '高性能优先已开启，实际画质受远端和网络影响' : '已恢复自动画质策略');
  }

  setGameMode(enabled: boolean): void {
    if (this.fileOnly || this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    const previous: boolean = this.gameModeEnabled;
    const result: number = RustDeskNapi.setGameMode(enabled);
    if (result !== 0) {
      RustDeskNapi.setGameMode(previous);
      RustDeskNapi.appendDiagnosticLog('game-mode', `toggle_failed result=${result}`);
      this.showFileToast('游戏模式切换失败，请重试');
      return;
    }
    this.gameModeEnabled = enabled;
    if (!enabled) {
      if (this.gameScreenEditing) this.finishGameScreenEdit(false);
      this.gamepadMapper?.releaseDevice(-2);
      this.gameConsoleExpanded = false;
      if (!this.physicalGamepadEnabled && !this.virtualGamepadEnabled) this.stopGamepadPolling();
    } else if (this.gameScreenEnabled) this.startGamepadPolling();
    this.refreshGameScreenAvoidance();
    ConnectionService.setGameTransportEnabled(enabled);
    this.gameTransportHealth.reset();
    this.gameModePolicy.reset();
    this.gameModeAppliedFps = enabled ? 60 : 0;
    this.gameModeRetryAfter = 0;
    this.gameModeEffectiveFps = 0;
    let saved: boolean = this.peerPreferences?.set('game-mode', enabled ? '1' : '0') ?? false;
    if (saved) saved = this.peerPreferences?.flush() ?? false;
    RustDeskNapi.appendDiagnosticLog('game-mode', `toggle enabled=${enabled ? 1 : 0} saved=${saved ? 1 : 0}`);
    if (enabled) {
      if (!saved) this.showFileToast('游戏模式已切换，但设置未保存');
      this.showGameReconnectChoice();
    } else this.showFileToast(!saved ? '游戏模式已切换，但设置未保存' : '游戏模式已关闭，恢复原画质设置');
  }

  showGameReconnectChoice(): void {
    const peer = this.peerPreferences;
    const sessionGeneration = this.videoSessionGeneration;
    try {
      this.getUIContext().showAlertDialog({
        title: translate('游戏模式已开启', this.uiLanguage),
        message: translate('画质和输入优化已生效。UDP 优先需要重新连接，可能需要再次登录或验证。', this.uiLanguage),
        autoCancel: false,
        primaryButton: { value: translate('下次连接生效', this.uiLanguage), action: () => {} },
        secondaryButton: { value: translate('立即重新连接', this.uiLanguage), action: () => {
          if (!this.remotePageVisible || this.isLeavingAfterDisconnect || !this.gameModeEnabled ||
            this.peerPreferences !== peer || this.videoSessionGeneration !== sessionGeneration ||
            this.transferActive || this.uploadStaging || this.fileOperationBusy ||
            this.recordingActive || this.communicationCallActive || this.pipSurfaceOwned || this.privacyModeState > 0) {
            this.showFileToast('当前会话不适合重新连接，请稍后再试'); return;
          }
          const started = ConnectionService.reconnectForGameMode(() => {
            this.gamepadMapper?.releaseAll();
            this.releaseHeldMouseButtons('game_mode_reconnect');
            this.releaseRemoteNavigationKeys('game_mode_reconnect');
          });
          if (!started) { this.showFileToast('当前会话不适合重新连接，请稍后再试'); return; }
          this.rememberDisplayForReconnect();
          this.resetRemoteViewportForSession();
          this.displayStateInitialized = false;
          this.connectionStatus = ConnectionStatus.CONNECTING;
          this.reconnecting = true;
        } }
      });
    } catch (_error) {
      RustDeskNapi.appendDiagnosticLog('game-transport', 'manual_reconnect_prompt_unavailable');
      this.showFileToast('游戏模式已开启，下次连接优先尝试 UDP');
    }
  }

  updateGameTransportHealth(frame: VideoFrameInfo): void {
    const transport: number = ConnectionService.getConnectionTransport();
    if (!this.gameModeEnabled || !this.remotePageVisible || this.isLeavingAfterDisconnect ||
      this.disconnectConfirmationVisible || this.connectionStatus !== ConnectionStatus.CONNECTED ||
      !this.desktopWindowActive || RemoteSessionBackgroundTask.isAppBackground() || this.pipSurfaceOwned ||
      this.transferActive || this.uploadStaging || this.fileOperationBusy || this.recordingActive ||
      this.communicationCallActive || this.privacyModeState > 0 || frame.security !== 1 ||
      (transport !== 2 && transport !== 3)) {
      this.gameTransportHealth.reset();
      return;
    }
    const now: number = Date.now();
    if (this.gameTransportHealth.observe(frame.delaySampleSeq ?? 0, frame.delayMs ?? 0, now)) {
      if (ConnectionService.retryUnstableGameUdp(this.transferActive, frame.security ?? 0, () => {
        this.gamepadMapper?.releaseAll();
        this.releaseHeldMouseButtons('game_udp_fallback');
        this.releaseRemoteNavigationKeys('game_udp_fallback');
      })) {
        this.rememberDisplayForReconnect();
        RustDeskNapi.appendDiagnosticLog('game-transport',
          `quality_fallback delay_ms=${frame.delayMs ?? 0} sample_seq=${frame.delaySampleSeq ?? 0}`);
        this.gameTransportHealth.reset();
        this.connectionStatus = ConnectionStatus.CONNECTING;
        this.reconnecting = true;
        this.showFileToast('UDP 延迟持续过高，正在尝试 TCP 或中继');
      } else if (this.gameTransportLastDeferredAt === 0 || now - this.gameTransportLastDeferredAt >= 30000) {
        this.gameTransportLastDeferredAt = now;
        RustDeskNapi.appendDiagnosticLog('game-transport',
          `quality_fallback_deferred delay_ms=${frame.delayMs ?? 0} sample_seq=${frame.delaySampleSeq ?? 0} reason=scope_or_safety_gate`);
      }
    }
  }

  updateGameModePolicy(frame: VideoFrameInfo): void {
    this.gameModeEffectiveFps = this.gameModeEnabled ? (frame.gameEffectiveFps ?? 0) : 0;
    if (!this.gameModeEnabled || this.highPerformanceEnabled || this.connectionStatus !== ConnectionStatus.CONNECTED ||
      !this.desktopWindowActive || RemoteSessionBackgroundTask.isAppBackground() || this.pipSurfaceOwned || !frame.hasFrame) return;
    const queued: number = frame.queuedFrames ?? -1;
    const now: number = Date.now();
    const target: number = this.gameModePolicy.observe(queued, now);
    if (queued < 0 || target === this.gameModeAppliedFps || now < this.gameModeRetryAfter) return;
    const result: number = RustDeskNapi.setGameFps(target);
    if (result === 0) this.gameModeAppliedFps = target;
    else this.gameModeRetryAfter = now + 3000;
    RustDeskNapi.appendDiagnosticLog('game-mode', `fps_request target=${target} queue_frames=${queued} result=${result}`);
  }

  loadInputMode(): void {
    const savedMode: string = this.peerPreferences?.get('input-mode', this.inputModeOptionKey()) ??
      RustDeskNapi.getOption(this.inputModeOptionKey());
    this.inputMode = savedMode === INPUT_MODE_TOUCH ? INPUT_MODE_TOUCH : INPUT_MODE_MOUSE;
  }

  loadLocalCursorPreference(): void {
    this.showLocalCursor = (this.peerPreferences?.get('show-local-cursor', 'show-local-cursor') ??
      RustDeskNapi.getOption('show-local-cursor')) !== '0';
  }

  loadEdgeAutoPanPreference(): void {
    this.edgeAutoPanEnabled = (this.peerPreferences?.get('edge-auto-pan-enabled', 'edge-auto-pan-enabled') ??
      RustDeskNapi.getOption('edge-auto-pan-enabled')) === '1';
  }

  loadDisplaySwipePreference(): void {
    this.displaySwipeEnabled = this.peerPreferences?.get('three-finger-display-swipe') !== '0';
    this.lastDisplaySwipeAt = -1;
    RustDeskNapi.appendDiagnosticLog('display-swipe', `restored enabled=${this.displaySwipeEnabled} source=touchscreen`);
  }

  setDisplaySwipeEnabled(enabled: boolean): void {
    if (!this.peerPreferences?.set('three-finger-display-swipe', enabled ? '1' : '0')) {
      this.showFileToast('保存三指切屏设置失败，请重试'); return;
    }
    this.cancelActiveTouchGesture();
    this.displaySwipeEnabled = enabled;
    RustDeskNapi.appendDiagnosticLog('display-swipe', `preference enabled=${enabled}`);
  }

  canSwipeRemoteDisplays(): boolean {
    return !this.displaySwitchActive && this.displaySwipeEnabled && this.displayCount > 1 && this.remotePageVisible &&
      this.connectionStatus === ConnectionStatus.CONNECTED && !this.fileOnly &&
      this.desktopWindowActive !== false && !this.pipSurfaceOwned && !this.controlMenu &&
      !this.showGestureHelp && !this.showRemoteFileBrowser && !this.showCommunicationPanel &&
      !this.showToolbarOrderEditor && !this.showMobileActions && !this.disconnectConfirmationVisible &&
      !this.showKeyboardSettings && !this.showMouseSettings && !this.showOrientationDialog &&
      !this.showKeyboardMappingDialog && !this.showKeyboardCalibration;
  }

  clearDisplaySwitchHint(): void {
    if (this.displaySwitchHintTimer !== -1) clearTimeout(this.displaySwitchHintTimer);
    this.displaySwitchHintTimer = -1;
    this.displaySwitchHint = '';
  }

  clearDisplaySwitchTransition(): void {
    if (this.displaySwitchRequest) {
      this.traceDisplaySwitch(`clear target=${this.displaySwitchRequest.target} phase=${this.displaySwitchRequest.phase}`);
    }
    this.displaySwitchAnimationEpoch++;
    if (this.displaySwitchTimer !== -1) clearTimeout(this.displaySwitchTimer);
    this.displaySwitchTimer = -1;
    const snapshot: DisplaySwitchImage | undefined = this.displaySwitchImage;
    const incoming: DisplaySwitchImage | undefined = this.displaySwitchIncomingImage;
    this.displaySwitchRequest = undefined;
    this.displaySwitchImage = undefined;
    this.displaySwitchIncomingImage = undefined;
    this.displaySwitchImageReady = false;
    this.displaySwitchOutgoingX = 0;
    this.displaySwitchIncomingX = 0;
    this.displaySwitchActive = false;
    // Detach the Image before releasing the underlying pixel memory.
    if (snapshot) setTimeout(() => { this.releaseDisplaySwitchImage(snapshot.pixelMap); }, 64);
    if (incoming) setTimeout(() => { this.releaseDisplaySwitchImage(incoming.pixelMap); }, 64);
  }

  canAnimateDisplaySwitch(): boolean {
    return this.remotePageVisible && this.hasVideo && !this.fileOnly && !this.pipSurfaceOwned &&
      this.componentWidth > 0 && this.componentHeight > 0 && this.desktopWindowActive !== false &&
      this.connectionStatus === ConnectionStatus.CONNECTED && !RemoteSessionBackgroundTask.isAppBackground();
  }

  traceDisplaySwitch(message: string): void {
    // Only bounded transition metadata, never screenshots, peer IDs or content.
    // Mirror opt-in diagnostics to HiLog so device acceptance can inspect a
    // live session without disconnecting just to reach the export page.
    try {
      RustDeskNapi.appendDiagnosticLog('display-switch-animation', message);
      if (RustDeskNapi.getOption('diagnostic-log-enabled') === '1') {
        hilog.info(LOG_DOMAIN, 'StarRustDesk', 'display-switch-animation %{public}s', message);
      }
    } catch (_error) {}
  }

  releaseDisplaySwitchImage(pixelMap: image.PixelMap): void {
    try { pixelMap.release().catch(() => {}); } catch (_error) {}
  }

  captureDisplaySwitchImage(epoch: number): Promise<image.PixelMap | undefined> {
    const width: number = Math.round(this.remoteWidth);
    const height: number = Math.round(this.remoteHeight);
    const surface: string = this.readCurrentSurfaceId();
    // Bound memory and never queue multiple expensive captures. This is a
    // visual enhancement: unsupported/protected/HDR surfaces may reject it.
    if (this.displaySwitchCaptureBusy || !surface || !Number.isFinite(width * height) ||
      width < 1 || height < 1 || width * height > 9000000) {
      this.traceDisplaySwitch(`capture_skipped busy=${this.displaySwitchCaptureBusy} surface=${surface.length > 0} size=${width}x${height}`);
      return Promise.resolve(undefined);
    }
    const started: number = Date.now();
    this.displaySwitchCaptureBusy = true;
    return new Promise((resolve: (value: image.PixelMap | undefined) => void) => {
      let settled: boolean = false;
      const timeout: number = setTimeout(() => {
        settled = true;
        this.traceDisplaySwitch(`capture_timeout elapsed_ms=${Date.now() - started}`);
        resolve(undefined);
      }, 160);
      try {
        image.createPixelMapFromSurface(surface, { x: 0, y: 0, size: { width: width, height: height } })
          .then((pixelMap: image.PixelMap) => {
            this.displaySwitchCaptureBusy = false;
            clearTimeout(timeout);
            if (settled || epoch !== this.displaySwitchAnimationEpoch) {
              this.releaseDisplaySwitchImage(pixelMap);
              if (!settled) resolve(undefined);
              return;
            }
            settled = true;
            this.traceDisplaySwitch(`capture_ready elapsed_ms=${Date.now() - started}`);
            resolve(pixelMap);
          }).catch((error: BusinessError) => {
            this.displaySwitchCaptureBusy = false;
            clearTimeout(timeout);
            this.traceDisplaySwitch(`capture_failed code=${error.code ?? -1} elapsed_ms=${Date.now() - started}`);
            if (!settled) { settled = true; resolve(undefined); }
          });
      } catch (_error) {
        this.displaySwitchCaptureBusy = false;
        clearTimeout(timeout); settled = true; resolve(undefined);
      }
    });
  }

  async requestDisplaySwitch(display: number, direction: string = ''): Promise<void> {
    if (this.remoteResolutionSwitch !== undefined || this.virtualDisplayRequest !== undefined) return;
    if (this.displaySwitchActive || !this.remotePageVisible ||
      this.connectionStatus !== ConnectionStatus.CONNECTED || this.pipSurfaceOwned ||
      !Number.isInteger(display) || display < 0 || display >= this.displayCount || display === this.currentDisplay) return;
    if (this.isPcDevice() && RustDeskNapi.getSecondaryDisplayState().display === display) {
      RustDeskNapi.stopSecondaryDisplay();
      this.extendedRemoteDisplay = -1;
    }
    if (!this.canAnimateDisplaySwitch()) {
      this.traceDisplaySwitch(`skip target=${display} phase=preflight reason=viewport_unavailable video=${this.hasVideo} ` +
        `size=${this.componentWidth}x${this.componentHeight} active=${this.desktopWindowActive !== false} ` +
        `background=${RemoteSessionBackgroundTask.isAppBackground()}`);
      if (!this.switchDisplay(display)) this.showFileToast('屏幕切换失败，请重试');
      return;
    }
    this.clearDisplaySwitchTransition();
    const sign: number = direction === 'left' ? -1 : direction === 'right' ? 1 : display > this.currentDisplay ? -1 : 1;
    const request: DisplaySwitchRequest = new DisplaySwitchRequest(this.displaySwitchAnimationEpoch,
      this.currentDisplay, display, sign, this.componentWidth, this.componentHeight);
    this.displaySwitchRequest = request;
    this.traceDisplaySwitch(`prepare from=${request.from} target=${request.target} direction=${request.sign < 0 ? 'left' : 'right'}`);
    const displayWidth: number = this.getDisplayWidth();
    const displayHeight: number = this.getDisplayHeight();
    const zoom: number = this.zoomScale;
    const x: number = this.offsetX;
    const y: number = this.offsetY;
    this.cancelActiveTouchGesture();
    this.releaseVirtualMouseButtons();
    this.stopEdgeAutoPan();
    this.displaySwitchActive = true;
    const pixelMap: image.PixelMap | undefined = await this.captureDisplaySwitchImage(request.epoch);
    if (!this.validateDisplaySwitchRequest(request) || this.currentDisplay !== request.from) {
      if (pixelMap) this.releaseDisplaySwitchImage(pixelMap);
      if (this.displaySwitchRequest === request) this.clearDisplaySwitchTransition();
      return;
    }
    if (!pixelMap) { this.fallbackDisplaySwitch(request, 'old_capture_unavailable'); return; }
    request.phase = 'load_old';
    // Keep native video unmoved and visible while Image decodes. The copy has
    // no opaque background until onComplete confirms its pixels are ready.
    this.displaySwitchImage = new DisplaySwitchImage(pixelMap, displayWidth, displayHeight,
      request.width, request.height, zoom, x, y, request.epoch, true);
    this.setDisplaySwitchDeadline(request, 600, 'old_image_not_ready');
  }

  validateDisplaySwitchRequest(request: DisplaySwitchRequest): boolean {
    if (this.displaySwitchRequest !== request || request.epoch !== this.displaySwitchAnimationEpoch) return false;
    if (!this.canAnimateDisplaySwitch() || Math.abs(request.width - this.componentWidth) >= 1 ||
      Math.abs(request.height - this.componentHeight) >= 1) {
      this.clearDisplaySwitchTransition(); return false;
    }
    return true;
  }

  setDisplaySwitchDeadline(request: DisplaySwitchRequest, duration: number, reason: string): void {
    if (this.displaySwitchTimer !== -1) clearTimeout(this.displaySwitchTimer);
    this.displaySwitchTimer = setTimeout(() => {
      this.displaySwitchTimer = -1;
      if (this.validateDisplaySwitchRequest(request)) this.fallbackDisplaySwitch(request, reason);
    }, duration);
  }

  fallbackDisplaySwitch(request: DisplaySwitchRequest, reason: string): void {
    if (!this.validateDisplaySwitchRequest(request)) return;
    const commit: boolean = !request.committed && this.currentDisplay === request.from;
    this.traceDisplaySwitch(`skip target=${request.target} phase=${request.phase} reason=${reason}`);
    this.clearDisplaySwitchTransition();
    // Failure before the old copy is painted is a direct switch, never a
    // delayed slide. A failure after switching must not send a second request.
    if (commit && !this.switchDisplay(request.target)) this.showFileToast('屏幕切换失败，请重试');
  }

  afterDisplaySwitchPaint(request: DisplaySwitchRequest, apply: () => void): void {
    try {
      // Image onComplete means decoded, not presented. The first frame consumes
      // pending UI updates; the second starts after that frame was submitted.
      // This does not wait for idle time or claim a hardware-present fence.
      this.getUIContext().postFrameCallback(new DisplaySwitchPaintCallback(() => {
        if (!this.validateDisplaySwitchRequest(request)) return;
        try {
          this.getUIContext().postFrameCallback(new DisplaySwitchPaintCallback(() => {
            if (!this.validateDisplaySwitchRequest(request)) return;
            this.traceDisplaySwitch(`frames_submitted target=${request.target} phase=${request.phase}`);
            apply();
          }));
        } catch (_error) { this.fallbackDisplaySwitch(request, 'frame_callback_unavailable'); }
      }));
    } catch (_error) { this.fallbackDisplaySwitch(request, 'frame_callback_unavailable'); }
  }

  matchesDisplaySwitchImage(snapshot: DisplaySwitchImage, outgoing: boolean, request: DisplaySwitchRequest): boolean {
    const current: DisplaySwitchImage | undefined = outgoing ? this.displaySwitchImage : this.displaySwitchIncomingImage;
    // ArkUI wraps @State objects (and @Builder parameters); a callback can
    // refer to the same snapshot through a different proxy. Never use ===
    // here. One snapshot per role per epoch gives a stable, stale-safe token.
    return current !== undefined && snapshot.epoch === request.epoch && current.epoch === request.epoch &&
      snapshot.outgoing === outgoing && current.outgoing === outgoing;
  }

  onDisplaySwitchImageReady(snapshot: DisplaySwitchImage, outgoing: boolean): void {
    const request: DisplaySwitchRequest | undefined = this.displaySwitchRequest;
    if (!request || !this.validateDisplaySwitchRequest(request)) return;
    const matches: boolean = this.matchesDisplaySwitchImage(snapshot, outgoing, request);
    this.traceDisplaySwitch(`image_callback target=${request.target} role=${outgoing ? 'old' : 'new'} ` +
      `phase=${request.phase} matches=${matches} epoch=${snapshot.epoch} expected_epoch=${request.epoch}`);
    if (!matches) return;
    if (outgoing) {
      if (request.phase !== 'load_old') return;
      request.phase = 'paint_old';
      this.displaySwitchImageReady = true;
      this.traceDisplaySwitch(`image_ready target=${request.target} role=old`);
      this.afterDisplaySwitchPaint(request, () => { this.commitDisplaySwitchTransition(request); });
    } else {
      if (request.phase !== 'load_new') return;
      request.phase = 'paint_new';
      // The incoming copy loaded at x=0 behind the opaque old copy, avoiding
      // offscreen culling of Image readiness callbacks. Only this copy moves.
      this.displaySwitchIncomingX = -request.sign * request.width;
      this.traceDisplaySwitch(`image_ready target=${request.target} role=new`);
      this.afterDisplaySwitchPaint(request, () => { this.startDisplaySwitchTransition(request); });
    }
  }

  onDisplaySwitchImageError(snapshot: DisplaySwitchImage, outgoing: boolean): void {
    const request: DisplaySwitchRequest | undefined = this.displaySwitchRequest;
    if (!request || !this.matchesDisplaySwitchImage(snapshot, outgoing, request)) return;
    this.fallbackDisplaySwitch(request, outgoing ? 'old_image_error' : 'new_image_error');
  }

  commitDisplaySwitchTransition(request: DisplaySwitchRequest): void {
    if (!this.validateDisplaySwitchRequest(request) || request.phase !== 'paint_old') return;
    if (this.currentDisplay !== request.from) { this.clearDisplaySwitchTransition(); return; }
    const frame: VideoFrameInfo = RustDeskNapi.getVideoFrame();
    request.rendered = frame.renderedFrames ?? 0;
    request.received = frame.totalFrames ?? 0;
    request.generation = frame.generation ?? 0;
    if (this.displaySwitchTimer !== -1) clearTimeout(this.displaySwitchTimer);
    this.displaySwitchTimer = -1;
    this.traceDisplaySwitch(`cover_committed target=${request.target}`);
    if (!this.switchDisplay(request.target)) {
      this.clearDisplaySwitchTransition(); this.showFileToast('屏幕切换失败，请重试'); return;
    }
    request.committed = true;
    request.phase = 'wait_video';
    request.started = Date.now();
    this.touchSequenceDraining = true;
    this.ignoreTouchUntilNextDown = true;
    this.waitDisplaySwitchFrame(request);
  }

  waitDisplaySwitchFrame(request: DisplaySwitchRequest): void {
    if (!this.validateDisplaySwitchRequest(request) || request.phase !== 'wait_video') return;
    if (this.currentDisplay !== request.target) { this.clearDisplaySwitchTransition(); return; }
    const frame: VideoFrameInfo = RustDeskNapi.getVideoFrame();
    if ((frame.generation ?? 0) !== request.generation) { this.clearDisplaySwitchTransition(); return; }
    const elapsed: number = Date.now() - request.started;
    const layoutReady: boolean = frame.width === this.remoteWidth && frame.height === this.remoteHeight &&
      this.surfaceRebindTimer === -1;
    if (!layoutReady) request.rendered = frame.renderedFrames ?? 0;
    // Receive AND presentation progress are required. These are visual
    // readiness signals, not a protocol acknowledgement of the selected display.
    if (layoutReady && frame.hasFrame && (frame.totalFrames ?? 0) > request.received &&
      (frame.renderedFrames ?? 0) > request.rendered) {
      this.traceDisplaySwitch(`video_ready target=${request.target} wait_ms=${elapsed}`);
      this.prepareIncomingDisplaySwitchImage(request);
      return;
    }
    if (elapsed >= 1200) { this.fallbackDisplaySwitch(request, 'frame_wait_timeout'); return; }
    this.displaySwitchTimer = setTimeout(() => {
      this.displaySwitchTimer = -1;
      this.waitDisplaySwitchFrame(request);
    }, 40);
  }

  async prepareIncomingDisplaySwitchImage(request: DisplaySwitchRequest): Promise<void> {
    if (!this.validateDisplaySwitchRequest(request) || request.phase !== 'wait_video') return;
    request.phase = 'capture_new';
    const displayWidth: number = this.getDisplayWidth();
    const displayHeight: number = this.getDisplayHeight();
    const remoteWidth: number = this.remoteWidth;
    const remoteHeight: number = this.remoteHeight;
    const zoom: number = this.zoomScale;
    const x: number = this.offsetX;
    const y: number = this.offsetY;
    const pixelMap: image.PixelMap | undefined = await this.captureDisplaySwitchImage(request.epoch);
    if (!this.validateDisplaySwitchRequest(request)) {
      if (pixelMap) this.releaseDisplaySwitchImage(pixelMap);
      return;
    }
    if (!pixelMap || this.currentDisplay !== request.target || this.remoteWidth !== remoteWidth ||
      this.remoteHeight !== remoteHeight || this.surfaceRebindTimer !== -1) {
      if (pixelMap) this.releaseDisplaySwitchImage(pixelMap);
      this.fallbackDisplaySwitch(request, 'new_capture_unavailable'); return;
    }
    request.phase = 'load_new';
    this.displaySwitchIncomingImage = new DisplaySwitchImage(pixelMap, displayWidth, displayHeight,
      request.width, request.height, zoom, x, y, request.epoch, false);
    this.setDisplaySwitchDeadline(request, 600, 'new_image_not_ready');
  }

  startDisplaySwitchTransition(request: DisplaySwitchRequest): void {
    if (!this.validateDisplaySwitchRequest(request) || request.phase !== 'paint_new') return;
    request.phase = 'animating';
    this.traceDisplaySwitch(`begin target=${request.target} direction=${request.sign < 0 ? 'left' : 'right'} duration_ms=300 style=snapshot_slide`);
    this.setDisplaySwitchDeadline(request, 500, 'animation_completion_timeout');
    try {
      this.getUIContext().animateTo({ duration: 300, curve: Curve.EaseInOut, onFinish: () => {
        if (!this.validateDisplaySwitchRequest(request)) return;
        request.phase = 'handoff';
        // Keep the full incoming copy until its final position is painted.
        // Removing both layers then reveals the unmoved live Surface below it.
        this.afterDisplaySwitchPaint(request, () => {
          this.traceDisplaySwitch(`end target=${request.target}`);
          this.clearDisplaySwitchTransition();
        });
      } }, () => {
        this.displaySwitchOutgoingX = request.sign * request.width;
        this.displaySwitchIncomingX = 0;
      });
    } catch (_error) { this.fallbackDisplaySwitch(request, 'animation_unavailable'); }
  }

  showDisplaySwitchHint(display: number): void {
    this.clearDisplaySwitchHint();
    this.displaySwitchHint = `屏幕 ${display + 1} / ${this.displayCount}`;
    this.displaySwitchHintTimer = setTimeout(() => {
      this.displaySwitchHintTimer = -1;
      this.displaySwitchHint = '';
    }, 1200);
  }

  compatibilityOptionKey(name: string): string {
    return inputCompatibilityKey(this.peerPreferences ? this.peerPreferenceServer :
      RustDeskNapi.getOption('custom-rendezvous-server'), this.connectedPeerId, name);
  }

  startKeyboardLayout(): void {
    const preferences = this.peerPreferences;
    if (!preferences || this.fileOnly) return;
    const stored: string = preferences.get('keyboard-layout-mode');
    this.keyboardLayoutMode = stored === 'system' || stored === 'apple' ? stored : 'auto';
    if (!this.keyboardLayoutService) {
      this.keyboardLayoutService = new PhysicalKeyboardLayoutService((state: KeyboardLayoutSnapshot) => {
        if (this.remotePageVisible && this.peerPreferences === preferences) this.keyboardLayoutState = state;
      }, (swap: boolean, bindings: KeyboardLayoutBinding[]) => {
        if (this.remotePageVisible && this.peerPreferences === preferences)
          ConnectionService.configureHardwareKeyboardLayout(swap, bindings);
      });
    }
    this.keyboardLayoutService.start(this.keyboardLayoutMode);
  }

  keyboardLayoutStatus(): string {
    const state = this.keyboardLayoutState;
    if (!state.ready) return '无法可靠读取键盘信息，保持系统原样';
    if (state.count === 0) return '连接实体键盘后可校准 Command / Option';
    if (this.keyboardLayoutMode === 'system') return '当前按系统原样发送，不应用布局校准';
    if (state.count > 1) return this.keyboardLayoutMode === 'apple' ?
      '检测到多个键盘输入设备，可按目标键盘上的按键进行校准' : '检测到多个键盘，可选择苹果布局修正进行校准';
    if (!state.calibrated && this.keyboardLayoutMode === 'apple') return '尚未校准，请点击下方按钮开始校准';
    if (!state.calibrated) return '尚未校准，保持原样；键位不对时请选择苹果布局修正';
    if (!state.fingerprint) return '此键盘无法稳定识别，校准只用于本次会话';
    return state.swap ? '已恢复校准：Command / Option 互换' : '已恢复校准：Command / Option 原样';
  }

  loadKeyboardSubmitPreference(): void {
    this.keyboardHideOnSubmit = this.peerPreferences?.get('keyboard-hide-on-submit') === '1';
  }

  setKeyboardSubmitPreference(enabled: boolean): void {
    if (!this.saveKeyboardFlag('keyboard-hide-on-submit', enabled)) return;
    this.keyboardHideOnSubmit = enabled;
    RustDeskNapi.appendDiagnosticLog('input-keyboard', `hide_on_submit=${enabled ? 1 : 0}`);
  }

  setSoftKeyboardMap(enabled: boolean): void {
    if (!this.softKeyboardMapSupported || this.softKeyboardMap === enabled ||
      !this.saveKeyboardFlag('soft-keyboard-map', enabled)) return;
    this.softKeyboardMap = enabled;
    RustDeskNapi.appendDiagnosticLog('input-keyboard', `soft_map=${enabled ? 1 : 0}`);
  }

  saveKeyboardFlag(name: string, enabled: boolean): boolean {
    const preferences = this.peerPreferences;
    if (!preferences || !this.remotePageVisible || this.connectionStatus !== ConnectionStatus.CONNECTED) return false;
    const previous: string = preferences.get(name) || '0';
    if (!preferences.set(name, enabled ? '1' : '0')) {
      this.showFileToast('保存键盘设置失败，请重试');
      return false;
    }
    if (!preferences.flush()) {
      preferences.set(name, previous);
      this.showFileToast('保存键盘设置失败，请重试');
      return false;
    }
    return true;
  }

  setKeyboardLayoutMode(mode: string): void {
    const preferences = this.peerPreferences;
    if (!preferences || !['auto', 'system', 'apple'].includes(mode) ||
      !this.remotePageVisible || this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    const previous: string = preferences.get('keyboard-layout-mode') || 'auto';
    if (!preferences.set('keyboard-layout-mode', mode)) return;
    if (!preferences.flush()) {
      preferences.set('keyboard-layout-mode', previous);
      this.showFileToast('保存键盘布局失败，请重试'); return;
    }
    this.releaseRemoteNavigationKeys('layout_mode'); this.releaseVirtualModifiers();
    ConnectionService.releaseModifiers();
    this.keyboardLayoutMode = mode;
    this.keyboardLayoutService?.setMode(mode);
    RustDeskNapi.appendDiagnosticLog('input-layout', `mode_changed mode=${mode}`);
  }

  openKeyboardSettings(): void {
    if (this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    this.releaseHeldMouseButtons('keyboard_settings'); this.stopEdgeAutoPan();
    this.releaseRemoteNavigationKeys('keyboard_settings'); this.releaseVirtualModifiers();
    ConnectionService.releaseModifiers();
    if (this.showKeyboardPanel) this.closeRemoteKeyboard();
    this.setControlMenu(''); this.showGestureHelp = this.showMouseSettings = false;
    this.showKeyboardSettings = true;
  }

  openMouseSettings(): void {
    this.openKeyboardSettings();
    if (this.showKeyboardSettings) { this.showKeyboardSettings = false; this.showMouseSettings = true; }
  }

  closeInputSettings(): void {
    // Discard events queued while the modal owned keyboard focus before opening
    // remote input again. A fast Save/Close must not replay calibration keys.
    try { RustDeskNapi.takeNativeInputEvents(); }
    catch (_error) { RustDeskNapi.appendDiagnosticLog('input-layout', 'modal_queue_discard_failed'); }
    this.hardwareModifierTrackingActive = false;
    ConnectionService.releaseModifiers();
    this.showKeyboardSettings = this.showMouseSettings = false;
  }

  openKeyboardLayoutCalibration(): void {
    const preferences = this.peerPreferences;
    const service = this.keyboardLayoutService;
    if (!preferences || !service || this.showKeyboardCalibration ||
      this.connectionStatus !== ConnectionStatus.CONNECTED || this.keyboardLayoutMode !== 'apple') return;
    const captured: KeyboardLayoutSnapshot = service.snapshot();
    const candidates: number[] = service.calibrationDeviceIds();
    if (!captured.ready || candidates.length === 0) return;
    this.releaseRemoteNavigationKeys('layout_calibration'); this.releaseVirtualModifiers();
    ConnectionService.releaseModifiers(); this.setControlMenu('');
    this.showKeyboardSettings = false; this.showKeyboardCalibration = true;
    try {
      this.keyboardCalibrationDialog = new CustomDialogController({
        builder: KeyboardLayoutCalibrationDialog({ deviceId: -1, deviceIds: candidates, deviceName: captured.deviceName,
          onSave: (swap: boolean, deviceIds?: number[]): boolean => {
            if (!this.remotePageVisible || this.peerPreferences !== preferences ||
              this.keyboardLayoutService !== service || this.connectionStatus !== ConnectionStatus.CONNECTED ||
              this.keyboardLayoutMode !== 'apple') return false;
            const selected: number[] = deviceIds ?? (captured.deviceId >= 0 ? [captured.deviceId] : []);
            return service.saveCalibrationForDevices(captured.revision, selected, swap);
          },
          onClose: () => {
            this.showKeyboardCalibration = false;
            ConnectionService.releaseModifiers();
            this.showKeyboardSettings = this.remotePageVisible && this.connectionStatus === ConnectionStatus.CONNECTED;
          } }),
        customStyle: true, autoCancel: false,
        cancel: () => {
          this.showKeyboardCalibration = false;
          ConnectionService.releaseModifiers();
          this.showKeyboardSettings = this.remotePageVisible && this.connectionStatus === ConnectionStatus.CONNECTED;
        }
      });
      this.keyboardCalibrationDialog.open();
    } catch (_error) {
      this.showKeyboardCalibration = false; this.showKeyboardSettings = true;
      RustDeskNapi.appendDiagnosticLog('input-layout', 'calibration_open_failed');
      this.showFileToast('无法打开键盘校准，请重试');
    }
  }

  @Builder
  buildKeyboardSettingsOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      Column({ space: 12 }) {
        Text(translate('键盘设置', this.uiLanguage)).fontSize(20).fontWeight(FontWeight.Bold)
          .fontColor(this.primaryTextColor()).width('100%')
        Scroll() {
          Column({ space: 12 }) { this.buildKeyboardSettingsOptions(); }
            .width('100%').alignItems(HorizontalAlign.Start)
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
        Button(translate('关闭', this.uiLanguage)).width('100%').fontSize(14)
          .constraintSize({ minHeight: 44 + Math.max(0, this.uiFontScale - 1) * 18 })
          .onClick(() => { this.closeInputSettings(); })
          .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
      }.width(Math.min(520, Math.max(1, this.pageWidth - 32))).height('80%').padding(20).borderRadius(20)
        .backgroundColor(this.isDarkMode ? '#1E2A3A' : '#FFFFFF')
        .onClick(() => {})
    }.width('100%').height('100%').backgroundColor('#66000000').zIndex(100).onClick(() => {})
  }

  loadInputCompatibility(): void {
    const remap: string = this.peerPreferences?.get('keyboard-remap-v1') ?? '';
    this.keyboardRemappingEnabled = decodeKeyboardRemap(remap).enabled;
    ConnectionService.configureKeyboardRemapping(remap);
    this.startKeyboardLayout();
    const capabilities: number = RustDeskNapi.getInputCapabilities();
    this.oneKvmPeer = (capabilities & 1) !== 0;
    this.softKeyboardMapSupported = (capabilities & 16) !== 0;
    this.softKeyboardMap = this.softKeyboardMapSupported && this.peerPreferences?.get('soft-keyboard-map') === '1';
    this.relativeMouseSupported = (capabilities & 2) !== 0;
    this.keyboardCompatibilityMode = selectedKeyboardMode(this.peerPreferences?.get('keyboard-compat',
      this.compatibilityOptionKey('keyboard')) ?? RustDeskNapi.getOption(this.compatibilityOptionKey('keyboard')));
    this.cursorCompatibilityMode = selectedCursorMode(this.peerPreferences?.get('cursor-compat',
      this.compatibilityOptionKey('cursor')) ?? RustDeskNapi.getOption(this.compatibilityOptionKey('cursor')));
    const savedMouse: string = this.peerPreferences?.get('relative-mouse', this.compatibilityOptionKey('relative')) ??
      RustDeskNapi.getOption(this.compatibilityOptionKey('relative'));
    this.relativeMouseEnabled = this.relativeMouseSupported &&
      (savedMouse === '1' || (savedMouse === '' && this.oneKvmPeer));
    if (this.relativeMouseEnabled) this.inputMode = INPUT_MODE_MOUSE;
    this.applyInputCompatibility();
    this.inputCompatibilityLoaded = true;
  }

  applyInputCompatibility(): void {
    this.releaseHeldMouseButtons('input_mode_change');
    this.stopEdgeAutoPan();
    this.relativePointerSampleValid = false;
    ConnectionService.configureInputModes(this.keyboardCompatibilityMode, this.relativeMouseEnabled);
    this.updateSystemPointerVisibility();
    RustDeskNapi.appendDiagnosticLog('input', `compatibility keyboard=${this.keyboardCompatibilityMode} ` +
      `soft_map=${this.softKeyboardMap} one_kvm=${this.oneKvmPeer} relative=${this.relativeMouseEnabled} cursor=${this.cursorCompatibilityMode}`);
  }

  suppressCompatibilityCursor(): boolean {
    return shouldSuppressCursor(this.cursorCompatibilityMode, this.oneKvmPeer);
  }

  setRelativeMouse(enabled: boolean): void {
    this.releaseHeldMouseButtons('relative_mode_change');
    if (this.relativeMouseEnabled !== (enabled && this.relativeMouseSupported)) {
      this.pointerDelivery?.invalidateQueuedMove();
    }
    this.relativeMouseEnabled = enabled && this.relativeMouseSupported;
    if (this.relativeMouseEnabled) this.setInputMode(INPUT_MODE_MOUSE);
    this.peerPreferences?.set('relative-mouse', this.relativeMouseEnabled ? '1' : '0');
    this.applyInputCompatibility();
  }

  @Builder
  buildKeyboardSettingsOptions() {
    if (this.softKeyboardMapSupported) {
      Row({ space: 8 }) {
        Text(translate('软键盘输入方式', this.uiLanguage)).fontSize(14).fontColor(this.primaryTextColor()).layoutWeight(1)
        Select([{ value: translate('智能输入', this.uiLanguage) }, { value: translate('模拟实体键盘', this.uiLanguage) }])
          .selected(this.softKeyboardMap ? 1 : 0)
          .value(translate(this.softKeyboardMap ? '模拟实体键盘' : '智能输入', this.uiLanguage))
          .onSelect((index: number) => { this.setSoftKeyboardMap(index === 1); })
      }.width('100%')
      Text(translate('VirtualBox 等虚拟机无法输入或出现错键时，可模拟美式键盘输入英文、数字和半角符号。中文和粘贴仍按原方式发送。', this.uiLanguage))
        .fontSize(11).fontColor(this.secondaryTextColor()).width('100%')
    }
    Row({ space: 8 }) {
      Text(translate('提交后收起键盘', this.uiLanguage)).fontSize(14)
        .fontColor(this.primaryTextColor()).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.keyboardHideOnSubmit })
        .accessibilityText(translate('提交后收起键盘', this.uiLanguage))
        .onChange((value: boolean) => { this.setKeyboardSubmitPreference(value); })
    }.width('100%')
    Text(translate('开启后，输入法提交会发送回车并收起键盘；关闭时点击远端仍可连续输入。设置按远端设备保存。', this.uiLanguage))
      .fontSize(11).fontColor(this.secondaryTextColor()).width('100%')
    Row() {
      Text(translate('键盘模式', this.uiLanguage)).fontSize(14).fontColor(this.primaryTextColor()).layoutWeight(1)
      Select([{ value: translate('自动', this.uiLanguage) }, { value: translate('1:1 映射', this.uiLanguage) }, { value: translate('传统', this.uiLanguage) }])
        .selected(this.keyboardCompatibilityMode)
        .value(translate(this.keyboardCompatibilityMode === 1 ? '1:1 映射' :
          this.keyboardCompatibilityMode === 2 ? '传统' : '自动', this.uiLanguage))
        .onSelect((index: number) => {
          this.releaseRemoteNavigationKeys('keyboard_mode');
          ConnectionService.releaseModifiers();
          this.keyboardCompatibilityMode = index;
          this.peerPreferences?.set('keyboard-compat', index.toString());
          this.applyInputCompatibility();
        })
    }.width('100%')
    Text(translate('自动：One-KVM 使用传统键盘，其他设备保持原有输入方式；输入法文字仍由本地输入法提交。', this.uiLanguage))
      .fontSize(11).fontColor(this.secondaryTextColor()).width('100%')
    Row() {
      Text(translate('键盘布局', this.uiLanguage)).fontSize(14).fontColor(this.primaryTextColor()).layoutWeight(1)
      Select([{ value: translate('自动', this.uiLanguage) }, { value: translate('系统原样', this.uiLanguage) },
        { value: translate('苹果布局修正', this.uiLanguage) }])
        .selected(this.keyboardLayoutMode === 'system' ? 1 : this.keyboardLayoutMode === 'apple' ? 2 : 0)
        .value(translate(this.keyboardLayoutMode === 'system' ? '系统原样' :
          this.keyboardLayoutMode === 'apple' ? '苹果布局修正' : '自动', this.uiLanguage))
        .onSelect((index: number) => { this.setKeyboardLayoutMode(index === 1 ? 'system' : index === 2 ? 'apple' : 'auto'); })
    }.width('100%')
    Text(translate('自动只恢复已校准的键盘，不按品牌强制交换；系统原样忽略布局校准。', this.uiLanguage))
      .fontSize(11).fontColor(this.secondaryTextColor()).width('100%')
    Text(this.keyboardLayoutState.deviceName || translate(this.keyboardLayoutState.ready ?
      '未检测到唯一的实体键盘' : '键盘信息暂不可用', this.uiLanguage))
      .fontSize(12).wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.LocalDevice)
      .fontColor(this.secondaryTextColor()).width('100%')
    Text(translate(this.keyboardLayoutStatus(), this.uiLanguage)).fontSize(12)
      .fontColor(this.secondaryTextColor()).width('100%')
    if (this.keyboardLayoutMode === 'apple') {
      Button(translate('校准 Command / Option', this.uiLanguage))
        .width('100%').constraintSize({ minHeight: 44 + Math.max(0, this.uiFontScale - 1) * 18 }).fontSize(13)
        .enabled(this.keyboardLayoutState.ready && this.keyboardLayoutState.count > 0)
        .onClick(() => { this.openKeyboardLayoutCalibration(); })
        .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
    }
    Button(translate(this.keyboardRemappingEnabled ? '自定义键盘映射：已开启' : '自定义键盘映射：关闭', this.uiLanguage))
      .width('100%').constraintSize({ minHeight: 44 }).fontSize(13)
      .fontColor(this.primaryTextColor()).backgroundColor(this.mutedSurfaceColor())
      .onClick(() => { this.openKeyboardMappingDialog(); })
      .attributeModifier(new ReadableButtonModifier(this.roundedRectButtons))
    Text(translate('自定义映射的对应键规则优先；布局校准不会修改或重复套用已有规则。', this.uiLanguage))
      .fontSize(11).fontColor(this.secondaryTextColor()).width('100%')
  }

  @Builder
  buildInputCompatibilityOptions() {
    Text(translate('鼠标兼容（仅当前设备）', this.uiLanguage))
      .fontSize(15).fontWeight(FontWeight.Medium).fontColor(this.primaryTextColor()).width('100%')
    Row() {
      Text(translate('相对鼠标', this.uiLanguage)).fontSize(14).fontColor(this.primaryTextColor()).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.relativeMouseEnabled })
        .enabled(this.relativeMouseSupported)
        .onChange((value: boolean) => { this.setRelativeMouse(value); })
    }.width('100%')
    Text(translate(this.relativeMouseSupported ?
      '发送真实移动增量，仅显示远端光标。触屏可反复滑动；实体鼠标可移出画面操作本地按钮，重新进入不会跳位。关闭此开关恢复绝对模式。' :
      '当前远端未声明支持相对鼠标；需要兼容的 Windows/One-KVM 端及 RustDesk 1.4.5 或以上协议。', this.uiLanguage))
      .fontSize(11).fontColor(this.secondaryTextColor()).width('100%')
    Row() {
      Text(translate('远端光标来源', this.uiLanguage)).fontSize(14).fontColor(this.primaryTextColor()).layoutWeight(1)
      Select([{ value: translate('自动', this.uiLanguage) }, { value: translate('画面内嵌', this.uiLanguage) }, { value: translate('独立光标', this.uiLanguage) }])
        .selected(this.cursorCompatibilityMode === 'embedded' ? 1 : (this.cursorCompatibilityMode === 'separate' ? 2 : 0))
        .value(this.cursorCompatibilityMode === 'embedded' ? '画面内嵌' : (this.cursorCompatibilityMode === 'separate' ? '独立光标' : '自动'))
        .onSelect((index: number) => {
          this.cursorCompatibilityMode = index === 1 ? 'embedded' : (index === 2 ? 'separate' : 'auto');
          this.peerPreferences?.set('cursor-compat', this.cursorCompatibilityMode);
          this.updateSystemPointerVisibility();
        })
    }.width('100%')
    Text(translate('自动识别 One-KVM 的画面内嵌光标；若出现双鼠标可选择“画面内嵌”，停止额外绘制。相对模式始终隐藏本地指针。', this.uiLanguage))
      .fontSize(11).fontColor(this.secondaryTextColor()).width('100%')
  }

  openKeyboardMappingDialog(): void {
    const preferences = this.peerPreferences;
    if (!preferences || this.showKeyboardMappingDialog || this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    this.releaseHeldMouseButtons('mapping_editor');
    this.stopEdgeAutoPan();
    this.releaseRemoteNavigationKeys('mapping_editor');
    this.releaseVirtualModifiers();
    ConnectionService.releaseModifiers();
    if (this.showKeyboardPanel) this.closeRemoteKeyboard();
    this.setControlMenu('');
    this.showKeyboardMappingDialog = true;
    this.showKeyboardSettings = false;
    try {
    this.keyboardMappingDialog = new CustomDialogController({
      builder: KeyboardMappingDialog({ initial: preferences.get('keyboard-remap-v1'),
        onClose: () => {
          this.showKeyboardMappingDialog = false;
          this.showKeyboardSettings = this.remotePageVisible && this.connectionStatus === ConnectionStatus.CONNECTED;
        },
        onSave: (value: string): boolean => {
          if (!this.remotePageVisible || this.peerPreferences !== preferences ||
            this.connectionStatus !== ConnectionStatus.CONNECTED) return false;
          const previous: string = preferences.get('keyboard-remap-v1') || JSON.stringify(decodeKeyboardRemap(''));
          if (!preferences.set('keyboard-remap-v1', value)) return false;
          if (!preferences.flush()) {
            preferences.set('keyboard-remap-v1', previous);
            return false;
          }
          this.releaseRemoteNavigationKeys('mapping_change');
          this.releaseVirtualModifiers();
          ConnectionService.configureKeyboardRemapping(value);
          this.keyboardRemappingEnabled = decodeKeyboardRemap(value).enabled;
          return true;
        } }),
      customStyle: true, autoCancel: false,
      cancel: () => {
        this.showKeyboardMappingDialog = false;
        this.showKeyboardSettings = this.remotePageVisible && this.connectionStatus === ConnectionStatus.CONNECTED;
      }
    });
    this.keyboardMappingDialog.open();
    } catch (_error) {
      this.showKeyboardMappingDialog = false;
      this.showKeyboardSettings = this.remotePageVisible && this.connectionStatus === ConnectionStatus.CONNECTED;
      RustDeskNapi.appendDiagnosticLog('input-remap', 'editor_open_failed');
      this.showFileToast('无法打开键盘映射设置，请重试');
    }
  }

  loadVirtualMousePreference(): void {
    this.showVirtualMouse = (this.peerPreferences?.get('show-virtual-mouse', 'show-virtual-mouse') ??
      RustDeskNapi.getOption('show-virtual-mouse')) === '1';
  }

  setVirtualMouseEnabled(enabled: boolean): void {
    if (this.directTouchStart || this.viewportPanActive) this.cancelActiveTouchGesture();
    this.directTapAnchor = undefined;
    this.releaseVirtualMouseButtons();
    if (this.showVirtualMouse !== enabled) this.pointerDelivery?.invalidateQueuedMove();
    this.showVirtualMouse = enabled;
    this.peerPreferences?.set('show-virtual-mouse', enabled ? '1' : '0');
    if (enabled) {
      this.ensurePointerInitialized();
      this.initializeVirtualMousePosition(true);
      this.syncVirtualMouseToCurrentPointer();
    } else {
      this.virtualMouseDragActive = false;
      this.virtualMouseInitialized = false;
      this.virtualMouseLastTouchResolvedAt = 0;
      this.resetVirtualMouseButtonTouch();
      this.resetVirtualMouseWheelTouch();
      this.stopEdgeAutoPan();
      this.clampViewportOffset();
    }
    RustDeskNapi.appendDiagnosticLog('input', `virtual_mouse enabled=${enabled ? 1 : 0}`);
  }

  loadToolbarOrderPreferences(): void {
    this.controlToolbarOrder = this.readToolbarOrder(
      'remote-control-toolbar-order', CONTROL_TOOLBAR_DEFAULT_ORDER);
    this.keyboardToolbarOrder = this.readToolbarOrder(
      'remote-keyboard-toolbar-order', KEYBOARD_TOOLBAR_DEFAULT_ORDER);
    this.keyboardMoreOrder = this.readToolbarOrder(
      'remote-keyboard-more-order', KEYBOARD_MORE_DEFAULT_ORDER);
  }

  togglePrivacyMode(): void {
    const enable: boolean = this.privacyModeState !== 2;
    const result: number = RustDeskNapi.setPrivacyMode(enable);
    RustDeskNapi.appendDiagnosticLog('remote-security',
      `privacy_user_toggle on=${enable} result=${result}`);
    if (result === 0) {
      this.privacyModeState = 1;
    } else {
      this.showFileToast(result === -3 ? '请先切换到屏1再开启隐私屏' :
        (result === -2 ? '被控端不支持或未允许隐私屏' : '隐私屏切换失败'));
    }
  }

  readToolbarOrder(optionKey: string, defaults: string[]): string[] {
    const saved: string = this.peerPreferences?.get(optionKey, optionKey) ?? RustDeskNapi.getOption(optionKey);
    if (saved.length === 0) return defaults.slice();
    const parts: string[] = saved.split(',').filter((item: string) => defaults.indexOf(item) >= 0);
    for (const item of defaults) {
      if (parts.indexOf(item) < 0) parts.push(item);
    }
    return parts.length === defaults.length ? parts : defaults.slice();
  }

  saveToolbarOrder(kind: string): void {
    const order: string[] = kind === 'keyboardMore' ? this.keyboardMoreOrder :
      (kind === 'keyboard' ? this.keyboardToolbarOrder : this.controlToolbarOrder);
    const option: string = kind === 'keyboardMore' ? 'remote-keyboard-more-order' :
      (kind === 'keyboard' ? 'remote-keyboard-toolbar-order' : 'remote-control-toolbar-order');
    this.peerPreferences?.set(option, order.join(','));
  }

  setEdgeAutoPanEnabled(enabled: boolean): void {
    this.edgeAutoPanEnabled = enabled;
    this.peerPreferences?.set('edge-auto-pan-enabled', enabled ? '1' : '0');
    if (!enabled) {
      this.stopEdgeAutoPan();
      this.clampViewportOffset();
    }
    RustDeskNapi.appendDiagnosticLog('input', `edge_auto_pan enabled=${enabled}`);
  }

  setLocalCursorPreference(show: boolean): void {
    this.showLocalCursor = show;
    this.peerPreferences?.set('show-local-cursor', show ? '1' : '0');
    RustDeskNapi.appendDiagnosticLog('input', `show_local_cursor enabled=${show}`);
    if (this.inputMode === INPUT_MODE_MOUSE) {
      this.ensurePointerInitialized();
    }
    this.updateSystemPointerVisibility();
  }

  updateSystemPointerVisibility(): void {
    if (this.desktopWindowActive === false) { this.setSystemPointerHidden(false); return; }
    const shouldHide: boolean = !this.pipSurfaceOwned && this.connectionStatus === ConnectionStatus.CONNECTED &&
      this.inputMode === INPUT_MODE_MOUSE && (!this.showLocalCursor || this.relativeMouseEnabled || this.suppressCompatibilityCursor()) && this.pointerOverRemoteViewport;
    this.setSystemPointerHidden(shouldHide);
  }

  setSystemPointerHidden(hidden: boolean): void {
    if (this.systemPointerHidden === hidden) {
      return;
    }
    try {
      pointer.setPointerVisibleSync(!hidden);
      this.systemPointerHidden = hidden;
      let actualVisible: boolean = pointer.isPointerVisibleSync();
      RustDeskNapi.appendDiagnosticLog('input',
        `system_pointer requested_hidden=${hidden} actual_visible=${actualVisible}`);
    } catch (error) {
      const message: string = (error as BusinessError).message ?? '';
      hilog.warn(LOG_DOMAIN, 'StarRustDesk', `Set pointer visibility failed: ${message}`);
    }
  }

  handleRemoteHover(isHovering: boolean): void {
    if (this.showGamepadMappingDialog) return;
    if (this.showKeyboardMappingDialog || this.showKeyboardCalibration || this.showKeyboardSettings || this.showMouseSettings || this.showOrientationDialog) return;
    if (this.desktopWindowActive === false) return;
    if (!isHovering) this.relativePointerSampleValid = false;
    if (isHovering) {
      this.remoteToolbarHoverCursorSuppressed = false;
      this.cancelPointerHoverExit();
      this.pointerOverRemoteViewport = true;
      this.updateSystemPointerVisibility();
      if (this.desktopWindow) this.schedulePcToolbarAutoCollapse();
      return;
    }
    if (this.systemPointerHidden) {
      // On HarmonyOS PC, hiding the system pointer emits a synthetic hover
      // exit. Keep it hidden until the preference/mode/session changes.
      return;
    }
    // Hiding the HarmonyOS system cursor can itself emit a transient hover-exit
    // on PC. Confirm the exit after a short delay so that synthetic exit/enter
    // pairs do not immediately make the local cursor visible again.
    this.cancelPointerHoverExit();
    this.pointerHoverExitTimer = setTimeout(() => {
      this.pointerHoverExitTimer = -1;
      this.pointerOverRemoteViewport = false;
      this.stopEdgeAutoPan();
      this.releaseHeldMouseButtons('hover_exit');
      this.updateSystemPointerVisibility();
    }, 140);
  }

  handleNonRemoteHover(isHovering: boolean): void {
    if (isHovering) this.cancelPcToolbarAutoCollapse();
    if (isHovering) this.relativePointerSampleValid = false;
    if (!isHovering) {
      return;
    }
    this.cancelPointerHoverExit();
    this.pointerOverRemoteViewport = false;
    this.stopEdgeAutoPan();
    this.releaseHeldMouseButtons('non_remote_hover');
    this.updateSystemPointerVisibility();
  }

  handleRemoteToolbarHover(isHovering: boolean): void {
    this.handleNonRemoteHover(isHovering);
    let localPointerVisible: boolean = false;
    if (isHovering && !this.remoteExternalDisplay) {
      try {
        localPointerVisible = pointer.isPointerVisibleSync();
      } catch (_error) {
        // If the system cannot report the pointer, retain the remote cursor.
      }
    }
    // Only suppress the separately rendered cursor while an actual local
    // pointer is available. The projected display may have no system pointer.
    this.remoteToolbarHoverCursorSuppressed = isHovering && localPointerVisible;
  }

  cancelPointerHoverExit(): void {
    if (this.pointerHoverExitTimer !== -1) {
      clearTimeout(this.pointerHoverExitTimer);
      this.pointerHoverExitTimer = -1;
    }
  }

  toggleInputMode(): void {
    this.setInputMode(this.inputMode === INPUT_MODE_MOUSE ? INPUT_MODE_TOUCH : INPUT_MODE_MOUSE);
  }

  setInputMode(mode: string): void {
    if (mode !== INPUT_MODE_MOUSE && mode !== INPUT_MODE_TOUCH) {
      return;
    }
    this.cancelActiveTouchGesture();
    if (mode === INPUT_MODE_TOUCH && this.relativeMouseEnabled) this.setRelativeMouse(false);
    this.stopEdgeAutoPan();
    this.inputMode = mode;
    this.peerPreferences?.set('input-mode', mode);
    if (mode === INPUT_MODE_MOUSE) {
      this.ensurePointerInitialized();
    } else {
      this.showCursor = false;
    }
    this.updateSystemPointerVisibility();
  }

  dismissGestureHelp(): void {
    this.showGestureHelp = false;
    RustDeskNapi.setOption('mobile-gesture-help-shown', '1');
  }

  cancelActiveTouchGesture(): void {
    if (this.viewportPanActive || this.directTouchStart) this.touchSequenceDraining = true;
    this.directTapAnchor = undefined;
    this.directTouchStart = undefined;
    this.remoteWheel.reset();
    this.padContactDevice = undefined;
    this.padContactPair = undefined;
    this.touchpadFinalMovePending = false;
    this.discardViewportPanFrame();
    this.relativePointerSampleValid = false;
    this.stopEdgeAutoPan();
    this.edgePanTouchActive = false;
    this.clearLongPressTimer();
    this.clearTapTimer();
    this.releaseHeldMouseButtons('gesture_cancelled');
    this.multiTouchActive = false;
    this.multiTouchGesture = 0;
    this.multiTouchStartedAt = 0;
    this.multiTouchMoved = false;
    this.threeFingerGestureActive = false;
    this.displaySwipe.reset();
    this.isPinching = false;
    this.pinchStartDistance = 0;
    this.touchMoved = false;
    this.touchTapSlopExceeded = false;
    this.longPressTriggered = false;
    this.touchpadDragCandidate = false;
    this.ignoreTouchUntilNextDown = false;
    this.viewportPanActive = false;
    this.viewportPanTap = undefined;
    this.viewportPanLastX = 0;
    this.viewportPanLastY = 0;
    this.endLocalPointerGesture();
  }

  handleRemoteTouch(event: TouchEvent): void {
    if (this.showGamepadMappingDialog) return;
    if (this.displaySwitchActive) return;
    if (this.showKeyboardMappingDialog || this.showKeyboardCalibration || this.showKeyboardSettings || this.showMouseSettings || this.showOrientationDialog) return;
    if (this.desktopWindowActive === false) return;
    if (this.controlMenu) return;
    if (this.pipSurfaceOwned) return;
    const pointerCompatibilityEvent: boolean = event.source === SourceType.Mouse ||
      event.sourceTool === SourceTool.MOUSE || event.sourceTool === SourceTool.TOUCHPAD;
    if (pointerCompatibilityEvent) {
      this.directTapAnchor = undefined;
      // Pointer compatibility may label the two actual contacts as a mouse.
      // A touchscreen finger/pen event and a single mouse pointer stay on their original paths.
      const device = event.deviceId ?? -1;
      const continuing = this.padContactDevice !== undefined &&
        (this.padContactDevice === device || this.padContactDevice < 0 || device < 0);
      const pad = event.sourceTool === SourceTool.TOUCHPAD;
      const compatible = event.sourceTool === SourceTool.MOUSE ||
        (event.source === SourceType.Mouse && event.sourceTool === SourceTool.Unknown);
      if ((pad && (event.touches.length >= 2 || continuing)) ||
        (compatible && (event.touches.length === 2 || continuing))) {
        if (event.type !== TouchType.Down || event.touches.length >= 2) {
          this.handlePadContacts(event);
          return;
        }
        this.padContactDevice = undefined;
        this.padContactPair = undefined;
      }
      this.handlePointerCompatibilityTouch(event);
      return;
    }
    // Mouse-to-touch compatibility events are not finger gestures. Counting
    // them here would suppress the physical onClick fallback for 320ms.
    this.lastTouchEventAt = Date.now();

    if (event.type === TouchType.Down) {
      this.remoteToolbarHoverCursorSuppressed = false;
      this.projectedPhysicalPointer = false;
    }
    if (event.type === TouchType.Move) this.pointerTouchMoves++;

    // An Up may still contain the released finger. Never start another gesture
    // from the remaining fingers of a completed scroll/pinch/three-finger swipe.
    if (event.type === TouchType.Cancel) {
      RustDeskNapi.appendDiagnosticLog('gesture', 'cancel suppress_click=true');
      this.cancelActiveTouchGesture();
      this.touchSequenceDraining = true;
      return;
    }
    if (event.type === TouchType.Down && event.touches.length === 1) {
      this.touchSequenceDraining = false;
      this.touchSequenceMaxFingers = 0;
    }
    if (this.touchSequenceDraining) {
      const remaining: number = event.type === TouchType.Up ? event.touches.filter((point: TouchObject) =>
        !event.changedTouches.some((changed: TouchObject) => changed.id === point.id)).length : event.touches.length;
      if (remaining === 0) {
        this.touchSequenceDraining = false;
        this.touchSequenceMaxFingers = 0;
      }
      return;
    }
    this.touchSequenceMaxFingers = Math.max(this.touchSequenceMaxFingers, event.touches.length);

    if (this.threeFingerGestureActive) {
      this.stopEdgeAutoPan();
      this.handleThreeFingerGesture(event);
      return;
    }

    if (event.touches.length >= 3 && (this.isFullScreen || this.canSwipeRemoteDisplays())) {
      this.stopEdgeAutoPan();
      // Never turn a scroll/pinch already in progress into a display switch.
      if (event.type !== TouchType.Down || event.touches.length !== 3 ||
        this.touchSequenceMaxFingers !== 3 || this.multiTouchMoved || this.isPinching) {
        RustDeskNapi.appendDiagnosticLog('display-swipe', 'ignored reason=existing_gesture_or_fingers');
        this.cancelActiveTouchGesture();
        this.touchSequenceDraining = true;
        return;
      }
      this.handleThreeFingerGesture(event);
      return;
    }

    if (this.multiTouchActive && event.touches.length < 2) {
      this.finishMultiTouchGesture();
      return;
    }

    if (event.touches.length <= 0) {
      if (this.isPanMode || (this.showVirtualMouse && this.isHandheldDevice())) {
        this.handleViewportPan(event);
      } else if (this.inputMode === INPUT_MODE_TOUCH && event.type === TouchType.Up && event.changedTouches.length > 0) {
        this.handleDirectTouch(event);
      } else {
        this.finishSingleTouch(event.type === TouchType.Cancel ||
          (this.inputMode === INPUT_MODE_TOUCH && event.type !== TouchType.Up));
      }
      this.ignoreTouchUntilNextDown = false;
      return;
    }

    if (event.touches.length >= 2) {
      this.directTapAnchor = undefined;
      this.directTouchStart = undefined;
      if (this.viewportPanActive) this.finishViewportPan();
      this.stopEdgeAutoPan();
      this.handleMultiTouch(event);
      return;
    }

    if (this.ignoreTouchUntilNextDown) {
      if (event.type === TouchType.Down) {
        this.ignoreTouchUntilNextDown = false;
      } else {
        return;
      }
    }

    // touchSequenceDraining/ignoreTouchUntilNextDown already reject leftover
    // pinch fingers. A genuinely new Down must initialize even immediately
    // after a pinch; swallowing it leaves pan inactive for the entire stroke.

    // RustDesk-style virtual mouse owns pointer movement. Once the canvas is
    // enlarged, a one-finger drag anywhere outside the mouse pans the canvas.
    if ((this.showVirtualMouse && this.isHandheldDevice()) || this.isPanMode) {
      this.handleViewportPan(event);
      return;
    }

    if (this.inputMode === INPUT_MODE_MOUSE) {
      this.handleTouchpadTouch(event);
    } else {
      this.handleDirectTouch(event);
    }
  }

  // A physical pad can expose contacts instead of a scroll axis. Never
  // interpret the remaining finger as a click, drag or screen pinch.
  handlePadContacts(event: TouchEvent): void {
    event.stopPropagation();
    if (this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    const device: number = event.deviceId ?? -1;
    if (this.padContactDevice === undefined ||
      (device >= 0 && this.padContactDevice >= 0 && this.padContactDevice !== device)) {
      this.padContactDevice = device;
      this.padContactPair = undefined;
      if (this.compatibilityLeftSequence) {
        this.compatibilityLeftSequence = false;
        if (this.leftButtonHeld) this.sendLeftUp(this.lastAbsX, this.lastAbsY, true);
      }
    } else if (device >= 0) {
      this.padContactDevice = device;
    }
    if (event.type === TouchType.Cancel || event.type === TouchType.Up || event.touches.length !== 2) {
      this.padContactPair = undefined;
      if (event.type === TouchType.Cancel) {
        this.remoteWheel.reset();
        this.padContactDevice = undefined;
      } else if (event.type === TouchType.Up) {
        this.lastMappedPhysicalLeftUpAt = Date.now();
        this.lastMappedPhysicalLeftUpTimestamp = event.timestamp ?? 0;
        if (event.touches.every((t: TouchObject) => event.changedTouches.some((c: TouchObject) => t.id === c.id))) {
          this.padContactDevice = undefined;
        }
      }
      return;
    }
    // Some keyboards update one contact per frame. Compare both fingers
    // against the last complete pair, not the span of two adjacent frames.
    const i = event.touches[0].id < event.touches[1].id ? 0 : 1;
    const first = event.touches[i];
    const second = event.touches[1 - i];
    const now = Date.now();
    const pair: PadContactPair = { firstId: first.id, secondId: second.id,
      first: this.touchGesturePoint(first), second: this.touchGesturePoint(second), time: now };
    const previous = this.padContactPair;
    if (!previous || event.type !== TouchType.Move || previous.firstId !== first.id ||
      previous.secondId !== second.id || now < previous.time || now - previous.time > 250) {
      this.padContactPair = pair;
      return;
    }
    const ax = previous.first.x - pair.first.x;
    const ay = previous.first.y - pair.first.y;
    const bx = previous.second.x - pair.second.x;
    const by = previous.second.y - pair.second.y;
    if ((ax === 0 && ay === 0) || (bx === 0 && by === 0)) return;
    this.padContactPair = pair;
    const dx = (ax + bx) / 2;
    const dy = (ay + by) / 2;
    // Reject pinches, rotation and one moving finger with a jittering anchor.
    if (Math.hypot(ax - bx, ay - by) > Math.hypot(dx, dy)) return;
    this.dispatchPhysicalWheel(event, 'touchpad-contact', dx, dy);
  }

  handlePointerCompatibilityTouch(event: TouchEvent): void {
    if (event.type === TouchType.Move) this.pointerTouchMoves++;
    this.pointerLastSource = event.source;
    this.pointerLastTool = event.sourceTool;
    this.pointerTargetDisplayId = event.targetDisplayId ?? -1;
    if (event.type === TouchType.Down || event.type === TouchType.Up || event.type === TouchType.Cancel) {
      RustDeskNapi.appendDiagnosticLog('input',
        `pointer_touch type=${event.type} source=${event.source} tool=${event.sourceTool}`);
    }
    if (this.connectionStatus !== ConnectionStatus.CONNECTED ||
      this.remoteWidth <= 0 || this.remoteHeight <= 0) {
      return;
    }
    let touchCount: number = event.touches.length;
    let changedCount: number = event.changedTouches.length;
    if (event.type === TouchType.Down && (touchCount > 0 || changedCount > 0)) {
      this.compatibilityLeftSequence = true;
    }
    const completedSequence: boolean = this.compatibilityLeftSequence && event.type === TouchType.Up;
    if (event.type === TouchType.Up || event.type === TouchType.Cancel) this.compatibilityLeftSequence = false;
    // Blur/hover cleanup may release early, but a matching Down still happened.
    // Its following onClick must not manufacture a second click.
    if (completedSequence) {
      this.lastMappedPhysicalLeftUpAt = Date.now();
      this.lastMappedPhysicalLeftUpTimestamp = event.timestamp ?? 0;
    }
    if (touchCount <= 0 && changedCount <= 0) {
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        if (event.type === TouchType.Up && this.physicalMouseDeduplicator.consumePointerDuplicate(
          2, 0, 0, Date.now(), 8, false, event.timestamp)) {
          this.pointerDuplicateEvents++;
          RustDeskNapi.appendDiagnosticLog('input', 'physical_mouse_duplicate action=2 origin=compatibility_empty');
          event.stopPropagation();
          return;
        }
        const hadLeftDown: boolean = this.leftButtonHeld;
        this.sendLeftUp(this.lastAbsX, this.lastAbsY, true);
        if (hadLeftDown && event.type === TouchType.Up) this.lastMappedPhysicalLeftUpAt = Date.now();
      }
      return;
    }
    let x: number = touchCount > 0 ? event.touches[0].x : event.changedTouches[0].x;
    let y: number = touchCount > 0 ? event.touches[0].y : event.changedTouches[0].y;
    // This is the same capture component as onMouse: in mouse mode it covers
    // the viewport; in direct-touch mode its origin is already the picture.
    let localX: number = this.inputMode === INPUT_MODE_MOUSE ? x - this.getDisplayLeft() : x;
    let localY: number = this.inputMode === INPUT_MODE_MOUSE ? y - this.getDisplayTop() : y;
    const pairedAction: number = event.type === TouchType.Down ? 1 :
      event.type === TouchType.Up ? 2 : event.type === TouchType.Move ? 0 : -1;
    if ((this.remoteExternalDisplay || pairedAction > 0) && this.physicalMouseDeduplicator.consumePointerDuplicate(
      pairedAction, localX, localY, Date.now(), 8, true, event.timestamp)) {
      this.pointerDuplicateEvents++;
      if (pairedAction > 0) RustDeskNapi.appendDiagnosticLog('input',
        `physical_mouse_duplicate action=${pairedAction} origin=compatibility`);
      event.stopPropagation();
      return;
    }
    this.noteProjectedPhysicalPointer();
    let remotePoint: RemotePoint = this.updatePointerFromLocal(localX, localY);
    this.lastMouseEventAt = Date.now();
    this.handleRemoteHover(true);
    this.requestRemoteInputFocus();
    if (event.type === TouchType.Down) {
      this.lastMappedPhysicalLeftDownTimestamp = event.timestamp ?? 0;
      this.sendLeftDown(remotePoint.x, remotePoint.y, false);
      RustDeskNapi.appendDiagnosticLog('input', 'pointer_touch_forwarded action=1');
    } else if (event.type === TouchType.Move) {
      if (this.lastMouseEventAt - this.lastMoveSentAt > 8) {
        this.lastMoveSentAt = this.lastMouseEventAt;
        const result: number | undefined = ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, 0);
        if (!this.showVirtualMouse && !this.relativeMouseEnabled) {
          this.pointerDelivery?.noteMove(remotePoint.x, remotePoint.y, result);
        }
        this.pointerForwardedMoves++;
      }
    } else if (event.type === TouchType.Up) {
      const hadLeftDown: boolean = this.leftButtonHeld;
      this.sendLeftUp(remotePoint.x, remotePoint.y, true);
      if (hadLeftDown) this.lastMappedPhysicalLeftUpAt = this.lastMouseEventAt;
      RustDeskNapi.appendDiagnosticLog('input', 'pointer_touch_forwarded action=2');
    } else if (event.type === TouchType.Cancel) {
      this.releaseHeldMouseButtons('pointer_touch_cancel');
    }
    event.stopPropagation();
  }

  touchGesturePoint(touch: TouchObject): RemotePoint {
    // Gesture distances/thresholds belong to the fixed window, not the
    // transformed input component. Absolute remote hit testing still uses x/y.
    if (Number.isFinite(touch.windowX) && Number.isFinite(touch.windowY)) {
      return { x: touch.windowX, y: touch.windowY };
    }
    const centerX: number = this.componentWidth / 2;
    const centerY: number = this.componentHeight / 2;
    const baseX: number = touch.x + (this.inputMode === INPUT_MODE_MOUSE ? 0 : this.getDisplayLeft());
    const baseY: number = touch.y + (this.inputMode === INPUT_MODE_MOUSE ? 0 : this.getDisplayTop());
    return {
      x: centerX + (baseX - centerX) * this.zoomScale + this.offsetX,
      y: centerY + (baseY - centerY) * this.zoomScale + this.offsetY +
        (this.showKeyboardPanel ? this.getKeyboardCanvasShiftY() : 0)
    };
  }

  handleTouchpadTouch(event: TouchEvent): void {
    const touch = this.touchGesturePoint(event.touches[0]);

    if (event.type === TouchType.Down) {
      this.touchpadFinalMovePending = false;
      this.touchpadPointerGesture = this.pointerDelivery?.nextGesture() ?? 0;
      this.edgePanTouchActive = true;
      this.beginLocalPointerGesture();
      this.requestRemoteInputFocus();
      this.ensurePointerInitialized();
      this.touchStartX = touch.x;
      this.touchStartY = touch.y;
      this.lastTouchX = touch.x;
      this.lastTouchY = touch.y;
      this.touchMoved = false;
      this.touchTapSlopExceeded = false;
      this.longPressTriggered = false;
      const pending: boolean = this.tapTimer !== -1;
      const age: number = this.touchpadLastTapAt > 0 ? Math.max(0, Date.now() - this.touchpadLastTapAt) : -1;
      const distance: number = pending ? Math.hypot(touch.x - this.pendingTapLocalX, touch.y - this.pendingTapLocalY) : -1;
      const secondTap: boolean = this.isSecondTapNear(touch.x, touch.y);
      this.touchpadDragCandidate = secondTap;
      this.touchpadDragOriginX = this.lastAbsX;
      this.touchpadDragOriginY = this.lastAbsY;
      this.touchpadDragStartedAt = Date.now();
      RustDeskNapi.appendDiagnosticLog('input',
        `touchpad_down second_tap=${secondTap ? 1 : 0} pending=${this.tapTimer !== -1 ? 1 : 0} ` +
        `reason=${secondTap ? 'matched' : pending ? 'too_far' : age >= TOUCHPAD_DOUBLE_TAP_TIMEOUT_MS ? 'window_expired' : 'no_pending'} ` +
        `age_ms=${age} distance_vp=${distance >= 0 ? distance.toFixed(1) : '-1'} ` +
        `zoom=${this.zoomScale.toFixed(2)} distance_space=window_vp ` +
        `follow_reason=${this.touchMouseFollowBlockReason()} keyboard_capture=${this.showKeyboardPanel} ` +
        `keyboard_visible=${this.remoteKeyboardVisible}`);
      if (secondTap) {
        this.clearTapTimer();
      } else {
        this.flushPendingTap();
        this.startRightClickTimer(this.lastAbsX, this.lastAbsY, 'touchpad');
      }
      this.showToolbar = true;
      this.resetToolbarTimer();
    } else if (event.type === TouchType.Move) {
      let movedX: number = touch.x - this.touchStartX;
      let movedY: number = touch.y - this.touchStartY;
      const distance: number = Math.hypot(movedX, movedY);
      if (distance >= TOUCH_TAP_SLOP && !this.touchTapSlopExceeded) {
        this.touchTapSlopExceeded = true;
        this.clearLongPressTimer();
      }
      let dragStarted: boolean = false;
      if (distance >= TOUCHPAD_DRAG_START_THRESHOLD) {
        this.touchMoved = true;
        if (this.touchpadDragCandidate && !this.leftButtonHeld) {
          this.sendLeftDown(this.touchpadDragOriginX, this.touchpadDragOriginY, true, this.touchpadPointerGesture);
          dragStarted = true;
          RustDeskNapi.appendDiagnosticLog('input', `touchpad_drag confirmed left_down ` +
            `elapsed_ms=${Math.max(0, Date.now() - this.touchpadDragStartedAt)} distance_vp=${distance.toFixed(1)}`);
        }
      }
      // Until the candidate is confirmed, keep both the local and remote
      // pointer at the original position. The threshold-crossing sample then
      // applies the complete delta after left-down, so no displacement is lost.
      if (this.touchpadDragCandidate && !this.leftButtonHeld) return;
      let deltaX: number = touch.x - this.lastTouchX;
      let deltaY: number = touch.y - this.lastTouchY;
      this.lastTouchX = touch.x;
      this.lastTouchY = touch.y;
      const follow: boolean = this.shouldFollowTouchMouse();
      let remotePoint: RemotePoint = follow ?
        this.updateCenterFollowPointer(deltaX, deltaY, TOUCHPAD_POINTER_SPEED) :
        this.updatePointerFromDelta(deltaX / Math.max(0.01, this.zoomScale),
          deltaY / Math.max(0.01, this.zoomScale));
      if (!follow) this.updateEdgeAutoPan(remotePoint.x, remotePoint.y, true);
      let now: number = Date.now();
      if (dragStarted || now - this.lastMoveSentAt > 16) {
        this.lastMoveSentAt = now;
        const result: number | undefined = ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, 0);
        if (!this.showVirtualMouse && !this.relativeMouseEnabled) {
          this.pointerDelivery?.noteMove(remotePoint.x, remotePoint.y, result);
        }
        this.touchpadFinalMovePending = false;
      } else if (!this.relativeMouseEnabled) {
        this.touchpadFinalMovePending = true;
        this.pointerTouchThrottledMoves++;
      }
    } else if (event.type === TouchType.Up) {
      this.finishTouchpadTouch(touch.x, touch.y, false);
    } else if (event.type === TouchType.Cancel) {
      this.finishTouchpadTouch(touch.x, touch.y, true);
    }
  }

  handleDirectTouch(event: TouchEvent): void {
    // ArkUI may remove the lifted finger from touches before delivering Up.
    const localTouch = event.touches[0] ?? event.changedTouches[0];
    const start = this.directTouchStart;
    if (event.type !== TouchType.Down) {
      if (!start) return; // Duplicate release, or a contact already cancelled.
      if (localTouch.id !== start.id || event.type === TouchType.Cancel) {
        this.finishDirectTouch(this.lastAbsX, this.lastAbsY, true);
        return;
      }
    }
    const touch = this.touchGesturePoint(localTouch);
    this.lastTouchX = touch.x;
    this.lastTouchY = touch.y;
    const remotePoint: RemotePoint = this.updatePointerFromLocal(localTouch.x, localTouch.y);

    if (event.type === TouchType.Down) {
      if (start) this.directTapAnchor = undefined;
      this.directTouchStart = { id: localTouch.id, x: touch.x, y: touch.y, time: Date.now() };
      this.beginLocalPointerGesture();
      this.requestRemoteInputFocus();
      this.pendingTapRemoteX = remotePoint.x;
      this.pendingTapRemoteY = remotePoint.y;
      this.touchMoved = false;
      this.touchTapSlopExceeded = false;
      this.longPressTriggered = false;
      this.startRightClickTimer(remotePoint.x, remotePoint.y, 'direct_touch');
      this.showToolbar = true;
      this.resetToolbarTimer();
    } else if (event.type === TouchType.Move && start) {
      const distance: number = Math.hypot(touch.x - start.x, touch.y - start.y);
      if (distance >= TOUCH_TAP_SLOP && !this.touchTapSlopExceeded) {
        this.directTapAnchor = undefined;
        this.touchTapSlopExceeded = true;
        this.clearLongPressTimer();
      }
      if (distance >= TOUCH_MOVE_THRESHOLD) {
        this.touchMoved = true;
        if (!this.leftButtonHeld && !this.longPressTriggered) {
          this.sendLeftDown(this.pendingTapRemoteX, this.pendingTapRemoteY);
        }
      }
      // A finger can wobble outside the pair radius before settling back.
      // Wait for Up to decide where to click; a stroke already cleared the anchor above.
      const now: number = Date.now();
      const anchor = this.directTapAnchor;
      if (anchor && !this.leftButtonHeld && start.time >= anchor.time && now >= start.time &&
        now - anchor.time <= DIRECT_DOUBLE_TAP_MS &&
        Math.hypot(start.x - anchor.windowX, start.y - anchor.windowY) <= DIRECT_DOUBLE_TAP_DISTANCE) return;
      if (now - this.lastMoveSentAt > 16) {
        this.lastMoveSentAt = now;
        const result: number | undefined = ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, 0);
        if (!this.showVirtualMouse && !this.relativeMouseEnabled) {
          this.pointerDelivery?.noteMove(remotePoint.x, remotePoint.y, result);
        }
      }
    } else if (event.type === TouchType.Up) {
      const outside: boolean = !Number.isFinite(localTouch.x) || !Number.isFinite(localTouch.y) ||
        localTouch.x < 0 || localTouch.y < 0 ||
        localTouch.x >= this.getDisplayWidth() || localTouch.y >= this.getDisplayHeight();
      this.finishDirectTouch(remotePoint.x, remotePoint.y, outside);
    }
  }

  finishSingleTouch(cancelled: boolean): void {
    if (this.inputMode === INPUT_MODE_MOUSE) {
      this.finishTouchpadTouch(this.lastTouchX, this.lastTouchY, cancelled);
    } else {
      this.finishDirectTouch(this.lastAbsX, this.lastAbsY, cancelled);
    }
  }

  finishTouchpadTouch(localX: number, localY: number, cancelled: boolean): void {
    const wasDragCandidate: boolean = this.touchpadDragCandidate;
    this.edgePanTouchActive = false;
    this.stopEdgeAutoPan();
    this.clearLongPressTimer();
    if (!cancelled && this.touchpadFinalMovePending && !this.relativeMouseEnabled) {
      // Pending delivery is independent of tap classification. A subthreshold
      // movement needs the same final flush as a longer stroke or drag.
      const result: number | undefined = ConnectionService.sendMouseEvent(this.lastAbsX, this.lastAbsY, 0);
      if (!this.showVirtualMouse) {
        this.pointerDelivery?.noteMove(this.lastAbsX, this.lastAbsY, result, 'final', this.touchpadPointerGesture);
      }
      this.lastMoveSentAt = Date.now();
      this.pointerTouchFinalMoveRequests++;
      const distance: number = Math.hypot(this.lastTouchX - this.touchStartX, this.lastTouchY - this.touchStartY);
      if (distance < TOUCHPAD_DRAG_START_THRESHOLD) this.pointerTouchShortFinalMoveRequests++;
    } else if (this.touchpadFinalMovePending && !this.showVirtualMouse) {
      this.pointerDelivery?.noteResult('final', this.touchpadPointerGesture, undefined,
        cancelled ? 'cancelled' : 'relative');
    }
    this.touchpadFinalMovePending = false;
    if (this.leftButtonHeld) {
      this.sendLeftUp(this.lastAbsX, this.lastAbsY);
    } else if (wasDragCandidate && !cancelled && !this.longPressTriggered && !this.touchMoved &&
      !this.touchTapSlopExceeded) {
      // The first tap is held back while waiting for a possible drag. A second
      // tap released without enough movement is a normal double-click; only a
      // confirmed move sends a left-down packet.
      this.sendLeftClick(this.lastAbsX, this.lastAbsY, this.touchpadPointerGesture);
      this.sendLeftClick(this.lastAbsX, this.lastAbsY, this.touchpadPointerGesture);
    } else if (!cancelled && !this.longPressTriggered && !this.touchMoved && !this.touchTapSlopExceeded) {
      this.queueTouchpadTap(this.lastAbsX, this.lastAbsY, localX, localY);
    }
    if (wasDragCandidate) {
      RustDeskNapi.appendDiagnosticLog('input',
        `touchpad_drag finished cancelled=${cancelled ? 1 : 0} moved=${this.touchMoved ? 1 : 0}`);
    }
    this.touchpadDragCandidate = false;
    this.longPressTriggered = false;
    this.touchMoved = false;
    this.touchTapSlopExceeded = false;
    this.endLocalPointerGesture();
  }

  finishDirectTouch(remoteX: number, remoteY: number, cancelled: boolean): void {
    const start = this.directTouchStart;
    if (!start) return;
    this.directTouchStart = undefined;
    this.clearLongPressTimer();
    const moved = this.touchMoved || this.touchTapSlopExceeded ||
      Math.hypot(this.lastTouchX - start.x, this.lastTouchY - start.y) >= TOUCH_TAP_SLOP;
    if (this.leftButtonHeld) {
      this.directTapAnchor = undefined;
      const result: number | undefined = ConnectionService.sendMouseEvent(remoteX, remoteY, 0);
      if (!this.showVirtualMouse && !this.relativeMouseEnabled) {
        this.pointerDelivery?.noteMove(remoteX, remoteY, result);
      }
      this.sendLeftUp(remoteX, remoteY);
    } else if (!cancelled && !this.longPressTriggered && !moved) {
      this.dispatchDirectTap(start, this.lastTouchX, this.lastTouchY, remoteX, remoteY);
    } else {
      this.directTapAnchor = undefined;
      if (moved && !cancelled) this.pointerDelivery?.noteDirectTap('swipe');
    }
    this.longPressTriggered = false;
    this.touchMoved = false;
    this.touchTapSlopExceeded = false;
    this.endLocalPointerGesture();
  }

  dispatchDirectTap(start: TouchTapStart, windowX: number, windowY: number, x: number, y: number): void {
    // The first click has already been dispatched. Snap only the second click;
    // never delay a single tap, replay the first click or chain a third tap.
    const previous = this.directTapAnchor;
    this.directTapAnchor = undefined;
    if (this.inputMode !== INPUT_MODE_TOUCH || this.relativeMouseEnabled || this.showVirtualMouse ||
      !this.remotePageVisible || this.desktopWindowActive === false || this.displaySwitchActive ||
      this.connectionStatus !== ConnectionStatus.CONNECTED || this.pipSurfaceOwned ||
      !Number.isFinite(x) || !Number.isFinite(y) || x < 0 || y < 0 || x >= this.remoteWidth || y >= this.remoteHeight) return;
    const offsetY = this.offsetY + (this.showKeyboardPanel ? this.getKeyboardCanvasShiftY() : 0);
    const sameTarget = previous && previous.generation === this.videoSessionGeneration &&
      previous.display === this.currentDisplay && previous.width === this.remoteWidth && previous.height === this.remoteHeight &&
      previous.viewportWidth === this.componentWidth && previous.viewportHeight === this.componentHeight &&
      previous.zoom === this.zoomScale && previous.offsetX === this.offsetX && previous.offsetY === offsetY &&
      previous.pan === this.isPanMode;
    const now = Date.now();
    const gapMs = previous && now >= previous.time ? now - previous.time : -1;
    const withinTime = previous && start.time >= previous.time && now >= start.time &&
      gapMs >= 0 && gapMs <= DIRECT_DOUBLE_TAP_MS;
    if (previous && sameTarget && withinTime &&
      Math.hypot(start.x - previous.windowX, start.y - previous.windowY) <= DIRECT_DOUBLE_TAP_DISTANCE &&
      Math.hypot(windowX - previous.windowX, windowY - previous.windowY) <= DIRECT_DOUBLE_TAP_DISTANCE) {
      this.lastAbsX = previous.x;
      this.lastAbsY = previous.y;
      this.remoteCursorAbsX = previous.x;
      this.remoteCursorAbsY = previous.y;
      // Queue the second click before refreshing the local overlay, without replaying the first.
      const queued = this.sendLeftClick(previous.x, previous.y, 0, true);
      this.pointerDelivery?.noteDirectTap(queued ? 'paired' : 'failed', gapMs);
      this.updateCursorOverlayFromPosition(previous.x, previous.y);
      return;
    }
    if (!this.sendLeftClick(x, y, 0, true)) {
      this.pointerDelivery?.noteDirectTap('failed');
      return;
    }
    this.pointerDelivery?.noteDirectTap(!previous ? 'first' : !sameTarget ? 'changed' : !withinTime ? 'expired' : 'far',
      sameTarget ? gapMs : -1);
    this.directTapAnchor = { x, y, windowX, windowY, time: now, generation: this.videoSessionGeneration,
      display: this.currentDisplay, width: this.remoteWidth, height: this.remoteHeight, viewportWidth: this.componentWidth,
      viewportHeight: this.componentHeight, zoom: this.zoomScale, offsetX: this.offsetX, offsetY, pan: this.isPanMode };
  }

  isSecondTapNear(localX: number, localY: number): boolean {
    if (this.tapTimer === -1) {
      return false;
    }
    let dx: number = localX - this.pendingTapLocalX;
    let dy: number = localY - this.pendingTapLocalY;
    return Math.sqrt(dx * dx + dy * dy) <= TOUCHPAD_DOUBLE_TAP_DISTANCE;
  }

  startRightClickTimer(remoteX: number, remoteY: number, source: string = 'unknown'): void {
    this.clearLongPressTimer();
    const contact = this.directTouchStart;
    const pointerGesture: number = source === 'touchpad' ? this.touchpadPointerGesture : 0;
    const timer: number = setTimeout(() => {
      if (this.longPressTimer !== timer) return;
      if (source === 'direct_touch' && (!contact || contact !== this.directTouchStart ||
        !this.remotePageVisible || this.desktopWindowActive === false || this.connectionStatus !== ConnectionStatus.CONNECTED)) {
        this.longPressTimer = -1;
        return;
      }
      this.directTapAnchor = undefined;
      this.longPressTriggered = true;
      RustDeskNapi.appendDiagnosticLog('input', `right_click reason=long_press source=${source} delay_ms=600`);
      const useCurrentPointer: boolean = source === 'touchpad' && !this.relativeMouseEnabled;
      const x: number = useCurrentPointer ? this.lastAbsX : remoteX;
      const y: number = useCurrentPointer ? this.lastAbsY : remoteY;
      const gesture: number = this.syncOrdinaryMouseButtonPosition(x, y, pointerGesture);
      const press: number | undefined = ConnectionService.sendMouseEvent(x, y, 3);
      this.pointerDelivery?.noteResult('press', gesture, press);
      ConnectionService.sendMouseEvent(x, y, 4);
      this.longPressTimer = -1;
    }, 600);
    this.longPressTimer = timer;
  }

  clearLongPressTimer(): void {
    if (this.longPressTimer !== -1) {
      clearTimeout(this.longPressTimer);
      this.longPressTimer = -1;
    }
  }

  queueTouchpadTap(remoteX: number, remoteY: number, localX: number, localY: number): void {
    this.clearTapTimer();
    this.pendingTapRemoteX = remoteX;
    this.pendingTapRemoteY = remoteY;
    this.pendingTapLocalX = localX;
    this.pendingTapLocalY = localY;
    this.pendingTapPointerGesture = this.touchpadPointerGesture;
    this.touchpadLastTapAt = Date.now();
    this.tapTimer = setTimeout(() => {
      this.sendLeftClick(this.pendingTapRemoteX, this.pendingTapRemoteY, this.pendingTapPointerGesture);
      this.tapTimer = -1;
    }, TOUCHPAD_DOUBLE_TAP_TIMEOUT_MS);
  }

  flushPendingTap(): void {
    if (this.tapTimer !== -1) {
      this.clearTapTimer();
      this.sendLeftClick(this.pendingTapRemoteX, this.pendingTapRemoteY, this.pendingTapPointerGesture);
    }
  }

  clearTapTimer(): void {
    if (this.tapTimer !== -1) {
      clearTimeout(this.tapTimer);
      this.tapTimer = -1;
    }
  }

  syncOrdinaryMouseButtonPosition(remoteX: number, remoteY: number, pointerGesture: number = 0,
    requireMove: boolean = false): number {
    if (this.desktopPaste || this.multilinePasteActive) this.cancelClipboardShortcut();
    const gesture: number = pointerGesture > 0 ? pointerGesture : (this.pointerDelivery?.nextGesture() ?? 0);
    const validTarget: boolean = Number.isFinite(remoteX) && Number.isFinite(remoteY) && remoteX >= 0 &&
      remoteY >= 0 && remoteX < this.remoteWidth && remoteY < this.remoteHeight;
    if (this.showVirtualMouse || this.relativeMouseEnabled || this.connectionStatus !== ConnectionStatus.CONNECTED ||
      !validTarget) {
      this.pointerDelivery?.noteResult('before_press', gesture, undefined, this.showVirtualMouse ? 'virtual' :
        this.relativeMouseEnabled ? 'relative' :
        this.connectionStatus !== ConnectionStatus.CONNECTED ? 'disconnected' : 'invalid_target');
      return requireMove ? -1 : gesture;
    }
    // The host applies a button event at its current position. Carrying x/y
    // on that button event is not a substitute for the preceding move.
    const result: number | undefined = ConnectionService.sendMouseEvent(remoteX, remoteY, 0);
    this.pointerDelivery?.noteMove(remoteX, remoteY, result, 'before_press', gesture);
    this.pointerOrdinaryButtonMoveRequests++;
    return requireMove && result !== 0 ? -1 : gesture;
  }

  sendLeftClick(remoteX: number, remoteY: number, pointerGesture: number = 0, requireMove: boolean = false): boolean {
    if (this.leftButtonHeld) {
      ConnectionService.sendMouseEvent(remoteX, remoteY, 2);
      this.leftButtonHeld = false;
      this.leftButtonHeldAt = 0;
      this.showLeftButtonHoldIndicator = false;
    }
    const gesture: number = this.syncOrdinaryMouseButtonPosition(remoteX, remoteY, pointerGesture, requireMove);
    if (gesture < 0) return false;
    const press: number | undefined = ConnectionService.sendMouseEvent(remoteX, remoteY, 1);
    this.pointerDelivery?.noteResult('press', gesture, press);
    const release: number | undefined = ConnectionService.sendMouseEvent(remoteX, remoteY, 2);
    this.rememberKeyboardInputAnchor(remoteX, remoteY, true);
    return press === 0 && release === 0;
  }

  sendLeftDown(remoteX: number, remoteY: number, showHoldIndicator: boolean = true, pointerGesture: number = 0): void {
    if (this.leftButtonHeld) {
      return;
    }
    const gesture: number = this.syncOrdinaryMouseButtonPosition(remoteX, remoteY, pointerGesture);
    const press: number | undefined = ConnectionService.sendMouseEvent(remoteX, remoteY, 1);
    this.pointerDelivery?.noteResult('press', gesture, press);
    const now: number = Date.now();
    if (!showHoldIndicator) {
      RustDeskNapi.appendDiagnosticLog('input-click', `left_down interval_ms=${this.lastPhysicalLeftDownAt > 0 ? now - this.lastPhysicalLeftDownAt : -1}`);
      this.lastPhysicalLeftDownAt = now;
    }
    this.rememberKeyboardInputAnchor(remoteX, remoteY, false);
    this.leftButtonHeld = true;
    this.leftButtonHeldAt = Date.now();
    this.preferAuthoritativeCursor = false;
    // This hint describes a simulated held button (touch/virtual-mouse drag),
    // not every ordinary physical mouse press in a single or double click.
    this.showLeftButtonHoldIndicator = showHoldIndicator && this.inputMode === INPUT_MODE_MOUSE;
  }

  sendLeftUp(remoteX: number, remoteY: number, force: boolean = false): void {
    if (!this.leftButtonHeld && !force) {
      return;
    }
    const hadPress: boolean = this.leftButtonHeld;
    ConnectionService.sendMouseEvent(remoteX, remoteY, 2);
    this.leftButtonHeld = false;
    this.leftButtonHeldAt = 0;
    this.showLeftButtonHoldIndicator = false;
    if (hadPress) this.rememberKeyboardInputAnchor(remoteX, remoteY, true);
  }

  sendRightDown(remoteX: number, remoteY: number): void {
    if (this.rightButtonHeld) {
      return;
    }
    const gesture: number = this.syncOrdinaryMouseButtonPosition(remoteX, remoteY);
    const press: number | undefined = ConnectionService.sendMouseEvent(remoteX, remoteY, 3);
    this.pointerDelivery?.noteResult('press', gesture, press);
    this.rightButtonHeld = true;
  }

  sendRightUp(remoteX: number, remoteY: number, force: boolean = false): void {
    if (!this.rightButtonHeld && !force) {
      return;
    }
    ConnectionService.sendMouseEvent(remoteX, remoteY, 4);
    this.rightButtonHeld = false;
  }

  releaseHeldMouseButtons(reason: string): void {
    if (this.directTouchStart) {
      this.clearLongPressTimer();
      this.endLocalPointerGesture();
    }
    this.directTapAnchor = undefined;
    this.directTouchStart = undefined;
    this.viewportPanTap = undefined;
    if (this.foldPadButton > 0 || this.foldPadTouchId >= 0 || this.foldPadScroll || this.foldPadTapTimer >= 0) this.releaseFoldPadPointer();
    if (this.virtualMouseButtonTouchActive) this.releaseVirtualMouseButtons();
    let released: boolean = false;
    if (this.leftButtonHeld) {
      ConnectionService.sendMouseEvent(this.lastAbsX, this.lastAbsY, 2);
      this.leftButtonHeld = false;
      this.leftButtonHeldAt = 0;
      released = true;
    }
    this.showLeftButtonHoldIndicator = false;
    if (this.rightButtonHeld) {
      ConnectionService.sendMouseEvent(this.lastAbsX, this.lastAbsY, 4);
      this.rightButtonHeld = false;
      released = true;
    }
    if (released) {
      RustDeskNapi.appendDiagnosticLog('input', `mouse_buttons_released reason=${reason}`);
    }
  }

  reconcilePhysicalMouseButtons(event: MouseEvent, remoteX: number, remoteY: number): void {
    if (event.action !== MouseAction.Move || event.pressedButtons === undefined) {
      return;
    }
    let leftPressed: boolean = event.pressedButtons.indexOf(MouseButton.Left) >= 0;
    let rightPressed: boolean = event.pressedButtons.indexOf(MouseButton.Right) >= 0;
    if (!this.leftButtonHeld && leftPressed) {
      this.sendLeftDown(remoteX, remoteY, false);
      RustDeskNapi.appendDiagnosticLog('input', 'mouse_left_down recovered_from_move');
    } else if (this.leftButtonHeld && !leftPressed) {
      this.sendLeftUp(remoteX, remoteY, true);
      this.lastMappedPhysicalLeftUpAt = Date.now();
      RustDeskNapi.appendDiagnosticLog('input', 'mouse_left_up recovered_from_move');
    }
    if (!this.rightButtonHeld && rightPressed) {
      this.sendRightDown(remoteX, remoteY);
      RustDeskNapi.appendDiagnosticLog('input', 'mouse_right_down recovered_from_move');
    } else if (this.rightButtonHeld && !rightPressed) {
      this.sendRightUp(remoteX, remoteY, true);
      RustDeskNapi.appendDiagnosticLog('input', 'mouse_right_up recovered_from_move');
    }
  }

  handleRemoteClickFallback(event: ClickEvent, coordinatesFromSurface: boolean = false): void {
    if (this.showGamepadMappingDialog) return;
    if (this.displaySwitchActive) return;
    if (this.showKeyboardMappingDialog || this.showKeyboardCalibration || this.showKeyboardSettings || this.showMouseSettings || this.showOrientationDialog) return;
    if (this.desktopWindowActive === false) return;
    if (this.pipSurfaceOwned) return;
    let now: number = Date.now();
    const physicalPointer: boolean = event.sourceTool === SourceTool.MOUSE || event.sourceTool === SourceTool.TOUCHPAD ||
      (event.source === SourceType.Mouse && event.sourceTool !== SourceTool.Finger && event.sourceTool !== SourceTool.Pen);
    const timestamp: number = event.timestamp ?? 0;
    // Consume the onClick paired with one completed pointer sequence. A later
    // real click-only event must not be discarded by the old blanket 160ms guard.
    const paired: boolean = this.lastMappedPhysicalLeftUpAt > 0 &&
      (timestamp > 0 && this.lastMappedPhysicalLeftUpTimestamp > 0 ?
        timestamp <= this.lastMappedPhysicalLeftUpTimestamp && timestamp >=
          (this.lastMappedPhysicalLeftDownTimestamp > 0 ? this.lastMappedPhysicalLeftDownTimestamp : this.lastMappedPhysicalLeftUpTimestamp) :
        now - this.lastMappedPhysicalLeftUpAt < 40);
    if (paired || (timestamp > 0 && timestamp === this.lastFallbackClickTimestamp)) {
      this.lastFallbackClickTimestamp = timestamp;
      this.lastMappedPhysicalLeftUpAt = 0;
      this.lastMappedPhysicalLeftUpTimestamp = 0;
      RustDeskNapi.appendDiagnosticLog('input-click', `fallback_suppressed reason=${paired ? 'paired_release' : 'same_event'}`);
      return;
    }
    if (this.connectionStatus !== ConnectionStatus.CONNECTED || this.isPanMode ||
      (!physicalPointer && now - this.lastTouchEventAt < 320) ||
      this.remoteWidth <= 0 || this.remoteHeight <= 0) {
      return;
    }
    this.syncModifiersFromPointerEvent(event);
    let localX: number = this.inputMode === INPUT_MODE_MOUSE && !coordinatesFromSurface ?
      event.x - this.getDisplayLeft() : event.x;
    let localY: number = this.inputMode === INPUT_MODE_MOUSE && !coordinatesFromSurface ?
      event.y - this.getDisplayTop() : event.y;
    if (event.source === SourceType.Mouse || event.sourceTool === SourceTool.MOUSE ||
      event.sourceTool === SourceTool.TOUCHPAD) this.noteProjectedPhysicalPointer();
    let remotePoint: RemotePoint = this.updatePointerFromLocal(localX, localY);
    if (this.showVirtualMouse && !this.relativeMouseEnabled) {
      ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, 0);
      this.pointerVirtualButtonMoves++;
    }
    this.sendLeftClick(remotePoint.x, remotePoint.y);
    this.lastFallbackClickTimestamp = timestamp;
    this.pointerFallbackClicks++;
    RustDeskNapi.appendDiagnosticLog('input',
      `physical_mouse_click_fallback origin=${coordinatesFromSurface ? 'surface' : 'overlay'} ` +
      `source=${event.source} tool=${event.sourceTool}`);
  }

  handleInactiveDesktopHover(event: MouseEvent): void {
    if (this.desktopWindowActive || !this.desktopWindowVisible || !this.isPcDevice() ||
      !this.remotePageVisible || this.isLeavingAfterDisconnect || this.fileOnly ||
      this.connectionStatus !== ConnectionStatus.CONNECTED || !this.hasVideo || !this.showRemoteSurface ||
      this.remoteWidth <= 0 || this.remoteHeight <= 0 || this.isPanMode || this.relativeMouseEnabled ||
      this.showVirtualMouse || this.leftButtonHeld || this.rightButtonHeld || this.localPointerGestureActive ||
      this.showKeyboardPanel || this.showCommunicationPanel || this.showRemoteFileBrowser ||
      this.showGestureHelp || this.showToolbarOrderEditor || this.gameScreenEditing ||
      this.disconnectConfirmationVisible) return;
    if (event.source === SourceType.JOYSTICK || (event.action !== MouseAction.Move && event.action !== MouseAction.Hover) ||
      event.button !== MouseButton.None || event.pressedButtons?.length !== 0) return;
    const pointingDevice: boolean = event.source === SourceType.Mouse ||
      event.sourceTool === SourceTool.MOUSE || event.sourceTool === SourceTool.TOUCHPAD;
    if (!pointingDevice || isTouchOnlyMouseEvent(event.source === SourceType.TouchScreen,
      event.source === SourceType.Mouse, event.sourceTool === SourceTool.MOUSE ||
      event.sourceTool === SourceTool.TOUCHPAD, event.sourceTool === SourceTool.Finger ||
      event.sourceTool === SourceTool.Pen)) return;

    // The input capture covers the whole canvas in mouse mode. Do not turn
    // hovering over its letterbox into a clamped move at the remote edge.
    const x: number = this.inputMode === INPUT_MODE_MOUSE ? event.x - this.getDisplayLeft() : event.x;
    const y: number = this.inputMode === INPUT_MODE_MOUSE ? event.y - this.getDisplayTop() : event.y;
    if (!Number.isFinite(x) || !Number.isFinite(y) || x < 0 || y < 0 ||
      x >= this.getDisplayWidth() || y >= this.getDisplayHeight()) return;
    const now: number = Date.now();
    if (now - this.lastMoveSentAt <= 8) return;
    this.lastMoveSentAt = now;
    // Do not reuse the normal input route: it requests focus, syncs key
    // modifiers, reconciles mouse buttons and can schedule edge panning.
    const point: RemotePoint = this.updatePointerFromLocal(x, y);
    const result: number | undefined = ConnectionService.sendPassiveMouseMove(point.x, point.y);
    if (result === 0) this.pointerPassiveHoverQueued++;
    this.pointerDelivery?.noteMove(point.x, point.y, result);
  }

  handleRemoteMouse(event: MouseEvent, coordinatesFromSurface: boolean = false,
    coordinatesFromViewport: boolean = false): void {
    if (this.showGamepadMappingDialog || (this.physicalGamepadEnabled && event.source === SourceType.JOYSTICK)) return;
    if (this.displaySwitchActive) return;
    if (this.showKeyboardMappingDialog || this.showKeyboardCalibration || this.showKeyboardSettings || this.showMouseSettings || this.showOrientationDialog) return;
    if (this.pipSurfaceOwned) return;
    if (this.controlMenu) return;
    if (this.desktopWindowActive === false) {
      // Only the normal viewport hit target can supply inactive hover; no
      // native-queue replay or projected bubbling/fallback input.
      if (this.desktopWindowVisible && !coordinatesFromSurface && !coordinatesFromViewport) {
        this.handleInactiveDesktopHover(event);
      }
      return;
    }
    const moving: boolean = event.action === MouseAction.Move || event.action === MouseAction.Hover;
    if (moving) this.pointerArkMoves++;
    this.pointerLastSource = event.source;
    this.pointerLastTool = event.sourceTool;
    this.pointerTargetDisplayId = event.targetDisplayId ?? -1;
    if (event.action !== MouseAction.Move && event.action !== MouseAction.Hover) {
      RustDeskNapi.appendDiagnosticLog('input',
        `raw_mouse origin=${coordinatesFromViewport ? 'viewport' : coordinatesFromSurface ? 'surface' : 'overlay'} action=${event.action} ` +
        `button=${event.button} source=${event.source} tool=${event.sourceTool} event_time=${event.timestamp ?? 0}`);
    }
    // ArkUI can emit compatibility mouse events for finger/stylus input. Those
    // events must stay on the touch path, otherwise absolute mouse coordinates
    // fight with the relative touchpad coordinates and the cursor jumps.
    if (isTouchOnlyMouseEvent(event.source === SourceType.TouchScreen, event.source === SourceType.Mouse,
      event.sourceTool === SourceTool.MOUSE || event.sourceTool === SourceTool.TOUCHPAD,
      event.sourceTool === SourceTool.Finger || event.sourceTool === SourceTool.Pen)) {
      this.pointerFilteredEvents++;
      return;
    }
    if (this.connectionStatus !== ConnectionStatus.CONNECTED ||
      this.remoteWidth <= 0 || this.remoteHeight <= 0) return;
    // Read the modifier state from the mouse event itself. This remains valid
    // even if ArkUI routes Ctrl/Shift key events to another focused component.
    this.syncModifiersFromPointerEvent(event);
    let action: number = this.mapMouseAction(event);
    let localX: number = coordinatesFromViewport || (this.inputMode === INPUT_MODE_MOUSE && !coordinatesFromSurface) ?
      event.x - this.getDisplayLeft() : event.x;
    let localY: number = coordinatesFromViewport || (this.inputMode === INPUT_MODE_MOUSE && !coordinatesFromSurface) ?
      event.y - this.getDisplayTop() : event.y;
    if (!Number.isFinite(localX) || !Number.isFinite(localY)) return;
    // Local physical buttons also arrive through compatibility touch. Dedup
    // across all button paths, while retaining the local movement policy.
    const duplicate: boolean = this.remoteExternalDisplay || action > 0 ?
      this.physicalMouseDeduplicator.consumePointerDuplicate(action, localX, localY, Date.now(),
        coordinatesFromViewport ? 4 : 2, true, event.timestamp) :
      this.physicalMouseDeduplicator.consumeDuplicate(action, localX, localY, Date.now());
    if (duplicate) {
      this.pointerDuplicateEvents++;
      if (action > 0) RustDeskNapi.appendDiagnosticLog('input',
        `physical_mouse_duplicate action=${action} origin=${coordinatesFromViewport ? 'viewport' : 'arkui'}`);
      event.stopPropagation();
      return;
    }
    this.noteProjectedPhysicalPointer();
    this.lastMouseEventAt = Date.now();
    this.remoteToolbarHoverCursorSuppressed = false;
    this.pointerOverRemoteViewport = true;
    if (this.desktopWindow) this.schedulePcToolbarAutoCollapse();
    this.updateSystemPointerVisibility();
    this.clearLongPressTimer();
    this.clearTapTimer();
    this.requestRemoteInputFocus();

    let remotePoint: RemotePoint = this.updatePointerFromLocal(localX, localY);
    this.edgePanTouchActive = false;
    if (event.action === MouseAction.Move || event.action === MouseAction.Hover) {
      this.updateEdgeAutoPan(remotePoint.x, remotePoint.y, false);
    } else {
      this.stopEdgeAutoPan();
    }
    if (action > 0 && this.showVirtualMouse && !this.relativeMouseEnabled) {
      ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, 0);
      this.pointerVirtualButtonMoves++;
    }
    this.reconcilePhysicalMouseButtons(event, remotePoint.x, remotePoint.y);
    if (action < 0) {
      return;
    }

    let now: number = Date.now();
    if (action === 0 && now - this.lastMoveSentAt <= 8) {
      return;
    }
    if (action === 0) {
      this.lastMoveSentAt = now;
    }
    if (action === 1) {
      this.lastMappedPhysicalLeftDownTimestamp = event.timestamp ?? 0;
      this.sendLeftDown(remotePoint.x, remotePoint.y, false);
    } else if (action === 2) {
      const hadLeftDown: boolean = this.leftButtonHeld;
      this.sendLeftUp(remotePoint.x, remotePoint.y, true);
      if (hadLeftDown) {
        this.lastMappedPhysicalLeftUpAt = now;
        this.lastMappedPhysicalLeftUpTimestamp = event.timestamp ?? 0;
      }
    } else if (action === 3) {
      this.sendRightDown(remotePoint.x, remotePoint.y);
    } else if (action === 4) {
      this.sendRightUp(remotePoint.x, remotePoint.y, true);
    } else {
      const result: number | undefined = ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, action);
      if (action === 0) {
        if (!this.showVirtualMouse && !this.relativeMouseEnabled) {
          this.pointerDelivery?.noteMove(remotePoint.x, remotePoint.y, result);
        }
        this.pointerForwardedMoves++;
      }
    }
    if (action > 0) {
      RustDeskNapi.appendDiagnosticLog('input',
        `physical_mouse action=${action} button=${event.button} source=${event.source}`);
    }
    event.stopPropagation();
  }

  handleRemoteAxis(event: AxisEvent): void {
    if (this.showGamepadMappingDialog || (this.physicalGamepadEnabled && event.source === SourceType.JOYSTICK)) return;
    if (this.displaySwitchActive) return;
    if (this.showKeyboardMappingDialog || this.showKeyboardCalibration || this.showKeyboardSettings || this.showMouseSettings || this.showOrientationDialog) return;
    if (this.desktopWindowActive === false) return;
    if (this.pipSurfaceOwned) return;
    if (this.controlMenu) return;
    if (this.connectionStatus !== ConnectionStatus.CONNECTED) {
      return;
    }
    if (event.action !== AxisAction.UPDATE && event.action !== AxisAction.BEGIN) {
      this.remoteWheel.finishAxis(event.action === AxisAction.END, event.deviceId ?? -1);
      if (event.action !== AxisAction.END) this.padContactPair = undefined;
      return;
    }
    const scale = event.getPinchAxisScaleValue?.() ?? 0;
    if (scale > 0 && scale !== 1) {
      this.remoteWheel.reset();
      this.padContactPair = undefined;
      return;
    }
    const rawX: number = event.getHorizontalAxisValue();
    const rawY: number = event.getVerticalAxisValue();
    // Dual contacts are stronger evidence than a compatibility mouse label.
    // Keep their parallel axis stream under the same duplicate suppression.
    const pair = this.padContactPair;
    const age = pair === undefined ? -1 : Date.now() - pair.time;
    const simultaneous = age >= 0 && age <= 250 && (event.deviceId ?? -1) >= 0 &&
      event.deviceId === this.padContactDevice && !event.scrollStep;
    const source: string = event.sourceTool === SourceTool.TOUCHPAD || simultaneous ? 'touchpad' : 'mouse';
    this.dispatchPhysicalWheel(event, source, rawX, -rawY, event.scrollStep ?? 0);
  }

  dispatchPhysicalWheel(event: BaseEvent, source: string, x: number, y: number, scrollStep: number = 0): void {
    this.syncModifiersFromPointerEvent(event);
    const now: number = Date.now();
    const step: RemoteWheelStep = this.remoteWheel.convert(x, y, source, event.deviceId ?? -1, now, scrollStep);
    this.wheelDiagnosticEvents++;
    if (source === 'touchpad') this.wheelDiagnosticPads++;
    if (source === 'touchpad-contact') this.wheelDiagnosticContacts++;
    if (x === 0 && y === 0) this.wheelDiagnosticZero++;
    if (step.duplicate) this.wheelDiagnosticDuplicate++;
    if (step.limited) this.wheelDiagnosticLimited++;
    if (step.x === 0 && step.y === 0) {
      return;
    }

    this.directTapAnchor = undefined;
    this.stopEdgeAutoPan();
    this.clearLongPressTimer();
    this.clearTapTimer();
    this.requestRemoteInputFocus();
    const result = ConnectionService.sendMouseWheel(step.x, step.y);
    if (result === 0) this.wheelDiagnosticQueued++;
    else this.wheelDiagnosticFailed++;
  }

  mapMouseAction(event: MouseEvent): number {
    if (event.action === MouseAction.Move) {
      return 0;
    }
    if (event.button === MouseButton.Left) {
      if (event.action === MouseAction.Press) {
        return 1;
      }
      if (event.action === MouseAction.Release) {
        return 2;
      }
    }
    if (event.button === MouseButton.Right) {
      if (event.action === MouseAction.Press) {
        return 3;
      }
      if (event.action === MouseAction.Release) {
        return 4;
      }
    }
    if (event.action === MouseAction.Release && event.button === MouseButton.None) {
      if (this.leftButtonHeld) {
        RustDeskNapi.appendDiagnosticLog('input', 'mouse_left_up recovered_from_none_button');
        return 2;
      }
      if (this.rightButtonHeld) {
        RustDeskNapi.appendDiagnosticLog('input', 'mouse_right_up recovered_from_none_button');
        return 4;
      }
    }
    if (event.action === MouseAction.Press && event.button === MouseButton.None &&
      event.pressedButtons !== undefined) {
      if (event.pressedButtons.indexOf(MouseButton.Left) >= 0) {
        RustDeskNapi.appendDiagnosticLog('input', 'mouse_left_down recovered_from_none_button');
        return 1;
      }
      if (event.pressedButtons.indexOf(MouseButton.Right) >= 0) {
        RustDeskNapi.appendDiagnosticLog('input', 'mouse_right_down recovered_from_none_button');
        return 3;
      }
    }
    return -1;
  }

  updatePointerFromLocal(localX: number, localY: number): RemotePoint {
    if (this.relativeMouseEnabled) {
      if (this.relativePointerSampleValid) {
        const sensitivity: number = this.gameModeEnabled ? this.gameRelativeSensitivity / 100 : 1;
        ConnectionService.sendRelativeMouseDelta(
          (localX - this.relativePointerX) * this.remoteWidth / Math.max(1, this.getDisplayWidth()) * sensitivity,
          (localY - this.relativePointerY) * this.remoteHeight / Math.max(1, this.getDisplayHeight()) * sensitivity);
      }
      this.relativePointerX = localX;
      this.relativePointerY = localY;
      this.relativePointerSampleValid = true;
      return { x: this.lastAbsX, y: this.lastAbsY };
    }
    this.markLocalPointerInput();
    let displayWidth: number = this.getDisplayWidth();
    let displayHeight: number = this.getDisplayHeight();
    let clampedX: number = Math.max(0, Math.min(displayWidth, localX));
    let clampedY: number = Math.max(0, Math.min(displayHeight, localY));
    let remoteX: number = Math.max(0, Math.min(this.remoteWidth - 1, clampedX * this.remoteWidth / displayWidth));
    let remoteY: number = Math.max(0, Math.min(this.remoteHeight - 1, clampedY * this.remoteHeight / displayHeight));
    this.lastAbsX = remoteX;
    this.lastAbsY = remoteY;
    this.pointerInitialized = true;
    this.remoteCursorAbsX = remoteX;
    this.remoteCursorAbsY = remoteY;
    // The peer deliberately does not echo our own cursor motion immediately.
    // Local prediction is therefore required even after an authoritative
    // remote position has already been received.
    this.updateCursorOverlayFromPosition(remoteX, remoteY);
    if (this.showVirtualMouse && !this.virtualMouseDragActive && this.isHandheldDevice()) {
      this.alignVirtualMouseToRemotePosition(remoteX, remoteY, false);
    }
    return { x: remoteX, y: remoteY };
  }

  ensurePointerInitialized(): void {
    if (!this.pointerInitialized) {
      this.lastAbsX = Math.max(0, (this.remoteWidth - 1) / 2);
      this.lastAbsY = Math.max(0, (this.remoteHeight - 1) / 2);
      this.pointerInitialized = true;
    }
    if (this.hasAuthoritativeRemoteCursor) {
      this.updateCursorOverlayFromPosition(this.remoteCursorAbsX, this.remoteCursorAbsY);
    } else {
      this.updateCursorOverlayFromRemote();
    }
  }

  updatePointerFromDelta(deltaX: number, deltaY: number): RemotePoint {
    this.markLocalPointerInput();
    this.ensurePointerInitialized();
    let displayWidth: number = Math.max(1, this.getDisplayWidth());
    let displayHeight: number = Math.max(1, this.getDisplayHeight());
    let remoteDeltaX: number = deltaX * this.remoteWidth / displayWidth * TOUCHPAD_POINTER_SPEED;
    let remoteDeltaY: number = deltaY * this.remoteHeight / displayHeight * TOUCHPAD_POINTER_SPEED;
    if (this.relativeMouseEnabled) {
      // Do not clamp to our predicted cursor or throttle away movement: KVM does not echo position.
      const sensitivity: number = this.gameModeEnabled ? this.gameRelativeSensitivity / 100 : 1;
      ConnectionService.sendRelativeMouseDelta(remoteDeltaX * sensitivity, remoteDeltaY * sensitivity);
      return { x: this.lastAbsX, y: this.lastAbsY };
    }
    this.lastAbsX = Math.max(0, Math.min(this.remoteWidth - 1, this.lastAbsX + remoteDeltaX));
    this.lastAbsY = Math.max(0, Math.min(this.remoteHeight - 1, this.lastAbsY + remoteDeltaY));
    if (!this.preferAuthoritativeCursor) {
      this.remoteCursorAbsX = this.lastAbsX;
      this.remoteCursorAbsY = this.lastAbsY;
      this.updateCursorOverlayFromRemote();
    }
    return { x: this.lastAbsX, y: this.lastAbsY };
  }

  shouldFollowTouchMouse(): boolean {
    return this.touchMouseFollowBlockReason() === 'enabled';
  }

  touchMouseFollowBlockReason(): string {
    if (!this.isHandheldDevice()) return 'not_handheld';
    if (!this.edgeAutoPanEnabled) return 'disabled';
    if (this.inputMode !== INPUT_MODE_MOUSE) return 'not_mouse_mode';
    if (this.relativeMouseEnabled) return 'relative_mouse';
    if (this.isPanMode) return 'manual_pan';
    if (this.isRemoteKeyboardBlockingPointer()) return 'keyboard_visible';
    if (this.connectionStatus !== ConnectionStatus.CONNECTED) return 'not_connected';
    if (this.componentWidth <= 0 || this.componentHeight <= 0 || this.remoteWidth <= 0 || this.remoteHeight <= 0) {
      return 'invalid_viewport';
    }
    return this.canPanViewport() ? 'enabled' : 'no_overflow';
  }

  updateCenterFollowPointer(deltaX: number, deltaY: number, gain: number): RemotePoint {
    // No dwell, inertia or timer-generated mouse packets on the touch path.
    this.stopEdgeAutoPan();
    this.markLocalPointerInput();
    this.ensurePointerInitialized();
    const origin: RemotePoint = this.remotePointToVisual(0, 0);
    const scaleX: number = this.getDisplayWidth() * this.zoomScale / this.remoteWidth;
    const scaleY: number = this.getDisplayHeight() * this.zoomScale / this.remoteHeight;
    const x = followTouchMouseAxis(this.lastAbsX, deltaX * gain, scaleX, this.remoteWidth,
      this.componentWidth, origin.x, this.offsetX, this.getHorizontalPanLimit(this.zoomScale));
    const y = followTouchMouseAxis(this.lastAbsY, deltaY * gain, scaleY, this.remoteHeight,
      this.componentHeight, origin.y, this.offsetY, this.getVerticalPanLimit(this.zoomScale));
    // Pointer and viewport are updated in the same input callback; do not
    // request a video refresh or feed viewport motion back as extra input.
    this.offsetX = x.offset;
    this.offsetY = y.offset;
    this.lastAbsX = x.pointer;
    this.lastAbsY = y.pointer;
    this.remoteCursorAbsX = x.pointer;
    this.remoteCursorAbsY = y.pointer;
    this.updateCursorOverlayFromPosition(x.pointer, y.pointer);
    return { x: x.pointer, y: y.pointer };
  }

  updateCursorOverlayFromRemote(): void {
    this.updateCursorOverlayFromPosition(this.lastAbsX, this.lastAbsY);
  }

  refreshCursorOverlayGeometry(reason: string): void {
    // A layout or cursor-shape change must not resurrect a hidden cursor or
    // move the remote pointer. Reuse the position currently being displayed:
    // local prediction normally wins, except while a drag follows the peer.
    if (!this.showCursor || !this.pointerInitialized || this.componentWidth <= 0 || this.componentHeight <= 0 ||
      this.remoteWidth <= 0 || this.remoteHeight <= 0) return;
    const useRemote: boolean = this.preferAuthoritativeCursor && this.hasAuthoritativeRemoteCursor;
    const x: number = useRemote ? this.remoteCursorAbsX : this.lastAbsX;
    const y: number = useRemote ? this.remoteCursorAbsY : this.lastAbsY;
    if (!Number.isFinite(x) || !Number.isFinite(y) || x < 0 || y < 0 ||
      x >= this.remoteWidth || y >= this.remoteHeight) return;
    this.updateCursorOverlayFromPosition(x, y);
    if (reason === 'viewport') this.pointerViewportCursorReflows++;
    if (reason === 'shape') this.pointerShapeCursorReflows++;
  }

  updateCursorOverlayFromPosition(remoteX: number, remoteY: number): void {
    let displayWidth: number = Math.max(1, this.getDisplayWidth());
    let displayHeight: number = Math.max(1, this.getDisplayHeight());
    let scaleX: number = displayWidth / Math.max(1, this.remoteWidth);
    let scaleY: number = displayHeight / Math.max(1, this.remoteHeight);
    let imageWidth: number = this.remoteCursorImageWidth > 0 ? this.remoteCursorImageWidth * scaleX : FALLBACK_CURSOR_WIDTH;
    let imageHeight: number = this.remoteCursorImageHeight > 0 ? this.remoteCursorImageHeight * scaleY : FALLBACK_CURSOR_HEIGHT;
    let hotX: number = this.remoteCursorImageWidth > 0 ? this.remoteCursorHotX * scaleX : FALLBACK_CURSOR_HOT_X;
    let hotY: number = this.remoteCursorImageHeight > 0 ? this.remoteCursorHotY * scaleY : FALLBACK_CURSOR_HOT_Y;
    this.cursorImageWidth = Math.max(1, imageWidth);
    this.cursorImageHeight = Math.max(1, imageHeight);
    this.cursorHotspotX = hotX;
    this.cursorHotspotY = hotY;
    this.cursorX = this.getDisplayLeft() + remoteX * scaleX - hotX;
    this.cursorY = this.getDisplayTop() + remoteY * scaleY - hotY;
    this.showCursor = true;
  }

  beginLocalPointerGesture(): void {
    this.localPointerGestureActive = true;
    this.preferAuthoritativeCursor = false;
    this.markLocalPointerInput();
  }

  endLocalPointerGesture(): void {
    if (this.localPointerGestureActive) {
      this.localPointerGestureActive = false;
      if (!this.preferAuthoritativeCursor) {
        this.markLocalPointerInput();
      }
    }
  }

  markLocalPointerInput(): void {
    this.lastLocalPointerInputAt = Date.now();
    this.localPointerInputRevision++;
    if (this.remoteCursorEmbedded && !this.embeddedCursorOverlayFallback) {
      this.embeddedCursorOverlayFallback = true;
      RustDeskNapi.appendDiagnosticLog('input',
        `embedded_cursor_overlay_fallback display=${this.currentDisplay}`);
    }
  }

  handleRemoteKey(event: KeyEvent): boolean {
    if (this.showGamepadMappingDialog) return false;
    if (this.physicalGamepadEnabled && event.keySource === KeySource.JOYSTICK) return true;
    if (this.pipSurfaceOwned) return false;
    if (this.showCommunicationPanel) return false;
    if (this.showKeyboardMappingDialog || this.showKeyboardCalibration || this.showKeyboardSettings || this.showMouseSettings || this.showOrientationDialog) return false;
    if (this.desktopWindowActive === false) return false;
    // Local verification takes precedence over a stale remote menu.
    if (this.connectionStatus !== ConnectionStatus.CONNECTED) return false;
    if (this.controlMenu) {
      if (event.type === KeyType.Down && this.mapControlKeyCode(event.keyCode) === 27) this.setControlMenu('');
      return true;
    }
    this.drainNativeInputEvents();
    if (this.connectionStatus !== ConnectionStatus.CONNECTED) {
      return false;
    }
    if (event.type !== KeyType.Down && event.type !== KeyType.Up) return false;
    if (this.multilinePasteActive && event.type === KeyType.Down) this.cancelClipboardShortcut();

    const deviceId: number = Number.isSafeInteger(event.deviceId) && event.deviceId >= 0 ? event.deviceId : -1;
    let controlCode: number = this.mapControlKeyCode(event.keyCode);
    let action: number = event.type === KeyType.Down ? 0 : 1;
    if (this.desktopPaste && controlCode > 0 &&
      this.deferDesktopKey(event.keyCode, controlCode, 0, action, 'ark', deviceId)) return true;
    if (controlCode === 20) {
      ConnectionService.sendCapsLockEvent(action, event.isCapsLockOn);
      return true;
    }
    if (!this.isModifierControlCode(controlCode)) {
      this.syncModifiersFromKeyEvent(event);
      if (event.isCapsLockOn !== undefined) {
        ConnectionService.syncCapsLockState(event.isCapsLockOn);
      }
    }
    if (isNavigationControlKey(controlCode)) {
      return this.forwardRemoteNavigationKey(controlCode, action === 0, 'ark', deviceId);
    }
    if (this.showKeyboardPanel) {
      if (this.isModifierControlCode(controlCode)) {
        ConnectionService.sendHardwareControlKey(controlCode, action, event.keyCode, 'ark', deviceId);
        return true;
      }
      return false;
    }
    if (controlCode > 0) {
      ConnectionService.sendHardwareControlKey(controlCode, action, event.keyCode, 'ark', deviceId);
      return true;
    }

    let text: string = this.getKeyEventText(event);
    let physicalHidCode: number = this.mapHarmonyKeyCodeToUsbHidCode(event.keyCode);
    if (physicalHidCode > 0) {
      if (this.handlePcClipboardPasteKey(physicalHidCode, action, 'ark')) return true;
      if (this.desktopPaste &&
        this.deferDesktopKey(event.keyCode, 0, physicalHidCode, action, 'ark', deviceId)) return true;
      let letter: string = this.mapHarmonyKeyCodeToLetter(event.keyCode);
      if (letter.length > 0) {
        ConnectionService.sendLetterKeyEvent(letter, physicalHidCode, action);
      } else {
        ConnectionService.sendPhysicalKeyEvent(physicalHidCode, action);
      }
      return true;
    }

    if (text.length > 0) {
      let hidCode: number = this.mapAsciiToUsbHidCode(text);
      if (hidCode > 0) {
        if (this.desktopPaste && this.deferDesktopKey(event.keyCode, 0, hidCode, action, 'ark', deviceId)) return true;
        ConnectionService.sendPhysicalKeyEvent(hidCode, action);
      } else if (event.type === KeyType.Down) {
        if (this.desktopPaste) this.cancelClipboardShortcut();
        ConnectionService.sendText(text);
      }
      return true;
    }
    return false;
  }

  forwardRemoteNavigationKey(controlCode: number, down: boolean, source: string, deviceId: number = -1): boolean {
    const composing: boolean = this.showKeyboardPanel && this.keyboardComposing;
    const action: number = this.navigationKeys.route(controlCode, down, source, composing);
    if (action >= 0) {
      ConnectionService.sendHardwareControlKey(controlCode, action, controlCode, source, deviceId);
    }
    // Navigation names contain no typed text, passwords or candidate contents.
    RustDeskNapi.appendDiagnosticLog('input-navigation',
      `key=${navigationKeyName(controlCode)} source=${source} action=${action} ` +
      `ime=${composing ? 1 : 0} panel=${this.showKeyboardPanel ? 1 : 0}`);
    return action !== NAVIGATION_LOCAL;
  }

  releaseRemoteNavigationKeys(reason: string): void {
    const held: number[] = this.navigationKeys.reset();
    for (const code of held) ConnectionService.sendHardwareControlKey(code, 1, code);
    if (held.length > 0) {
      RustDeskNapi.appendDiagnosticLog('input-navigation', `release reason=${reason} count=${held.length}`);
    }
  }

  syncModifiersFromKeyEvent(event: KeyEvent): void {
    if (event.getModifierKeyState === undefined) {
      return;
    }
    let meta: boolean = false;
    try {
      meta = event.getModifierKeyState(['Meta']);
    } catch (_ignored) {
    }
    try {
      ConnectionService.syncHeldModifierState(
        event.getModifierKeyState(['Ctrl']),
        event.getModifierKeyState(['Shift']),
        event.getModifierKeyState(['Alt']),
        meta
      );
    } catch (_e) {
    }
  }

  syncModifiersFromPointerEvent(event: BaseEvent): void {
    this.drainNativeInputEvents();
    if (event.getModifierKeyState === undefined) {
      return;
    }
    let meta: boolean = false;
    try {
      meta = event.getModifierKeyState(['Meta']);
    } catch (_ignored) {
    }
    try {
      ConnectionService.syncHeldModifierState(
        event.getModifierKeyState(['Ctrl']),
        event.getModifierKeyState(['Shift']),
        event.getModifierKeyState(['Alt']),
        meta
      );
    } catch (_e) {
    }
  }

  requestRemoteInputFocus(): void {
    if (this.pipSurfaceOwned) return;
    if (this.showCommunicationPanel) return;
    if (this.desktopWindowActive === false) return;
    if (this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    if (this.showKeyboardPanel) {
      this.keepRemoteKeyboardForPointer();
      return;
    }
    try {
      this.getUIContext()?.getFocusController().requestFocus('remoteNativeInputCapture');
    } catch (_e) {
      try {
        this.getUIContext()?.getFocusController().requestFocus('remoteInputCapture');
      } catch (_ignored) {
        // Some windows reject focus while relayout or navigation is in progress.
      }
    }
  }

  getKeyEventText(event: KeyEvent): string {
    if (event.keyText.length === 1) {
      return event.keyText;
    }
    if (event.unicode !== undefined && event.unicode > 0) {
      return String.fromCharCode(event.unicode);
    }
    return '';
  }

  mapAsciiToUsbHidCode(text: string): number {
    if (text.length !== 1) {
      return 0;
    }
    const normalized: string = text.toLowerCase();
    const codePoint: number = normalized.charCodeAt(0);
    if (codePoint >= 97 && codePoint <= 122) {
      return 0x04 + codePoint - 97;
    }
    if (codePoint >= 49 && codePoint <= 57) {
      return 0x1E + codePoint - 49;
    }
    if (codePoint === 48) {
      return 0x27;
    }
    return 0;
  }

  mapHarmonyKeyCodeToUsbHidCode(keyCode: number): number {
    if (keyCode >= 2017 && keyCode <= 2042) {
      return 0x04 + keyCode - 2017;
    }
    if (keyCode >= 2000 && keyCode <= 2009) {
      const digit: number = keyCode - 2000;
      return digit === 0 ? 0x27 : 0x1D + digit;
    }
    switch (keyCode) {
      case 2043: return 0x36;
      case 2044: return 0x37;
      case 2056: return 0x35;
      case 2057: return 0x2D;
      case 2058: return 0x2E;
      case 2059: return 0x2F;
      case 2060: return 0x30;
      case 2061: return 0x31;
      case 2062: return 0x33;
      case 2063: return 0x34;
      case 2064: return 0x38;
      default: return 0;
    }
  }

  mapHarmonyKeyCodeToLetter(keyCode: number): string {
    if (keyCode >= 2017 && keyCode <= 2042) {
      return 'abcdefghijklmnopqrstuvwxyz'.charAt(keyCode - 2017);
    }
    return '';
  }

  mapControlKeyCode(keyCode: number): number {
    if (keyCode >= 2090 && keyCode <= 2101) {
      // HarmonyOS KEYCODE_F1..KEYCODE_F12 -> the stable virtual-key range
      // consumed by the native RustDesk protocol mapping.
      return 112 + keyCode - 2090;
    }
    switch (keyCode) {
      case 2045:
        return 18;
      case 2046:
        return 165;
      case 2047:
        return 16;
      case 2048:
        return 161;
      case 2012:
        return 38;
      case 2013:
        return 40;
      case 2014:
        return 37;
      case 2015:
        return 39;
      case 2049:
        return 9;
      case 2050:
        return 32;
      case 2054:
        return 13;
      case 2055:
        return 8;
      case 2068:
        return 33;
      case 2069:
        return 34;
      case 2070:
        return 27;
      case 2071:
        return 46;
      case 2072:
        return 17;
      case 2073:
        return 163;
      case 2074:
        return 20;
      case 2076:
        return 91;
      case 2077:
        return 92;
      case 2081:
        return 36;
      case 2082:
        return 35;
      case 2083:
        return 45;
      default:
        return 0;
    }
  }

  isModifierControlCode(controlCode: number): boolean {
    return controlCode === 16 || controlCode === 161 || controlCode === 17 || controlCode === 163 ||
      controlCode === 18 || controlCode === 165 || controlCode === 91 || controlCode === 92;
  }

  handleMultiTouch(event: TouchEvent): void {
    const first = this.touchGesturePoint(event.touches[0]);
    const second = this.touchGesturePoint(event.touches[1]);
    let dx: number = first.x - second.x;
    let dy: number = first.y - second.y;
    let distance: number = Math.sqrt(dx * dx + dy * dy);
    let centerX: number = (first.x + second.x) / 2;
    let centerY: number = (first.y + second.y) / 2;
    if (!this.multiTouchActive) {
      // A release cannot be the beginning of a new two-finger tap.
      if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.touchSequenceDraining = true;
        return;
      }
      this.endLocalPointerGesture();
      this.multiTouchActive = true;
      this.multiTouchGesture = 0;
      this.multiTouchStartedAt = Date.now();
      this.multiTouchStartCenterX = centerX;
      this.multiTouchStartCenterY = centerY;
      this.multiTouchLastCenterX = centerX;
      this.multiTouchLastCenterY = centerY;
      this.multiTouchMoved = false;
      this.touchpadFinalMovePending = false;
      RustDeskNapi.appendDiagnosticLog('gesture',
        `multi_begin fingers=${this.touchSequenceMaxFingers} zoom=${this.zoomScale.toFixed(2)} distance_space=window_vp`);
      this.clearLongPressTimer();
      this.flushPendingTap();
      this.sendLeftUp(this.lastAbsX, this.lastAbsY);
      this.pinchStartDistance = distance;
      this.pinchStartScale = this.zoomScale;
      this.lastPinchCenterX = centerX;
      this.lastPinchCenterY = centerY;
      this.lastPinchUpdateAt = Date.now();
      if (this.inputMode === INPUT_MODE_TOUCH && !this.showVirtualMouse && !this.relativeMouseEnabled) {
        let remotePoint: RemotePoint = this.updatePointerFromLocal(
          (event.touches[0].x + event.touches[1].x) / 2,
          (event.touches[0].y + event.touches[1].y) / 2);
        this.multiTouchRemoteX = remotePoint.x;
        this.multiTouchRemoteY = remotePoint.y;
      } else {
        this.ensurePointerInitialized();
        this.multiTouchRemoteX = this.lastAbsX;
        this.multiTouchRemoteY = this.lastAbsY;
      }
      return;
    }

    if (event.type === TouchType.Move) {
      let distanceChange: number = Math.abs(distance - this.pinchStartDistance);
      let centerMoveX: number = centerX - this.multiTouchStartCenterX;
      let centerMoveY: number = centerY - this.multiTouchStartCenterY;
      let centerMove: number = Math.sqrt(centerMoveX * centerMoveX + centerMoveY * centerMoveY);
      if (distanceChange >= PINCH_DISTANCE_THRESHOLD || centerMove >= MULTI_TOUCH_MOVE_THRESHOLD) {
        this.multiTouchMoved = true;
      }
      if (this.multiTouchGesture === 0) {
        if (distanceChange >= PINCH_DISTANCE_THRESHOLD) {
          this.multiTouchGesture = 2;
          this.isPinching = true;
        } else if (centerMove >= MULTI_TOUCH_MOVE_THRESHOLD) {
          this.multiTouchGesture = 1;
          this.remoteWheel.reset();
          this.multiTouchScrollPositioned = false;
        }
      }

      // Keep the original centroid while deciding. The wheel has its own
      // burst limit: the pinch renderer's 16 ms throttle would lose short swipes.
      if (this.multiTouchGesture === 1) {
        const scrollX: number = centerX - this.multiTouchLastCenterX;
        const scrollY: number = centerY - this.multiTouchLastCenterY;
        this.multiTouchLastCenterX = centerX;
        this.multiTouchLastCenterY = centerY;
        this.sendTouchScroll(scrollX, scrollY, true);
        return;
      }

      let now: number = Date.now();
      if (now - this.lastPinchUpdateAt < 16) {
        return;
      }
      let deltaX: number = centerX - this.lastPinchCenterX;
      let deltaY: number = centerY - this.lastPinchCenterY;
      this.lastPinchUpdateAt = now;
      this.lastPinchCenterX = centerX;
      this.lastPinchCenterY = centerY;

      if (this.multiTouchGesture === 2 && this.pinchStartDistance > 0) {
        let nextScale: number = Math.max(0.5,
          Math.min(5.0, this.pinchStartScale * distance / this.pinchStartDistance));
        // Anchor the previous centroid, then translate by the real window
        // movement. Local coordinates are used only for this inverse mapping.
        const localCenterX: number = (event.touches[0].x + event.touches[1].x) / 2 - deltaX / this.zoomScale;
        const localCenterY: number = (event.touches[0].y + event.touches[1].y) / 2 - deltaY / this.zoomScale;
        let displayLocalX: number = this.inputMode === INPUT_MODE_MOUSE ? localCenterX - this.getDisplayLeft() : localCenterX;
        let displayLocalY: number = this.inputMode === INPUT_MODE_MOUSE ? localCenterY - this.getDisplayTop() : localCenterY;
        this.applyPinchTransform(displayLocalX, displayLocalY, nextScale, deltaX, deltaY);
      }
    }

    if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.finishMultiTouchGesture();
    }
  }

  finishMultiTouchGesture(): void {
    if (!this.multiTouchActive) {
      return;
    }
    let isTwoFingerTap: boolean = this.touchSequenceMaxFingers === 2 &&
      this.multiTouchGesture === 0 && !this.multiTouchMoved &&
      Date.now() - this.multiTouchStartedAt <= 500;
    RustDeskNapi.appendDiagnosticLog('gesture',
      `multi_end kind=${this.multiTouchGesture} max_fingers=${this.touchSequenceMaxFingers} ` +
      `moved=${this.multiTouchMoved} right_click=${isTwoFingerTap}`);
    this.touchSequenceDraining = true;
    if (isTwoFingerTap) {
      const gesture: number = this.syncOrdinaryMouseButtonPosition(this.multiTouchRemoteX, this.multiTouchRemoteY);
      const press: number | undefined = ConnectionService.sendMouseEvent(this.multiTouchRemoteX, this.multiTouchRemoteY, 3);
      this.pointerDelivery?.noteResult('press', gesture, press);
      ConnectionService.sendMouseEvent(this.multiTouchRemoteX, this.multiTouchRemoteY, 4);
    }
    if (this.multiTouchGesture === 2 && this.peerPreferences && !this.isPcDevice()) {
      this.rememberedHandheldZoomScale = this.zoomScale;
      this.peerPreferences.set('handheld-zoom', this.zoomScale.toString());
    }
    this.multiTouchActive = false;
    this.multiTouchGesture = 0;
    this.multiTouchStartedAt = 0;
    this.multiTouchMoved = false;
    this.isPinching = false;
    this.pinchStartDistance = 0;
    this.lastPinchCenterX = 0;
    this.lastPinchCenterY = 0;
    this.lastPinchUpdateAt = 0;
    this.lastPinchEndedAt = Date.now();
    this.ignoreTouchUntilNextDown = true;
    this.clampViewportOffset();
  }

  sendTouchScroll(deltaX: number, deltaY: number, fromCanvas: boolean = false): void {
    if (this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    const step: RemoteWheelStep = this.remoteWheel.convert(-deltaX, -deltaY, 'touch', -1, Date.now());
    if (step.x === 0 && step.y === 0) return;
    // Wheel packets have no position. In direct touch only, target the area
    // under the initial fingers once, without clicking or dragging the cursor.
    if (fromCanvas && this.inputMode === INPUT_MODE_TOUCH && !this.showVirtualMouse &&
      !this.relativeMouseEnabled && !this.multiTouchScrollPositioned) {
      const x: number = this.multiTouchRemoteX;
      const y: number = this.multiTouchRemoteY;
      if (!Number.isFinite(x) || !Number.isFinite(y) ||
        x < 0 || y < 0 || x >= this.remoteWidth || y >= this.remoteHeight) return;
      const result: number | undefined = ConnectionService.sendMouseEvent(x, y, 0);
      this.pointerDelivery?.noteMove(x, y, result);
      if (result !== 0) return;
      this.multiTouchScrollPositioned = true;
    }
    ConnectionService.sendMouseWheel(step.x, step.y);
  }

  updateEdgeAutoPan(remoteX: number, remoteY: number, fromTouch: boolean): void {
    if (this.relativeMouseEnabled) { this.stopEdgeAutoPan(); return; }
    if (!this.edgeAutoPanEnabled || this.inputMode !== INPUT_MODE_MOUSE || !this.canPanViewport() ||
      this.isPanMode || this.connectionStatus !== ConnectionStatus.CONNECTED || this.isRemoteKeyboardBlockingPointer() ||
      this.componentWidth <= 0 || this.componentHeight <= 0) {
      this.stopEdgeAutoPan();
      return;
    }

    let visualPoint: RemotePoint = this.remotePointToVisual(remoteX, remoteY);
    let edgeZone: number = Math.max(32, Math.min(56,
      Math.min(this.componentWidth, this.componentHeight) * 0.065));
    let vectorX: number = 0;
    let vectorY: number = 0;
    if (visualPoint.x <= edgeZone) {
      vectorX = -Math.min(1, Math.max(0, (edgeZone - visualPoint.x) / edgeZone));
    } else if (visualPoint.x >= this.componentWidth - edgeZone) {
      vectorX = Math.min(1, Math.max(0,
        (visualPoint.x - (this.componentWidth - edgeZone)) / edgeZone));
    }
    if (visualPoint.y <= edgeZone) {
      vectorY = -Math.min(1, Math.max(0, (edgeZone - visualPoint.y) / edgeZone));
    } else if (visualPoint.y >= this.componentHeight - edgeZone) {
      vectorY = Math.min(1, Math.max(0,
        (visualPoint.y - (this.componentHeight - edgeZone)) / edgeZone));
    }

    // Ignore the outermost soft edge of the trigger band. The pointer must be
    // deliberately close to the border before the dwell timer starts.
    if (Math.abs(vectorX) < 0.18) vectorX = 0;
    if (Math.abs(vectorY) < 0.18) vectorY = 0;
    let panLimitX: number = this.getHorizontalPanLimit(this.zoomScale);
    let panLimitY: number = this.getVerticalPanLimit(this.zoomScale);
    if ((vectorX < 0 && this.offsetX >= panLimitX - 0.5) ||
      (vectorX > 0 && this.offsetX <= -panLimitX + 0.5)) {
      vectorX = 0;
    }
    if ((vectorY < 0 && this.offsetY >= panLimitY - 0.5) ||
      (vectorY > 0 && this.offsetY <= -panLimitY + 0.5)) {
      vectorY = 0;
    }
    if (vectorX === 0 && vectorY === 0) {
      this.stopEdgeAutoPan();
      return;
    }

    let oldSignX: number = Math.sign(this.edgePanVectorX);
    let oldSignY: number = Math.sign(this.edgePanVectorY);
    let newSignX: number = Math.sign(vectorX);
    let newSignY: number = Math.sign(vectorY);
    if (oldSignX !== newSignX || oldSignY !== newSignY || this.edgePanEnteredAt === 0) {
      this.edgePanEnteredAt = Date.now();
      this.edgePanLastTickAt = this.edgePanEnteredAt;
      this.edgePanMoving = false;
    }
    this.edgePanVectorX = vectorX;
    this.edgePanVectorY = vectorY;
    this.edgePanTargetVisualX = Math.max(0, Math.min(this.componentWidth, visualPoint.x));
    this.edgePanTargetVisualY = Math.max(0, Math.min(this.componentHeight, visualPoint.y));
    this.edgePanFromTouch = fromTouch;
    if (fromTouch) {
      this.edgePanTouchActive = true;
    }
    this.scheduleEdgeAutoPan();
  }

  remotePointToVisual(remoteX: number, remoteY: number): RemotePoint {
    let displayWidth: number = Math.max(1, this.getDisplayWidth());
    let displayHeight: number = Math.max(1, this.getDisplayHeight());
    let scaleX: number = displayWidth / Math.max(1, this.remoteWidth);
    let scaleY: number = displayHeight / Math.max(1, this.remoteHeight);
    let baseX: number = this.getDisplayLeft() + remoteX * scaleX;
    let baseY: number = this.getDisplayTop() + remoteY * scaleY;
    let centerX: number = this.componentWidth / 2;
    let centerY: number = this.componentHeight / 2;
    return {
      x: centerX + (baseX - centerX) * this.zoomScale + this.offsetX,
      y: centerY + (baseY - centerY) * this.zoomScale + this.offsetY
    };
  }

  visualPointToRemote(visualX: number, visualY: number): RemotePoint {
    let displayWidth: number = Math.max(1, this.getDisplayWidth());
    let displayHeight: number = Math.max(1, this.getDisplayHeight());
    let centerX: number = this.componentWidth / 2;
    let centerY: number = this.componentHeight / 2;
    let baseX: number = centerX + (visualX - centerX - this.offsetX) / Math.max(0.01, this.zoomScale);
    let baseY: number = centerY + (visualY - centerY - this.offsetY) / Math.max(0.01, this.zoomScale);
    let remoteX: number = (baseX - this.getDisplayLeft()) * this.remoteWidth / displayWidth;
    let remoteY: number = (baseY - this.getDisplayTop()) * this.remoteHeight / displayHeight;
    return {
      x: Math.max(0, Math.min(this.remoteWidth - 1, remoteX)),
      y: Math.max(0, Math.min(this.remoteHeight - 1, remoteY))
    };
  }

  scheduleEdgeAutoPan(): void {
    if (this.edgePanTimer !== -1) {
      return;
    }
    this.edgePanTimer = setTimeout(() => {
      this.edgePanTimer = -1;
      this.runEdgeAutoPanFrame();
    }, EDGE_AUTO_PAN_FRAME_MS);
  }

  runEdgeAutoPanFrame(): void {
    if (!this.edgeAutoPanEnabled || this.inputMode !== INPUT_MODE_MOUSE || !this.canPanViewport() ||
      this.isPanMode || this.connectionStatus !== ConnectionStatus.CONNECTED || this.isRemoteKeyboardBlockingPointer() ||
      (this.edgePanFromTouch && !this.edgePanTouchActive) ||
      (this.edgePanVectorX === 0 && this.edgePanVectorY === 0)) {
      this.stopEdgeAutoPan();
      return;
    }

    let now: number = Date.now();
    let dwellMs: number = this.edgePanFromTouch ? EDGE_AUTO_PAN_TOUCH_DWELL_MS : EDGE_AUTO_PAN_MOUSE_DWELL_MS;
    if (now - this.edgePanEnteredAt < dwellMs) {
      this.scheduleEdgeAutoPan();
      return;
    }
    if (!this.edgePanMoving) {
      this.edgePanMoving = true;
      this.edgePanLastTickAt = now;
      RustDeskNapi.appendDiagnosticLog('input',
        `edge_auto_pan_started x=${this.edgePanVectorX.toFixed(2)} y=${this.edgePanVectorY.toFixed(2)} ` +
        `zoom=${this.zoomScale.toFixed(2)} dwell=${dwellMs}`);
    }

    let elapsedSeconds: number = Math.max(0.008,
      Math.min(0.05, (now - this.edgePanLastTickAt) / 1000));
    this.edgePanLastTickAt = now;
    let speedX: number = this.edgePanSpeed(this.edgePanVectorX);
    let speedY: number = this.edgePanSpeed(this.edgePanVectorY);
    let nextOffsetX: number = this.clampHorizontalOffset(
      this.offsetX - Math.sign(this.edgePanVectorX) * speedX * elapsedSeconds, this.zoomScale);
    let nextOffsetY: number = this.clampVerticalOffset(
      this.offsetY - Math.sign(this.edgePanVectorY) * speedY * elapsedSeconds, this.zoomScale);
    let moved: boolean = Math.abs(nextOffsetX - this.offsetX) > 0.01 ||
      Math.abs(nextOffsetY - this.offsetY) > 0.01;
    this.offsetX = nextOffsetX;
    this.offsetY = nextOffsetY;
    if (!moved) {
      this.stopEdgeAutoPan();
      return;
    }

    // Keep the remote cursor under the stationary local edge pointer while
    // the viewport moves beneath it. This prevents cursor/view divergence.
    let remotePoint: RemotePoint = this.visualPointToRemote(
      this.edgePanTargetVisualX, this.edgePanTargetVisualY);
    this.lastAbsX = remotePoint.x;
    this.lastAbsY = remotePoint.y;
    this.remoteCursorAbsX = remotePoint.x;
    this.remoteCursorAbsY = remotePoint.y;
    this.pointerInitialized = true;
    this.markLocalPointerInput();
    this.updateCursorOverlayFromPosition(remotePoint.x, remotePoint.y);
    if (now - this.lastMoveSentAt >= EDGE_AUTO_PAN_FRAME_MS) {
      this.lastMoveSentAt = now;
      const result: number | undefined = ConnectionService.sendMouseEvent(remotePoint.x, remotePoint.y, 0);
      if (!this.showVirtualMouse && !this.relativeMouseEnabled) {
        this.pointerDelivery?.noteMove(remotePoint.x, remotePoint.y, result);
      }
    }
    this.scheduleEdgeAutoPan();
  }

  edgePanSpeed(vector: number): number {
    let strength: number = Math.min(1, Math.abs(vector));
    if (strength <= 0) {
      return 0;
    }
    return EDGE_AUTO_PAN_MIN_SPEED +
      (EDGE_AUTO_PAN_MAX_SPEED - EDGE_AUTO_PAN_MIN_SPEED) * strength * strength;
  }

  stopEdgeAutoPan(): void {
    if (this.edgePanTimer !== -1) {
      clearTimeout(this.edgePanTimer);
      this.edgePanTimer = -1;
    }
    if (this.edgePanMoving) {
      RustDeskNapi.appendDiagnosticLog('input', 'edge_auto_pan_stopped');
    }
    this.edgePanEnteredAt = 0;
    this.edgePanLastTickAt = 0;
    this.edgePanVectorX = 0;
    this.edgePanVectorY = 0;
    this.edgePanTargetVisualX = 0;
    this.edgePanTargetVisualY = 0;
    this.edgePanFromTouch = false;
    this.edgePanMoving = false;
  }

  canPanViewport(): boolean {
    return this.getHorizontalPanLimit(this.zoomScale) > 0.5 ||
      this.getVerticalPanLimit(this.zoomScale) > 0.5 ||
      (this.showKeyboardPanel && this.getKeyboardAvoidance().hiddenHeight > 0.5);
  }

  setPanMode(enabled: boolean): void {
    this.cancelActiveTouchGesture();
    if (enabled) {
      this.stopEdgeAutoPan();
    }
    this.isPanMode = enabled;
    if (enabled && this.inputMode === INPUT_MODE_MOUSE) {
      this.ensurePointerInitialized();
      if (this.hasAuthoritativeRemoteCursor) {
        this.updateCursorOverlayFromPosition(this.remoteCursorAbsX, this.remoteCursorAbsY);
      } else {
        this.updateCursorOverlayFromRemote();
      }
    }
    this.updateSystemPointerVisibility();
  }

  handleViewportPan(event: TouchEvent): void {
    if (event.type === TouchType.Up) {
      if (!this.viewportPanActive) return; // A duplicate Up must not consume the first tap.
      const tap = this.viewportPanTap;
      const finger = tap ? (event.changedTouches.find((point: TouchObject) => point.id === tap.id) ??
        event.touches.find((point: TouchObject) => point.id === tap.id)) : undefined;
      this.finishViewportPan();
      if (tap && finger && this.canTapDuringViewportPan() &&
        Date.now() - tap.time <= VIEWPORT_PAN_TAP_MAX_MS) {
        const touch = this.touchGesturePoint(finger);
        if (Math.hypot(touch.x - tap.x, touch.y - tap.y) < TOUCH_TAP_SLOP &&
          Number.isFinite(finger.x) && Number.isFinite(finger.y) && finger.x >= 0 && finger.y >= 0 &&
          finger.x < this.getDisplayWidth() && finger.y < this.getDisplayHeight()) {
          this.beginLocalPointerGesture();
          this.requestRemoteInputFocus();
          const remote = this.updatePointerFromLocal(finger.x, finger.y);
          this.dispatchDirectTap(tap, touch.x, touch.y, remote.x, remote.y);
          this.endLocalPointerGesture();
          return;
        }
      }
      this.directTapAnchor = undefined;
      return;
    }
    if (event.touches.length <= 0) {
      this.directTapAnchor = undefined;
      this.finishViewportPan();
      return;
    }
    const touch = this.touchGesturePoint(event.touches[0]);
    if (event.type === TouchType.Down) {
      this.clearLongPressTimer();
      this.clearTapTimer();
      this.sendLeftUp(this.lastAbsX, this.lastAbsY);
      this.keepRemoteKeyboardForPointer();
      this.viewportPanActive = true;
      this.discardViewportPanFrame();
      this.viewportPanLastX = touch.x;
      this.viewportPanLastY = touch.y;
      this.viewportPanTap = this.canTapDuringViewportPan() ?
        { id: event.touches[0].id, x: touch.x, y: touch.y, time: Date.now() } : undefined;
      RustDeskNapi.appendDiagnosticLog('gesture',
        `viewport_pan_begin zoom=${this.zoomScale.toFixed(2)} gain=${VIEWPORT_PAN_SPEED} distance_space=window_vp`);
      return;
    }
    if (event.type === TouchType.Move && this.viewportPanActive) {
      if (this.viewportPanTap) {
        if (event.touches[0].id !== this.viewportPanTap.id) {
          this.directTapAnchor = undefined;
          this.finishViewportPan();
          return;
        }
        if (Math.hypot(touch.x - this.viewportPanTap.x, touch.y - this.viewportPanTap.y) < TOUCH_TAP_SLOP) return;
        // Once a stroke pans the canvas, it can never become a click on Up.
        // The first pan frame uses all the motion since Down.
        this.directTapAnchor = undefined;
        this.pointerDelivery?.noteDirectTap('swipe');
        this.viewportPanTap = undefined;
      }
      let deltaX: number = (touch.x - this.viewportPanLastX) * VIEWPORT_PAN_SPEED;
      let deltaY: number = (touch.y - this.viewportPanLastY) * VIEWPORT_PAN_SPEED;
      this.viewportPanLastX = touch.x;
      this.viewportPanLastY = touch.y;
      this.queueViewportPanFrame(deltaX, deltaY);
      return;
    }
    if (event.type === TouchType.Cancel) {
      this.directTapAnchor = undefined;
      this.finishViewportPan();
    }
  }

  canTapDuringViewportPan(): boolean {
    return this.isPanMode && this.inputMode === INPUT_MODE_TOUCH && !this.showVirtualMouse &&
      !this.relativeMouseEnabled && this.remotePageVisible && this.connectionStatus === ConnectionStatus.CONNECTED &&
      this.remoteWidth > 0 && this.remoteHeight > 0;
  }

  finishViewportPan(): void {
    const wasActive: boolean = this.viewportPanActive;
    this.flushViewportPanFrame();
    this.viewportPanActive = false;
    this.viewportPanTap = undefined;
    this.viewportPanLastX = 0;
    this.viewportPanLastY = 0;
    this.clampViewportOffset();
    if (wasActive && this.showVirtualMouse && this.isHandheldDevice()) {
      this.syncVirtualMouseToCurrentPointer();
    }
    if (wasActive && this.showKeyboardPanel) this.traceRemoteKeyboardState('manual_pan_finished');
  }

  discardViewportPanFrame(): void {
    this.viewportPanFrameGeneration += 1;
    this.viewportPanFramePending = false;
  }

  flushViewportPanFrame(): void {
    if (!this.viewportPanFramePending) return;
    this.offsetX = this.clampHorizontalOffset(this.viewportPanTargetX, this.zoomScale);
    if (this.viewportPanUsesKeyboardShift) {
      this.keyboardManualShiftY = this.viewportPanTargetY;
      this.keyboardManualPan = true;
    } else {
      this.offsetY = this.clampVerticalOffset(this.viewportPanTargetY, this.zoomScale);
    }
    this.discardViewportPanFrame();
    this.syncVirtualMouseToCurrentPointer();
  }

  queueViewportPanFrame(deltaX: number, deltaY: number): void {
    const avoidance = this.showKeyboardPanel ? this.getKeyboardAvoidance() : undefined;
    const keyboardPan: boolean = avoidance !== undefined && avoidance.hiddenHeight > 0.5;
    if (this.viewportPanFramePending && keyboardPan !== this.viewportPanUsesKeyboardShift) this.flushViewportPanFrame();
    this.viewportPanUsesKeyboardShift = keyboardPan;
    this.viewportPanTargetX = this.clampHorizontalOffset(
      (this.viewportPanFramePending ? this.viewportPanTargetX : this.offsetX) + deltaX, this.zoomScale);
    this.viewportPanTargetY = keyboardPan && avoidance ? Math.max(-avoidance.maxManualLift, Math.min(0,
      (this.viewportPanFramePending ? this.viewportPanTargetY : avoidance.shiftY) + deltaY)) :
      this.clampVerticalOffset((this.viewportPanFramePending ? this.viewportPanTargetY : this.offsetY) + deltaY, this.zoomScale);
    if (this.viewportPanFramePending) return;
    this.viewportPanFramePending = true;
    const generation: number = this.viewportPanFrameGeneration;
    this.getUIContext().postFrameCallback(new ViewportFrameCallback(() => {
      if (generation === this.viewportPanFrameGeneration) this.flushViewportPanFrame();
    }));
  }

  applyPinchTransform(localX: number, localY: number, nextScale: number, deltaX: number, deltaY: number): void {
    let anchorX: number = this.getDisplayLeft() + localX;
    let anchorY: number = this.getDisplayTop() + localY;
    let centerX: number = this.componentWidth / 2;
    let centerY: number = this.componentHeight / 2;
    let nextOffsetX: number = this.offsetX + deltaX + (anchorX - centerX) * (this.zoomScale - nextScale);
    let nextOffsetY: number = this.offsetY + deltaY + (anchorY - centerY) * (this.zoomScale - nextScale);
    this.zoomScale = nextScale;
    this.offsetX = this.clampHorizontalOffset(nextOffsetX, nextScale);
    this.offsetY = this.clampVerticalOffset(nextOffsetY, nextScale);
    if (!this.canPanViewport() && this.isPanMode) {
      this.isPanMode = false;
      this.viewportPanActive = false;
      this.updateSystemPointerVisibility();
    }
    if (!this.canPanViewport()) {
      this.stopEdgeAutoPan();
    }
    this.syncVirtualMouseToCurrentPointer();
  }

  adjustZoom(delta: number): void {
    if (this.pipSurfaceOwned || !Number.isFinite(delta) || delta === 0) return;
    if (this.isPcDevice()) {
      this.setDesktopCustomPercent(nextZoomPercent(this.getDesktopDisplayedPercent(), delta, 25, 300));
      return;
    }
    const nextScale: number = nextZoomPercent(this.zoomScale * 100, delta, 50, 500) / 100;
    this.applyZoomAt(this.componentWidth / 2, this.componentHeight / 2, nextScale);
    this.rememberedHandheldZoomScale = nextScale;
    this.peerPreferences?.set('handheld-zoom', nextScale.toString());
  }

  resetZoomTo100(): void {
    if (this.pipSurfaceOwned) return;
    this.cancelActiveTouchGesture();
    if (this.isPcDevice()) {
      // PC 100% remains one remote pixel per local physical pixel.
      this.selectDesktopViewMode('original');
    } else {
      // Mobile 100% is the initial fit-sized canvas, independent of PC density.
      this.zoomScale = 1;
      this.offsetX = 0;
      this.offsetY = 0;
      this.pinchStartScale = 1;
      this.relativePointerSampleValid = false;
      this.setPanMode(false);
      this.syncVirtualMouseToCurrentPointer();
      this.rememberedHandheldZoomScale = 1;
      this.peerPreferences?.set('handheld-zoom', '1');
    }
    RustDeskNapi.appendDiagnosticLog('viewport-zoom', 'action=reset_100 centered=1');
  }

  applyZoomAt(localX: number, localY: number, nextScale: number): void {
    if (nextScale === this.zoomScale) {
      return;
    }
    this.stopEdgeAutoPan();
    let anchorX: number = this.getDisplayLeft() + localX;
    let anchorY: number = this.getDisplayTop() + localY;
    let centerX: number = this.componentWidth / 2;
    let centerY: number = this.componentHeight / 2;
    this.offsetX += (anchorX - centerX) * (this.zoomScale - nextScale);
    this.offsetY += (anchorY - centerY) * (this.zoomScale - nextScale);
    this.zoomScale = nextScale;
    this.clampViewportOffset();
    this.syncVirtualMouseToCurrentPointer();
    if (!this.canPanViewport() && this.isPanMode) {
      this.setPanMode(false);
    }
  }

  clampViewportOffset(): void {
    this.offsetX = this.clampHorizontalOffset(this.offsetX, this.zoomScale);
    this.offsetY = this.clampVerticalOffset(this.offsetY, this.zoomScale);
  }

  getHorizontalPanLimit(scale: number): number {
    return this.getPanLimit(this.getDisplayWidth(), this.componentWidth, scale);
  }

  getVerticalPanLimit(scale: number): number {
    return this.getPanLimit(this.getDisplayHeight(), this.componentHeight, scale);
  }

  getPanLimit(displaySize: number, viewportSize: number, scale: number): number {
    if (displaySize <= 0 || viewportSize <= 0 || scale <= 0) {
      return 0;
    }
    return Math.max(0, (displaySize * scale - viewportSize) / 2);
  }

  clampHorizontalOffset(value: number, scale: number): number {
    return this.clampOffsetToLimit(value, this.getHorizontalPanLimit(scale));
  }

  clampVerticalOffset(value: number, scale: number): number {
    return this.clampOffsetToLimit(value, this.getVerticalPanLimit(scale));
  }

  clampOffsetToLimit(value: number, limit: number): number {
    if (limit <= 0) {
      return 0;
    }
    return Math.max(-limit, Math.min(limit, value));
  }

  allowWaylandText(onAllowed?: () => void): boolean {
    if ((RustDeskNapi.getInputCapabilities() & 4) === 0 || this.waylandTextAllowed) return true;
    if (!this.waylandPromptOpen) {
      this.waylandPromptOpen = true;
      RustDeskNapi.appendDiagnosticLog('input-wayland', 'text_permission_prompt scope=session');
      const epoch = this.waylandPermissionEpoch;
      AlertDialog.show({ title: translate('允许 Wayland 文本输入？', this.uiLanguage),
        message: translate('远端为 Wayland 桌面。软键盘和文本粘贴可能借助远端剪贴板，可能覆盖其内容。允许仅对本次连接生效，物理键盘不受影响。', this.uiLanguage),
        primaryButton: { value: translate('暂不允许', this.uiLanguage), action: () => { this.waylandPromptOpen = false;
          RustDeskNapi.appendDiagnosticLog('input-wayland', 'text_permission_denied scope=session'); } },
        secondaryButton: { value: translate('本次允许', this.uiLanguage), action: () => {
          this.waylandPromptOpen = false;
          if (!this.remotePageVisible || this.connectionStatus !== ConnectionStatus.CONNECTED || epoch !== this.waylandPermissionEpoch) return;
          this.waylandTextAllowed = true;
          RustDeskNapi.appendDiagnosticLog('input-wayland', 'text_permission_granted scope=session');
          if (onAllowed) onAllowed();
        } }, cancel: () => { this.waylandPromptOpen = false;
          RustDeskNapi.appendDiagnosticLog('input-wayland', 'text_permission_cancelled scope=session'); } });
    }
    return false;
  }

  sendKeyboardText(text: string, editId: number = 0): number {
    if (text.length <= 0) return 0;
    // A text newline is not a physical Enter. Different RustDesk hosts inject
    // text differently, so an unverified multiline sequence must be staged.
    if (text.includes('\n') || text.includes('\r')) return -2;
    if (!this.allowWaylandText()) return -1;
    return this.sendKeyboardTextSegment(text, editId);
  }

  sendKeyboardTextSegment(text: string, editId: number = 0): number {
    if (text.length === 1) {
      const modifierMask: number = this.getVirtualModifierMask();
      const keyCode: number = this.getPrintableShortcutKeyCode(text);
      if (modifierMask !== 0 && keyCode > 0) {
        const result: number = ConnectionService.sendPrintableShortcutKey(keyCode, modifierMask);
        RustDeskNapi.appendDiagnosticLog('input-shortcut',
          `soft_key key=redacted modifiers=${modifierMask} ime_edit=${editId}`);
        return result;
      }
    }
    if (this.softKeyboardMap) {
      // The foldable/tablet deck has no IME edit ID. Give each tap its own batch.
      return ConnectionService.sendImeEdit(editId > 0 ? editId : ++this.keyboardEditId, 0, text, true);
    }
    return editId > 0 ? ConnectionService.sendImeEdit(editId, 0, text) : ConnectionService.sendText(text);
  }

  orientationModeLabel(): string {
    if (this.remoteOrientationMode === RemoteOrientationMode.PORTRAIT) return '固定竖屏';
    if (this.remoteOrientationMode === RemoteOrientationMode.LANDSCAPE) return '固定横屏';
    if (this.remoteOrientationMode === RemoteOrientationMode.AUTO) return '自动旋转';
    return this.remoteExternalDisplay ? '自动适配' : '跟随系统';
  }

  syncOrientationMenuViewport(): void {
    AppStorage.setOrCreate('remoteOrientationDialogWidth', this.pageWidth > 0 ? this.pageWidth : 360);
    AppStorage.setOrCreate('remoteOrientationDialogHeight', this.pageHeight > 0 ? this.pageHeight : 640);
  }

  finishOrientationMenu(): void {
    if (this.showOrientationDialog) {
      try { RustDeskNapi.takeNativeInputEvents(); } catch (_error) {}
      ConnectionService.releaseModifiers();
    }
    this.showOrientationDialog = false;
    this.orientationMenuDisplayId = -1;
    this.orientationMenuPeer = undefined;
  }

  closeOrientationMenu(): void {
    if (this.controlMenu === 'orientation') this.setControlMenu('');
    this.finishOrientationMenu();
  }

  showOrientationMenu(): void {
    if (!this.remotePageVisible || this.connectionStatus !== ConnectionStatus.CONNECTED || this.showOrientationDialog) return;
    this.releaseHeldMouseButtons('orientation_picker'); this.stopEdgeAutoPan();
    this.releaseRemoteNavigationKeys('orientation_picker'); this.releaseVirtualModifiers();
    ConnectionService.releaseModifiers();
    if (this.showKeyboardPanel) this.closeRemoteKeyboard();
    this.orientationMenuDisplayId = this.remoteProjectionDisplayId;
    this.orientationMenuPeer = this.peerPreferences;
    this.orientationMenuError = '';
    this.showOrientationDialog = true;
    this.setControlMenu('orientation');
  }

  applyGlassOrientationAction(action: string): void {
    // Capture both the session and display target before opening: a late tap
    // must never rotate a different remote session/projected screen.
    if (!this.remotePageVisible || !this.showOrientationDialog || this.controlMenu !== 'orientation' ||
      this.connectionStatus !== ConnectionStatus.CONNECTED || this.orientationMenuPeer !== this.peerPreferences ||
      this.orientationMenuDisplayId !== this.remoteProjectionDisplayId) return;
    let accepted = false;
    if (action === 'follow-system' && !this.remoteExternalDisplay) {
      accepted = RemoteDisplayPolicy.setFollowSystemRotation(!this.remoteFollowSystemRotation, this.orientationMenuDisplayId);
    } else if (action.startsWith('orientation-') && (!this.remoteFollowSystemRotation || this.remoteExternalDisplay)) {
      const name = action.substring(12);
      const mode = name === 'portrait' ? RemoteOrientationMode.PORTRAIT : name === 'landscape' ?
        RemoteOrientationMode.LANDSCAPE : name === 'auto' ? (this.remoteExternalDisplay ? RemoteOrientationMode.SYSTEM :
        RemoteOrientationMode.AUTO) : undefined;
      if (mode !== undefined) accepted = RemoteDisplayPolicy.setOrientationMode(mode, this.orientationMenuDisplayId);
    } else return;
    this.orientationMenuError = accepted ? '' : '切换屏幕方向失败或显示屏已改变，请重试';
  }

  toggleRemoteKeyboard(): void {
    if (this.pipSurfaceOwned) return;
    if (this.showKeyboardPanel) {
      this.closeRemoteKeyboard();
    } else {
      this.openRemoteKeyboard();
    }
  }

  startRemoteKeyboardTracking(): void {
    this.stopRemoteKeyboardTracking();
    try {
      // Bind to this UI's window, including an independently projected page.
      const name = this.getUIContext().getWindowName();
      const target = name ? window.findWindow(name) : RemoteDisplayPolicy.getMainWindow();
      if (!target) return;
      const listener = (height: number): void => {
        if (this.remotePageVisible && this.remoteKeyboardWindow === target) {
          this.handleRemoteKeyboardHeightChange(height);
        }
      };
      target.on('keyboardHeightChange', listener);
      this.remoteKeyboardWindow = target;
      this.remoteKeyboardHeightListener = listener;
      if (this.isHandheldDevice()) {
        const onFocusChange = (event: window.WindowEventType): void => {
          if (this.remoteKeyboardWindow !== target) return;
          if (event === window.WindowEventType.WINDOW_ACTIVE) this.virtualMouseWindowInactive = false;
          if (event === window.WindowEventType.WINDOW_INACTIVE || event === window.WindowEventType.WINDOW_HIDDEN ||
            event === window.WindowEventType.WINDOW_DESTROYED) {
            this.virtualMouseWindowInactive = true;
            if (this.foldHoverTop > 0) this.releaseFoldHoverInputs();
            this.releaseVirtualMouseButtons();
          }
        };
        try {
          target.on('windowEvent', onFocusChange);
          this.virtualMouseWindowListener = onFocusChange;
        } catch (_e) {
          RustDeskNapi.appendDiagnosticLog('input', 'virtual_mouse_focus_listener_unavailable');
        }
      }
      try {
        const area = target.getWindowAvoidArea(window.AvoidAreaType.TYPE_KEYBOARD);
        this.handleRemoteKeyboardHeightChange(area.bottomRect.height);
      } catch (_e) {
        // Editing callbacks are the fallback when visibility cannot be queried.
      }
    } catch (error) {
      const code: number = (error as BusinessError).code ?? -1;
      RustDeskNapi.appendDiagnosticLog('input-keyboard', `visibility_listener_unavailable code=${code}`);
    }
  }

  stopRemoteKeyboardTracking(): void {
    this.cancelRemoteKeyboardClose();
    this.cancelRemoteKeyboardRefocus();
    this.remoteKeyboardPointerHandoffUntil = 0;
    const target = this.remoteKeyboardWindow;
    const listener = this.remoteKeyboardHeightListener;
    if (target && this.virtualMouseWindowListener) {
      try { target.off('windowEvent', this.virtualMouseWindowListener); } catch (_e) {}
    }
    this.virtualMouseWindowListener = undefined;
    this.virtualMouseWindowInactive = false;
    this.remoteKeyboardWindow = undefined;
    this.remoteKeyboardHeightListener = undefined;
    if (target && listener) {
      try { target.off('keyboardHeightChange', listener); } catch (_e) {}
    }
    this.remoteKeyboardVisibilityKnown = false;
    this.remoteKeyboardVisible = false;
    this.controlMenuKeyboardInset = 0;
  }

  handleRemoteKeyboardHeightChange(height: number): void {
    if (!this.remotePageVisible || !Number.isFinite(height) || height < 0) return;
    const previousInset: number = this.controlMenuKeyboardInset;
    try {
      this.controlMenuKeyboardInset = height > 0 ? this.getUIContext().px2vp(height) : 0;
    } catch (_e) {
      this.controlMenuKeyboardInset = 0; // Root area resizing remains the fallback.
    }
    const wasVisible: boolean = this.remoteKeyboardVisible;
    const wasKnown: boolean = this.remoteKeyboardVisibilityKnown;
    this.remoteKeyboardVisibilityKnown = true;
    this.remoteKeyboardVisible = height > 0;
    if (this.remoteSplitInputMode === 'manual' && Math.abs(previousInset - this.controlMenuKeyboardInset) > 0.5) {
      this.refreshFoldHoverLayout();
    }
    if (this.remoteKeyboardVisible) {
      this.cancelRemoteKeyboardClose();
      this.stopEdgeAutoPan();
    }
    if (!wasKnown || wasVisible !== this.remoteKeyboardVisible || Math.abs(previousInset - this.controlMenuKeyboardInset) > 0.5) {
      this.traceRemoteKeyboardState('height_changed');
    }
    // A zero-height seed or a hardware keyboard must not cancel a new request.
    // Only a real visible -> hidden transition ends the input capture session.
    if (wasKnown && wasVisible && !this.remoteKeyboardVisible && this.showKeyboardPanel) {
      this.scheduleRemoteKeyboardClose();
    }
  }

  handleRemoteKeyboardEditingChange(editing: boolean): void {
    if (!this.remotePageVisible) return;
    const wasEditing: boolean = this.remoteKeyboardEditing;
    this.remoteKeyboardEditing = editing && this.showKeyboardPanel;
    if (this.remoteKeyboardEditing) this.cancelRemoteKeyboardClose();
    if (!this.remoteKeyboardVisibilityKnown) this.remoteKeyboardVisible = this.remoteKeyboardEditing;
    if (wasEditing !== this.remoteKeyboardEditing) this.traceRemoteKeyboardState('editing_changed');
    if (wasEditing && !editing && this.showKeyboardPanel) {
      this.scheduleRemoteKeyboardClose();
    }
  }

  cancelRemoteKeyboardClose(): void {
    if (this.remoteKeyboardCloseTimer !== -1) {
      clearTimeout(this.remoteKeyboardCloseTimer);
      this.remoteKeyboardCloseTimer = -1;
    }
  }

  scheduleRemoteKeyboardClose(): void {
    this.cancelRemoteKeyboardClose();
    const generation: number = this.remoteKeyboardFocusGeneration;
    // A remote click must not end continuous input. Recover only an explicitly
    // opened capture and only during the bounded pointer handoff, never on keys.
    this.remoteKeyboardCloseTimer = setTimeout(() => {
      this.remoteKeyboardCloseTimer = -1;
      if (generation !== this.remoteKeyboardFocusGeneration || !this.remotePageVisible ||
        !this.showKeyboardPanel || this.isRemoteKeyboardBlockingPointer()) return;
      if (this.canKeepRemoteKeyboardForPointer() && Date.now() < this.remoteKeyboardPointerHandoffUntil) {
        this.refocusRemoteKeyboard();
        return;
      }
      this.closeRemoteKeyboard();
    }, 120);
  }

  canKeepRemoteKeyboardForPointer(): boolean {
    return this.showKeyboardPanel && this.remotePageVisible && this.connectionStatus === ConnectionStatus.CONNECTED &&
      !this.showCommunicationPanel && !this.showRemoteFileBrowser && !this.showToolbarOrderEditor &&
      !this.showGestureHelp && !this.showMobileActions;
  }

  keepRemoteKeyboardForPointer(): void {
    if (!this.canKeepRemoteKeyboardForPointer()) return;
    this.remoteKeyboardPointerHandoffUntil = Date.now() + 300;
    this.cancelRemoteKeyboardClose();
    if (!this.remoteKeyboardEditing) this.refocusRemoteKeyboard();
  }

  cancelRemoteKeyboardRefocus(): void {
    if (this.remoteKeyboardRefocusTimer !== -1) {
      clearTimeout(this.remoteKeyboardRefocusTimer);
      this.remoteKeyboardRefocusTimer = -1;
    }
  }

  isRemoteKeyboardBlockingPointer(): boolean {
    // Input capture being mounted is not proof that the system keyboard is up.
    // Lost editing focus also releases the guard, even if the window's hide
    // notification is delayed or missing. A toolbar refocus will restore it.
    return this.showKeyboardPanel && this.remoteKeyboardEditing &&
      (!this.remoteKeyboardVisibilityKnown || this.remoteKeyboardVisible);
  }

  traceRemoteKeyboardState(reason: string): void {
    const avoidance = this.getKeyboardAvoidance();
    const anchorAge: number = this.keyboardInputAnchor ? Math.max(0, Date.now() - this.keyboardInputAnchor.time) : -1;
    RustDeskNapi.appendDiagnosticLog('input-keyboard',
      `state reason=${reason} capture=${this.showKeyboardPanel} visible=${this.remoteKeyboardVisible} ` +
      `editing=${this.remoteKeyboardEditing} visibility_known=${this.remoteKeyboardVisibilityKnown} ` +
      `continuous=${this.showKeyboardPanel} pointer_handoff=${Date.now() < this.remoteKeyboardPointerHandoffUntil} ` +
      `follow_reason=${this.touchMouseFollowBlockReason()} zoom=${this.zoomScale.toFixed(2)} ` +
      `pan_x=${Math.round(this.offsetX)} pan_y=${Math.round(this.offsetY)} ` +
      `canvas_h=${Math.round(this.keyboardViewportHeight)} visible_h=${Math.round(this.qualityViewportHeight)} ` +
      `ime_inset=${Math.round(this.controlMenuKeyboardInset)} clipped_h=${Math.round(this.getKeyboardViewportMaxHeight())} ` +
      `shortcuts_collapsed=${this.keyboardToolsCollapsed} ` +
      `ime_shift_y=${Math.round(avoidance.shiftY)} input_anchor=${this.keyboardFocusAvailable} ` +
      `anchor_source=${avoidance.source} avoid_reason=${avoidance.reason} anchor_age_ms=${anchorAge} ` +
      `anchor_visual_y=${Math.round(avoidance.focusY)} hidden_h=${Math.round(avoidance.hiddenHeight)} ` +
      `avoid_visible_h=${Math.round(avoidance.visibleHeight)} display=${this.currentDisplay} ` +
      `remote_size=${this.remoteWidth}x${this.remoteHeight} manual_pan=${this.keyboardManualPan}`);
  }

  openRemoteKeyboard(): void {
    if (this.pendingKeyboardText.length > 0) {
      this.showPendingKeyboardTextDialog();
      return;
    }
    if (!this.allowWaylandText(() => { this.openRemoteKeyboard(); })) return;
    if (this.connectionStatus !== ConnectionStatus.CONNECTED) {
      return;
    }
    if (this.showKeyboardPanel) {
      // Reopening an active capture must not erase a composing IME or
      // invalidate the callbacks belonging to the mounted text field.
      this.refocusRemoteKeyboard();
      return;
    }
    if (!this.remoteKeyboardWindow) this.startRemoteKeyboardTracking();
    if (this.foldHoverTop > 0) {
      this.releaseFoldPadPointer();
      this.setFoldHoverPadOpen(false);
    }
    this.releaseRemoteNavigationKeys('keyboard_open');
    if (this.clipboardShortcutActive) this.cancelClipboardShortcut();
    this.cancelRemoteKeyboardClose();
    this.cancelRemoteKeyboardRefocus();
    this.remoteKeyboardPointerHandoffUntil = 0;
    if (!this.showKeyboardPanel) {
      // A touchpad tap can still be waiting for its double-click timeout.
      this.flushPendingTap();
      this.snapshotRemoteKeyboardViewport();
    }
    this.resetKeyboardCaptureBuffer();
    this.applyKeyboardResizeMode();
    const generation: number = ++this.remoteKeyboardFocusGeneration;
    this.showKeyboardPanel = true;
    this.traceRemoteKeyboardState('open');
    setTimeout(() => {
      if (generation !== this.remoteKeyboardFocusGeneration || !this.remotePageVisible ||
        !this.showKeyboardPanel || this.connectionStatus !== ConnectionStatus.CONNECTED) return;
      try {
        this.getUIContext()?.getFocusController().requestFocus('remoteKeyboardCapture');
      } catch (_e) {
      }
    }, 80);
  }

  closeRemoteKeyboard(): void {
    const generation: number = ++this.remoteKeyboardFocusGeneration;
    const wasOpen: boolean = this.showKeyboardPanel;
    this.cancelRemoteKeyboardClose();
    this.cancelRemoteKeyboardRefocus();
    this.remoteKeyboardPointerHandoffUntil = 0;
    this.releaseRemoteNavigationKeys('keyboard_close');
    this.releaseVirtualModifiers();
    // Software keyboard visibility is independent of the modifier/F-key panel.
    this.showKeyboardPanel = false;
    this.remoteKeyboardEditing = false;
    if (wasOpen) {
      try { this.remoteKeyboardController?.stopEditing(); } catch (_error) {
        RustDeskNapi.appendDiagnosticLog('input-keyboard', 'stop_editing_failed');
      }
    }
    this.showKeyboardFunctionKeys = false;
    this.showKeyboardMoreKeys = false;
    this.resetKeyboardCaptureBuffer();
    this.restoreKeyboardAvoidMode();
    this.traceRemoteKeyboardState('close');
    setTimeout(() => {
      if (generation !== this.remoteKeyboardFocusGeneration || !this.remotePageVisible || this.showKeyboardPanel ||
        this.connectionStatus !== ConnectionStatus.CONNECTED) return;
      this.requestRemoteInputFocus();
    }, 60);
  }

  applyKeyboardResizeMode(): void {
    if (this.keyboardAvoidModeChanged) {
      return;
    }
    try {
      const uiContext = this.getUIContext();
      this.keyboardAvoidModeBeforePanel = uiContext.getKeyboardAvoidMode();
      uiContext.setKeyboardAvoidMode(this.foldHoverTop > 0 ? KeyboardAvoidMode.NONE : KeyboardAvoidMode.RESIZE);
      this.keyboardAvoidModeChanged = true;
      RustDeskNapi.appendDiagnosticLog('input-shortcut', 'keyboard_avoid_mode=resize');
    } catch (_e) {
      RustDeskNapi.appendDiagnosticLog('input-shortcut', 'keyboard_avoid_mode=resize_failed');
    }
  }

  restoreKeyboardAvoidMode(): void {
    if (this.viewportPanFramePending) this.discardViewportPanFrame();
    this.keyboardManualPan = false;
    this.keyboardManualShiftY = 0;
    this.keyboardViewportHeight = 0;
    this.keyboardLayoutWidth = 0;
    this.keyboardLayoutHeight = 0;
    this.keyboardWindowWidth = 0;
    this.keyboardWindowHeight = 0;
    this.keyboardFocusAvailable = false;
    this.keyboardFocusSource = 'visible_bottom';
    this.keyboardFocusRemoteX = 0;
    this.keyboardFocusRemoteY = 0;
    if (!this.keyboardAvoidModeChanged) {
      return;
    }
    try {
      this.getUIContext().setKeyboardAvoidMode(this.keyboardAvoidModeBeforePanel);
    } catch (_e) {
    }
    this.keyboardAvoidModeChanged = false;
  }

  adaptiveToolbarButtonWidth(baseWidth: number): number {
    return Math.ceil(baseWidth + Math.max(0, this.uiFontScale - 1) * Math.min(baseWidth, 80));
  }

  getRemoteToolbarButtonHeight(): number {
    return Math.ceil(40 + Math.max(0, this.uiFontScale - 1) * 20);
  }

  getSideToolbarHeight(): number {
    return Math.min(338 + Math.max(0, this.uiFontScale - 1) * 120, Math.max(150, this.pageHeight - 16));
  }

  getKeyboardToolbarButtonHeight(): number {
    return Math.ceil(38 + Math.max(0, this.uiFontScale - 1) * 20);
  }

  getRemoteToolbarWidth(): number {
    const available: number = Math.max(1, (this.pageWidth > 0 ? this.pageWidth : 360) - 16);
    const content: number = this.adaptiveToolbarButtonWidth(38) * 5 +
      this.adaptiveToolbarButtonWidth(68) + 92 + (this.isPcDevice() ? 64 : 0);
    return Math.min(content, available);
  }

  getRemoteToolbarHeight(): number {
    return this.getRemoteToolbarButtonHeight() + 22;
  }

  getRemoteToolbarCollapsedSize(): number {
    return FLOATING_LAUNCHER_HEIGHT;
  }

  getRemoteToolbarCurrentWidth(): number {
    const collapsedWidth: number = this.remoteToolbarDockEdge === 'left' || this.remoteToolbarDockEdge === 'right' ?
      16 : FLOATING_LAUNCHER_WIDTH;
    return this.remoteToolbarCollapsed ? Math.min(collapsedWidth, Math.max(1,
      (this.pageWidth > 0 ? this.pageWidth : 360) - 16)) : this.getRemoteToolbarWidth();
  }

  getRemoteToolbarCurrentHeight(): number {
    const docked: boolean = this.remoteToolbarDockEdge === 'left' || this.remoteToolbarDockEdge === 'right';
    return Math.min(this.remoteToolbarCollapsed && !docked ? this.getRemoteToolbarCollapsedSize() :
      this.getRemoteToolbarHeight(),
      Math.max(1, (this.pageHeight > 0 ? this.pageHeight : 640) - 16));
  }

  getRemoteToolbarBaseX(): number {
    const width: number = this.pageWidth > 0 ? this.pageWidth : 360;
    if (this.isHandheldDevice() && this.remoteToolbarCollapsed) {
      return Math.max(8, width - this.getRemoteToolbarCurrentWidth() - 8);
    }
    return Math.max(8, (width - this.getRemoteToolbarCurrentWidth()) / 2);
  }

  getRemoteToolbarBaseY(): number {
    const height: number = this.pageHeight > 0 ? this.pageHeight : 640;
    if (this.isPcDevice()) {
      // Narrow fullscreen windows must not put the toolbar over the separate
      // top-right exit button; borderless windows keep their title controls.
      if ((this.immersiveWindow && !this.isFullScreen) ||
        (this.isFullScreen && this.getRemoteToolbarCurrentWidth() > this.pageWidth - 216)) return 58;
      return 8;
    }
    return Math.max(8, height - this.getRemoteToolbarCurrentHeight() - 18);
  }

  clampRemoteToolbarOffsetX(offset: number): number {
    const width: number = this.pageWidth > 0 ? this.pageWidth : 360;
    const baseX: number = this.getRemoteToolbarBaseX();
    const minOffset: number = 8 - baseX;
    const maxOffset: number = width - this.getRemoteToolbarCurrentWidth() - 8 - baseX;
    return Math.max(minOffset, Math.min(maxOffset, offset));
  }

  clampRemoteToolbarOffsetY(offset: number): number {
    const height: number = this.pageHeight > 0 ? this.pageHeight : 640;
    const baseY: number = this.getRemoteToolbarBaseY();
    const minOffset: number = 8 - baseY;
    const maxOffset: number = height - this.getRemoteToolbarCurrentHeight() - 8 - baseY;
    return Math.max(minOffset, Math.min(maxOffset, offset));
  }

  onRemoteToolbarHandleClick(): void {
    if (!this.remoteToolbarCollapsed || this.remoteToolbarDragging) return;
    if (this.remoteToolbarDockEdge === 'left' || this.remoteToolbarDockEdge === 'right') {
      this.undockRemoteToolbar();
    } else {
      this.setFloatingPanelCollapsed(false, false);
    }
  }

  undockRemoteToolbar(): void {
    if (!this.remoteToolbarCollapsed || this.remoteToolbarDragging ||
      (this.remoteToolbarDockEdge !== 'left' && this.remoteToolbarDockEdge !== 'right')) return;
    const edge: string = this.remoteToolbarDockEdge;
    const visibleX: number = this.getRemoteToolbarDisplayX();
    const visibleY: number = this.getRemoteToolbarDisplayY();
    const oldWidth: number = this.getRemoteToolbarCurrentWidth();
    const oldHeight: number = this.getRemoteToolbarCurrentHeight();
    this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
      this.remoteToolbarDockEdge = '';
      const newWidth: number = this.getRemoteToolbarCurrentWidth();
      const newHeight: number = this.getRemoteToolbarCurrentHeight();
      const anchoredX: number = edge === 'right' ? visibleX + oldWidth - newWidth : visibleX;
      const anchoredY: number = visibleY + (oldHeight - newHeight) / 2;
      this.remoteToolbarOffsetX = this.clampRemoteToolbarOffsetX(anchoredX - this.getRemoteToolbarBaseX());
      this.remoteToolbarOffsetY = this.clampRemoteToolbarOffsetY(anchoredY - this.getRemoteToolbarBaseY());
      this.remoteToolbarPositionX = toolbarAxisFraction(this.getRemoteToolbarBaseX() + this.remoteToolbarOffsetX,
        this.pageWidth, newWidth, this.remoteToolbarPositionX);
      this.remoteToolbarPositionY = toolbarAxisFraction(this.getRemoteToolbarBaseY() + this.remoteToolbarOffsetY,
        this.pageHeight, newHeight, this.remoteToolbarPositionY);
    });
    if (this.remoteToolbarPositionX >= 0 && this.remoteToolbarPositionY >= 0) {
      try {
        this.peerPreferences?.set('remote-toolbar-position-v1',
          JSON.stringify({ x: this.remoteToolbarPositionX, y: this.remoteToolbarPositionY }));
        this.peerPreferences?.flush();
      } catch (_error) {
        // A visual preference cannot interrupt the active remote session.
      }
    }
  }

  beginRemoteToolbarDrag(): void {
    this.cancelPcToolbarAutoCollapse();
    this.remoteToolbarDragOriginalX = this.remoteToolbarPositionX;
    this.remoteToolbarDragOriginalY = this.remoteToolbarPositionY;
    this.remoteToolbarDragOriginalOffsetX = this.remoteToolbarOffsetX;
    this.remoteToolbarDragOriginalOffsetY = this.remoteToolbarOffsetY;
    this.remoteToolbarDragOriginalDock = this.remoteToolbarDockEdge;
    const visibleX: number = this.getRemoteToolbarDisplayX();
    const visibleY: number = this.getRemoteToolbarDisplayY();
    const oldWidth: number = this.getRemoteToolbarCurrentWidth();
    const oldHeight: number = this.getRemoteToolbarCurrentHeight();
    const oldDock: string = this.remoteToolbarDockEdge || '';
    // A drag can also pull the edge tab out directly; cancel restores it.
    this.remoteToolbarDockEdge = '';
    const newWidth: number = this.getRemoteToolbarCurrentWidth();
    const anchoredX: number = this.remoteToolbarCollapsed && oldDock === 'right' ?
      visibleX + oldWidth - newWidth : visibleX;
    const anchoredY: number = this.remoteToolbarCollapsed && oldDock.length > 0 ?
      visibleY + (oldHeight - this.getRemoteToolbarCurrentHeight()) / 2 : visibleY;
    this.remoteToolbarDragging = true;
    this.remoteToolbarDragStartX = this.clampRemoteToolbarOffsetX(anchoredX - this.getRemoteToolbarBaseX());
    this.remoteToolbarDragStartY = this.clampRemoteToolbarOffsetY(anchoredY - this.getRemoteToolbarBaseY());
    this.remoteToolbarOffsetX = this.remoteToolbarDragStartX;
    this.remoteToolbarOffsetY = this.remoteToolbarDragStartY;
    this.remoteToolbarPositionX = toolbarAxisFraction(this.getRemoteToolbarBaseX() + this.remoteToolbarOffsetX,
      this.pageWidth, newWidth, this.remoteToolbarPositionX);
    this.remoteToolbarPositionY = toolbarAxisFraction(this.getRemoteToolbarBaseY() + this.remoteToolbarOffsetY,
      this.pageHeight, this.getRemoteToolbarCurrentHeight(), this.remoteToolbarPositionY);
  }

  updateRemoteToolbarDrag(offsetX: number, offsetY: number): void {
    if (!this.remoteToolbarDragging || !Number.isFinite(offsetX) || !Number.isFinite(offsetY)) return;
    this.remoteToolbarOffsetX = this.clampRemoteToolbarOffsetX(this.remoteToolbarDragStartX + offsetX);
    this.remoteToolbarOffsetY = this.clampRemoteToolbarOffsetY(this.remoteToolbarDragStartY + offsetY);
    this.remoteToolbarPositionX = toolbarAxisFraction(this.getRemoteToolbarBaseX() + this.remoteToolbarOffsetX,
      this.pageWidth, this.getRemoteToolbarCurrentWidth(), this.remoteToolbarPositionX);
    this.remoteToolbarPositionY = toolbarAxisFraction(this.getRemoteToolbarBaseY() + this.remoteToolbarOffsetY,
      this.pageHeight, this.getRemoteToolbarCurrentHeight(), this.remoteToolbarPositionY);
  }

  finishRemoteToolbarDrag(): void {
    if (!this.remoteToolbarDragging) return;
    this.remoteToolbarDragging = false;
    if (this.remoteToolbarCollapsed) {
      const edge: string = toolbarDockEdge(this.getRemoteToolbarX(), this.pageWidth, this.getRemoteToolbarCurrentWidth());
      if (edge.length > 0) {
        const oldY: number = this.getRemoteToolbarDisplayY();
        const oldHeight: number = this.getRemoteToolbarCurrentHeight();
        this.getUIContext().animateTo({ duration: 180, curve: Curve.EaseOut }, () => {
          this.remoteToolbarDockEdge = edge;
          this.remoteToolbarPositionX = edge === 'left' ? 0 : 1;
          this.remoteToolbarPositionY = toolbarAxisFraction(oldY + (oldHeight - this.getRemoteToolbarCurrentHeight()) / 2,
            this.pageHeight, this.getRemoteToolbarCurrentHeight(), this.remoteToolbarPositionY);
        });
      }
    }
    if (this.remoteToolbarPositionX >= 0 && this.remoteToolbarPositionY >= 0) {
      try {
        this.peerPreferences?.set('remote-toolbar-position-v1',
          JSON.stringify({ x: this.remoteToolbarPositionX, y: this.remoteToolbarPositionY }));
        this.peerPreferences?.flush();
      } catch (_error) {
        // A visual preference cannot interrupt the active remote session.
      }
    }
    this.schedulePcToolbarAutoCollapse();
  }

  cancelRemoteToolbarDrag(): void {
    if (!this.remoteToolbarDragging) return;
    this.remoteToolbarDragging = false;
    this.remoteToolbarPositionX = this.remoteToolbarDragOriginalX;
    this.remoteToolbarPositionY = this.remoteToolbarDragOriginalY;
    this.remoteToolbarOffsetX = this.remoteToolbarDragOriginalOffsetX;
    this.remoteToolbarOffsetY = this.remoteToolbarDragOriginalOffsetY;
    this.remoteToolbarDockEdge = this.remoteToolbarDragOriginalDock;
    this.schedulePcToolbarAutoCollapse();
  }

  loadRemoteToolbarPosition(): void {
    this.remoteToolbarPositionX = -1;
    this.remoteToolbarPositionY = -1;
    this.remoteToolbarDockEdge = '';
    this.remoteToolbarOffsetX = 0;
    this.remoteToolbarOffsetY = 0;
    try {
      const position = decodeRemoteToolbarPosition(this.peerPreferences?.get('remote-toolbar-position-v1',
        'remote-toolbar-position-v1') ?? RustDeskNapi.getOption('remote-toolbar-position-v1'));
      if (!position) return;
      this.remoteToolbarPositionX = position.x;
      this.remoteToolbarPositionY = position.y;
    } catch (_error) {
      // Missing or corrupt preferences use the device-specific default.
    }
  }

  loadPeerToolbarState(): void {
    this.remoteToolbarCollapsed = this.peerPreferences?.get('remote-toolbar-collapsed') === '1';
    const keyboard: string = this.peerPreferences?.get('keyboard-tools-collapsed') ?? '';
    this.keyboardToolsCollapsed = keyboard.length > 0 ? keyboard === '1' : true;
    this.keyboardToolsPositionX = -1;
    this.keyboardToolsPositionY = -1;
    this.keyboardToolsOffsetX = 0;
    this.keyboardToolsOffsetY = 0;
    const position = decodeRemoteToolbarPosition(this.peerPreferences?.get('keyboard-toolbar-position-v1') ?? '');
    if (position) {
      this.keyboardToolsPositionX = position.x;
      this.keyboardToolsPositionY = position.y;
    }
  }

  getRemoteToolbarX(): number {
    if (this.remoteToolbarCollapsed && this.remoteToolbarDockEdge === 'left') return 0;
    if (this.remoteToolbarCollapsed && this.remoteToolbarDockEdge === 'right') {
      return Math.max(0, (this.pageWidth > 0 ? this.pageWidth : 360) - this.getRemoteToolbarCurrentWidth());
    }
    if (this.remoteToolbarPositionX >= 0) return toolbarAxisPosition(this.remoteToolbarPositionX,
      this.pageWidth > 0 ? this.pageWidth : 360, this.getRemoteToolbarCurrentWidth());
    return this.getRemoteToolbarBaseX() + this.clampRemoteToolbarOffsetX(this.remoteToolbarOffsetX);
  }

  getRemoteToolbarY(): number {
    if (this.remoteToolbarPositionY >= 0) return toolbarAxisPosition(this.remoteToolbarPositionY,
      this.pageHeight > 0 ? this.pageHeight : 640, this.getRemoteToolbarCurrentHeight());
    return this.getRemoteToolbarBaseY() + this.clampRemoteToolbarOffsetY(this.remoteToolbarOffsetY);
  }

  gamepadFloatingControlsPlan(): FloatingControlPlan {
    const toolbar: FloatingControlRect = { x: this.getRemoteToolbarX(), y: this.getRemoteToolbarY(),
      width: this.getRemoteToolbarCurrentWidth(), height: this.getRemoteToolbarCurrentHeight() };
    const keyboard: FloatingControlRect = { x: this.getKeyboardLauncherBase(true) +
      this.clampKeyboardLauncherOffset(this.keyboardLauncherOffsetX, true),
      y: this.getKeyboardLauncherBase(false) + this.clampKeyboardLauncherOffset(this.keyboardLauncherOffsetY, false),
      width: FLOATING_LAUNCHER_WIDTH, height: FLOATING_LAUNCHER_HEIGHT };
    const original: FloatingControlPlan = { fits: true, toolbar, keyboard };
    // Menus may temporarily hide the gamepad. Keep the floating positions
    // stable while opening one, then restore them when the gamepad is off.
    if (!this.virtualGamepadEnabled || this.fileOnly || this.pipSurfaceOwned || this.showKeyboardPanel ||
      this.gameScreenEditing || !this.gameScreenCoexistFits || this.connectionStatus !== ConnectionStatus.CONNECTED ||
      this.qualityViewportWidth < 240 || this.qualityViewportHeight < 160 || this.pageWidth <= 0 || this.pageHeight <= 0) return original;
    const obstacles: FloatingControlRect[] = virtualGamepadRects(this.qualityViewportWidth, this.qualityViewportHeight)
      .map((rect: VirtualGamepadRect): FloatingControlRect => ({ x: rect.x, y: rect.y, width: rect.size, height: rect.size }));
    if (this.gameModeEnabled && this.gameScreenEnabled) {
      for (const key of this.gameScreenKeys) {
        const size: number = key.renderSize > 0 ? key.renderSize : key.size;
        const x: number = key.renderX >= 0 ? key.renderX : key.x * Math.max(0, this.qualityViewportWidth - key.size);
        const y: number = key.renderY >= 0 ? key.renderY : key.y * Math.max(0, this.qualityViewportHeight - key.size);
        obstacles.push({ x, y, width: size, height: size });
      }
    }
    const hasKeyboard: boolean = this.isHandheldDevice();
    const docked: boolean = this.remoteToolbarCollapsed &&
      (this.remoteToolbarDockEdge === 'left' || this.remoteToolbarDockEdge === 'right');
    const key: string = `${this.pageWidth}:${this.pageHeight}:${hasKeyboard ? 1 : 0}:${docked ? 1 : 0}:` +
      `${toolbar.x}:${toolbar.y}:${toolbar.width}:${toolbar.height}:${keyboard.x}:${keyboard.y}:` +
      obstacles.map((rect: FloatingControlRect): string => `${rect.x},${rect.y},${rect.width},${rect.height}`).join(';');
    if (this.gamepadFloatingPlanCache && this.gamepadFloatingPlanKey === key) return this.gamepadFloatingPlanCache;
    const plan: FloatingControlPlan = avoidGamepadFloatingControls(this.pageWidth, this.pageHeight,
      toolbar, keyboard, hasKeyboard, obstacles, docked);
    this.gamepadFloatingPlanKey = key;
    this.gamepadFloatingPlanCache = plan;
    return plan;
  }

  getRemoteToolbarDisplayX(): number { return this.gamepadFloatingControlsPlan().toolbar.x; }
  getRemoteToolbarDisplayY(): number {
    const proposed = this.gamepadFloatingControlsPlan().toolbar.y;
    return this.foldHoverTop > 0 ? Math.min(proposed, Math.max(0,
      this.foldHoverTop - this.getRemoteToolbarCurrentHeight() - 4)) : proposed;
  }
  getKeyboardLauncherDisplayX(): number { return this.gamepadFloatingControlsPlan().keyboard.x; }
  getKeyboardLauncherDisplayY(): number { return this.gamepadFloatingControlsPlan().keyboard.y; }

  getKeyboardToolsWidth(): number {
    if (this.isHandheldLandscape()) {
      return Math.min((this.pageWidth > 0 ? this.pageWidth : 360) - 16,
        this.adaptiveToolbarButtonWidth(96) + 16);
    }
    const available: number = Math.max(272, (this.pageWidth > 0 ? this.pageWidth : 360) - 12);
    return Math.min(this.isLargeLayout() ? 720 : 520, available);
  }

  keyboardMainButtonWidth(largeWidth: number, compactWidth: number): number {
    return this.isLargeLayout() ? largeWidth : compactWidth;
  }

  getKeyboardToolsHeight(): number {
    if (this.isHandheldLandscape()) {
      return Math.max(150, Math.min(540, (this.pageHeight > 0 ? this.pageHeight : 360) - 16));
    }
    const rowHeight: number = this.getKeyboardToolbarButtonHeight();
    const rows: number = 1 + (this.showKeyboardFunctionKeys ? 1 : 0) + (this.showKeyboardMoreKeys ? 1 : 0);
    return rows * rowHeight + (rows - 1) * 6 + 16;
  }

  getKeyboardToolsCollapsedSize(): number {
    return 54;
  }

  getKeyboardToolsCurrentWidth(): number {
    return this.keyboardToolsCollapsed ? 56 : this.getKeyboardToolsWidth();
  }

  getKeyboardToolsCurrentHeight(): number {
    return this.keyboardToolsCollapsed ? this.getKeyboardToolsCollapsedSize() : this.getKeyboardToolsHeight();
  }

  getKeyboardToolsBaseX(): number {
    if (this.isHandheldLandscape()) return 8;
    return Math.max(8, ((this.pageWidth > 0 ? this.pageWidth : 360) - this.getKeyboardToolsWidth()) / 2);
  }

  getKeyboardToolsBaseY(): number {
    return 8;
  }

  clampKeyboardToolsOffsetX(offset: number): number {
    const width: number = this.pageWidth > 0 ? this.pageWidth : 360;
    const baseX: number = this.getKeyboardToolsBaseX();
    const minOffset: number = 8 - baseX;
    const maxOffset: number = width - this.getKeyboardToolsCurrentWidth() - 8 - baseX;
    return Math.max(minOffset, Math.min(maxOffset, offset));
  }

  clampKeyboardToolsOffsetY(offset: number): number {
    const height: number = this.pageHeight > 0 ? this.pageHeight : 640;
    const baseY: number = this.getKeyboardToolsBaseY();
    const minOffset: number = 8 - baseY;
    const maxOffset: number = height - this.getKeyboardToolsCurrentHeight() - 8 - baseY;
    return Math.max(minOffset, Math.min(maxOffset, offset));
  }

  beginKeyboardToolsDrag(): void {
    this.keyboardToolsDragStartX = this.getKeyboardToolsX() - this.getKeyboardToolsBaseX();
    this.keyboardToolsDragStartY = this.getKeyboardToolsY() - this.getKeyboardToolsBaseY();
  }

  updateKeyboardToolsDrag(offsetX: number, offsetY: number): void {
    if (!Number.isFinite(offsetX) || !Number.isFinite(offsetY)) return;
    this.keyboardToolsOffsetX = this.clampKeyboardToolsOffsetX(this.keyboardToolsDragStartX + offsetX);
    this.keyboardToolsOffsetY = this.clampKeyboardToolsOffsetY(this.keyboardToolsDragStartY + offsetY);
    this.keyboardToolsPositionX = toolbarAxisFraction(this.getKeyboardToolsBaseX() + this.keyboardToolsOffsetX,
      this.pageWidth, this.getKeyboardToolsCurrentWidth(), this.keyboardToolsPositionX);
    this.keyboardToolsPositionY = toolbarAxisFraction(this.getKeyboardToolsBaseY() + this.keyboardToolsOffsetY,
      this.pageHeight, this.getKeyboardToolsCurrentHeight(), this.keyboardToolsPositionY);
  }

  finishKeyboardToolsDrag(): void {
    if (this.keyboardToolsPositionX < 0 || this.keyboardToolsPositionY < 0) return;
    this.peerPreferences?.set('keyboard-toolbar-position-v1',
      JSON.stringify({ x: this.keyboardToolsPositionX, y: this.keyboardToolsPositionY }));
    this.peerPreferences?.flush();
  }

  getKeyboardToolsX(): number {
    if (this.keyboardToolsPositionX >= 0) return toolbarAxisPosition(this.keyboardToolsPositionX,
      this.pageWidth > 0 ? this.pageWidth : 360, this.getKeyboardToolsCurrentWidth());
    return this.getKeyboardToolsBaseX() + this.clampKeyboardToolsOffsetX(this.keyboardToolsOffsetX);
  }

  getKeyboardToolsY(): number {
    if (this.keyboardToolsPositionY >= 0) return toolbarAxisPosition(this.keyboardToolsPositionY,
      this.pageHeight > 0 ? this.pageHeight : 640, this.getKeyboardToolsCurrentHeight());
    return this.getKeyboardToolsBaseY() + this.clampKeyboardToolsOffsetY(this.keyboardToolsOffsetY);
  }

  makeFunctionKeyCodes(): number[] {
    return [112, 113, 114, 115, 116, 117, 118, 119, 120, 121, 122, 123];
  }

  refocusRemoteKeyboard(): void {
    if (!this.canKeepRemoteKeyboardForPointer()) return;
    this.cancelRemoteKeyboardRefocus();
    const generation: number = this.remoteKeyboardFocusGeneration;
    this.remoteKeyboardRefocusTimer = setTimeout(() => {
      this.remoteKeyboardRefocusTimer = -1;
      if (generation !== this.remoteKeyboardFocusGeneration || !this.canKeepRemoteKeyboardForPointer()) return;
      try {
        this.getUIContext()?.getFocusController().requestFocus('remoteKeyboardCapture');
      } catch (_e) {
        this.traceRemoteKeyboardState('refocus_failed');
      }
      // If focus cannot be recovered, clean up once the handoff expires.
      // A successful editing callback cancels this timer, including hardware IMEs.
      if (!this.remoteKeyboardEditing) this.scheduleRemoteKeyboardClose();
    }, 30);
  }

  keyboardToolSelected(label: string, fallback: boolean): boolean {
    // Read reactive state inside the button's style expressions, not only the
    // primitive value captured by the outer @Builder call.
    switch (label) {
      case 'Ctrl': return this.virtualCtrlSelected;
      case 'Shift': return this.virtualShiftSelected;
      case 'Alt': return this.virtualAltSelected;
      case 'Win/Cmd': return this.virtualMetaSelected;
      case 'Fn': return this.showKeyboardFunctionKeys;
      case '更多': return this.showKeyboardMoreKeys;
      default: return fallback;
    }
  }

  toggleVirtualModifier(keyCode: number): void {
    let selected: boolean = !this.isVirtualModifierSelected(keyCode);
    this.setVirtualModifierSelected(keyCode, selected);
    ConnectionService.sendKeyEvent(keyCode, selected ? 0 : 1, 10000 + keyCode);
    RustDeskNapi.appendDiagnosticLog('input-shortcut',
      `modifier_toggle kind=modifier selected=${selected ? 1 : 0}`);
  }

  isVirtualModifierSelected(keyCode: number): boolean {
    switch (keyCode) {
      case VIRTUAL_MODIFIER_CTRL: return this.virtualCtrlSelected;
      case VIRTUAL_MODIFIER_SHIFT: return this.virtualShiftSelected;
      case VIRTUAL_MODIFIER_ALT: return this.virtualAltSelected;
      case VIRTUAL_MODIFIER_META: return this.virtualMetaSelected;
      default: return false;
    }
  }

  setVirtualModifierSelected(keyCode: number, selected: boolean): void {
    switch (keyCode) {
      case VIRTUAL_MODIFIER_CTRL: this.virtualCtrlSelected = selected; break;
      case VIRTUAL_MODIFIER_SHIFT: this.virtualShiftSelected = selected; break;
      case VIRTUAL_MODIFIER_ALT: this.virtualAltSelected = selected; break;
      case VIRTUAL_MODIFIER_META: this.virtualMetaSelected = selected; break;
    }
  }

  releaseVirtualModifiers(): void {
    const modifiers: number[] = [VIRTUAL_MODIFIER_META, VIRTUAL_MODIFIER_ALT,
      VIRTUAL_MODIFIER_SHIFT, VIRTUAL_MODIFIER_CTRL];
    for (const keyCode of modifiers) {
      if (!this.isVirtualModifierSelected(keyCode)) continue;
      this.setVirtualModifierSelected(keyCode, false);
      ConnectionService.sendKeyEvent(keyCode, 1, 10000 + keyCode);
    }
  }

  getVirtualModifierMask(): number {
    return (this.virtualCtrlSelected ? MODIFIER_MASK_CTRL : 0) |
      (this.virtualShiftSelected ? MODIFIER_MASK_SHIFT : 0) |
      (this.virtualAltSelected ? MODIFIER_MASK_ALT : 0) |
      (this.virtualMetaSelected ? MODIFIER_MASK_META : 0);
  }

  getPrintableShortcutKeyCode(character: string): number {
    if (character.length !== 1) return 0;
    const code: number = character.charCodeAt(0);
    if (code >= 65 && code <= 90) return code;
    if (code >= 97 && code <= 122) return code - 32;
    if (code >= 48 && code <= 57) return code;
    switch (character) {
      case '!': return 49;
      case '@': return 50;
      case '#': return 51;
      case '$': return 52;
      case '%': return 53;
      case '^': return 54;
      case '&': return 55;
      case '*': return 56;
      case '(': return 57;
      case ')': return 48;
      case ';':
      case ':': return 186;
      case '=':
      case '+': return 187;
      case ',':
      case '<': return 188;
      case '-':
      case '_': return 189;
      case '.':
      case '>': return 190;
      case '/':
      case '?': return 191;
      case '`':
      case '~': return 192;
      case '[':
      case '{': return 219;
      case '\\':
      case '|': return 220;
      case ']':
      case '}': return 221;
      case "'":
      case '"': return 222;
      default: return 0;
    }
  }

  resetKeyboardCaptureBuffer(): void {
    this.keyboardComposing = false;
    this.keyboardSubmitPending = false;
    this.keyboardInput = KEYBOARD_CAPTURE_SENTINEL;
    this.directKeyboardCommittedText = KEYBOARD_CAPTURE_SENTINEL;
  }

  handleRemoteKeyboardPaste(value: string, event?: PasteEvent): void {
    if (!this.remotePageVisible || !this.showKeyboardPanel || this.connectionStatus !== ConnectionStatus.CONNECTED ||
      value.length === 0) return;
    const multiline: boolean = value.includes('\n') || value.includes('\r');
    // Let the IME finish ordinary composition itself. Keep a multiline paste
    // and any in-progress IME buffer separately: the caret/selection is unknown.
    if (this.keyboardComposing && !multiline) return;
    let intercepted: boolean = false;
    try {
      if (event?.preventDefault) { event.preventDefault(); intercepted = true; }
    } catch (_error) {}
    if (!intercepted && !multiline) return;
    if (multiline) {
      let context: string = '';
      const review: boolean = this.keyboardComposing;
      if (review) {
        context = this.keyboardInput.startsWith(KEYBOARD_CAPTURE_SENTINEL) ?
          this.keyboardInput.substring(KEYBOARD_CAPTURE_SENTINEL.length) : this.keyboardInput;
      }
      this.stagePendingKeyboardText(value, review, 'multiline', context);
      return;
    }
    const result: number = this.allowWaylandText() ? ConnectionService.sendText(value) : -1;
    RustDeskNapi.appendDiagnosticLog('input-keyboard',
      `paste outcome=${result === 0 ? 'queued' : 'not_queued'} multiline=0`);
    if (result !== 0) this.stagePendingKeyboardText(value, false, 'queue_failed');
  }

  stagePendingKeyboardText(text: string, needsReview: boolean, reason: string, context: string = ''): void {
    if (text.length === 0 || this.pendingKeyboardText.length > 0) return;
    this.pendingKeyboardText = text;
    this.pendingKeyboardContextText = context;
    this.pendingKeyboardNeedsReview = needsReview;
    this.pendingKeyboardReason = reason === 'multiline' ? 'multiline' : 'queue_failed';
    this.pendingKeyboardRevision++;
    const tryPaste = reason === 'multiline' && !needsReview && !context.length && !this.keyboardSubmitPending &&
      this.peerSecurityState === 1 && this.clipboardSyncEnabled && this.getVirtualModifierMask() === 0;
    this.keyboardSubmitPending = false;
    RustDeskNapi.appendDiagnosticLog('input-keyboard',
      `pending_text outcome=staged reason=${this.pendingKeyboardReason} review=${needsReview ? 1 : 0}`);
    // Invalidate the capture callbacks before showing a dialog, so a following
    // IME onChange/onSubmit cannot repeat the text or send a stray Enter.
    if (this.showKeyboardPanel) this.closeRemoteKeyboard();
    if (tryPaste) {
      this.pasteMultilineKeyboardText(this.pendingKeyboardRevision);
      return;
    }
    this.showPendingKeyboardTextDialog();
  }

  async pasteMultilineKeyboardText(revision: number): Promise<void> {
    if (revision !== this.pendingKeyboardRevision || this.multilinePasteActive) return;
    const generation = this.clipboardGeneration;
    const session = this.clipboardSession;
    const text = this.pendingKeyboardText;
    const pointer = this.localPointerInputRevision;
    const display = this.currentDisplay;
    let outcome: string = 'unavailable';
    let ownsPaste: boolean = false;
    try {
      if (this.clipboardPasteBusy || this.clipboardWriteInFlight || this.clipboardFileWriting ||
        !this.clipboardCanAccess() || !this.clipboardScopeValid(RustDeskNapi.getFileClipboardStatus()) ||
        this.peerSecurityState !== 1 || this.displaySwitchActive || this.desktopWindowActive === false ||
        this.pendingKeyboardNeedsReview || !text.length || text.includes('\0')) return;
      // A verified desktop keyboard mapping is required. KVM, unknown peers
      // and unapproved Wayland destinations keep the local review path.
      const caps = RustDeskNapi.getInputCapabilities();
      if ((caps & 1) !== 0 || (caps & (8 | 16 | 2)) === 0 || ((caps & 4) !== 0 && !this.waylandTextAllowed)) {
        outcome = 'unsupported';
        return;
      }
      const modifiers = (caps & 8) !== 0 ? MODIFIER_MASK_META : MODIFIER_MASK_CTRL;
      // A peer copy already in the inbox predates this explicit edit. Keep it
      // pending until enqueue succeeds; a *later* incoming copy cancels V.
      this.receiveClipboardSnapshot();
      const incoming = this.clipboardRemoteRevision;
      const sequence = this.clipboardSnapshot();
      const change = ++this.clipboardChangeRevision;
      const current = (): boolean => revision === this.pendingKeyboardRevision && this.desktopWindowActive !== false &&
        this.desktopPasteContextValid(generation, change, session) && this.clipboardSnapshotValid(sequence, change) &&
        this.peerSecurityState === 1 && !this.displaySwitchActive && this.currentDisplay === display &&
        this.localPointerInputRevision === pointer && this.clipboardRemoteRevision === incoming &&
        !this.disconnectConfirmationVisible && !this.showGestureHelp && !this.showKeyboardSettings &&
        !this.showKeyboardMappingDialog && !this.showKeyboardCalibration && !this.showMouseSettings &&
        !this.showGamepadMappingDialog && !this.showOrientationDialog && !this.leftButtonHeld && !this.rightButtonHeld &&
        (ConnectionService.getDeferredInputModifiers() & 15) === 0 && RustDeskNapi.getInputCapabilities() === caps;
      if (!current()) return;
      this.clipboardPasteBusy = true;
      this.multilinePasteActive = true;
      ownsPaste = true;
      // An IME commit need not be the local clipboard. Do not overwrite it,
      // nor let a later physical Ctrl+V reuse this temporary delivery.
      const ticket = RustDeskNapi.sendClipboardText(text);
      if (ticket <= 0) { outcome = 'queue_failed'; return; }
      this.pendingKeyboardReason = 'paste_interrupted';
      this.clipboardPendingRemoteText = '';
      // Polling may still be establishing its local baseline. Don't let the
      // old OS value replace the IME edit after V, even without a change count.
      this.clipboardInitialUploadSuppressed = true;
      this.clipboardStartSequence = sequence;
      this.clipboardBaselineInitialized = false;
      this.lastLocalClipboardText = '';
      this.clipboardLastLocalSequence = -1;
      this.clipboardTextTicket = 0;
      this.clipboardTextSynchronized = false;
      this.clipboardWriteSequence = -1;
      this.clipboardFileOfferSequence = -1;
      const delivery = await this.waitForClipboardTransport(ticket, current, true);
      if (delivery !== 'ready') { outcome = delivery; return; }
      if (!current() || this.receiveClipboardSnapshot() || RustDeskNapi.getClipboardSendAgeMs(ticket) < 0) {
        outcome = 'changed';
        return;
      }
      if (RustDeskNapi.sendPrintableShortcutKey(86, modifiers) !== 0) { outcome = 'shortcut_failed'; return; }
      outcome = 'shortcut_queued';
      this.pendingKeyboardText = '';
      this.pendingKeyboardReason = '';
      this.pendingKeyboardRevision++;
    } catch (_error) {
      outcome = 'failed';
    } finally {
      if (ownsPaste && (revision === this.pendingKeyboardRevision || outcome === 'shortcut_queued')) {
        this.multilinePasteActive = false;
      }
      if (ownsPaste && generation === this.clipboardGeneration) {
        this.clipboardPasteBusy = false;
        this.requestClipboardPoll();
      }
      RustDeskNapi.appendDiagnosticLog('input-keyboard', `multiline_paste outcome=${outcome}`);
      if (revision === this.pendingKeyboardRevision && this.remotePageVisible && !this.clipboardPageHidden &&
        this.desktopWindowActive !== false && !this.disconnectConfirmationVisible && !this.controlMenu &&
        !this.showRemoteFileBrowser && !this.showCommunicationPanel && !this.pipSurfaceOwned &&
        this.connectionStatus === ConnectionStatus.CONNECTED && !RemoteSessionBackgroundTask.isAppBackground()) {
        this.showPendingKeyboardTextDialog();
      }
    }
  }

  showPendingKeyboardTextDialog(): void {
    if (this.pendingKeyboardText.length === 0 || this.pendingKeyboardDialogVisible) return;
    if (this.multilinePasteActive) { this.showFileToast('正在同步多行文字'); return; }
    if (this.pendingKeyboardCopying) { this.showFileToast('正在复制待处理文字'); return; }
    const revision: number = this.pendingKeyboardRevision;
    this.pendingKeyboardDialogVisible = true;
    let message: string = this.pendingKeyboardReason === 'multiline' ?
      '远端可能把换行当成发送。待输入文字已保留在本机，没有作为按键发送。复制后可手动同步并在远端粘贴，请先核对已有内容；剪贴板同步开启时可能同步到远端。暂存仅在当前页面有效。' :
      '文字未能加入发送队列，已保留在本机。请复制后手动处理，并核对远端已有内容；剪贴板同步开启时可能同步到远端。暂存仅在当前页面有效。';
    if (this.pendingKeyboardReason === 'paste_interrupted') {
      message = '粘贴已中断，原文保留在当前页面。文字可能已同步到远端剪贴板，请核对后手动粘贴。';
    }
    if (this.pendingKeyboardNeedsReview) {
      message = '输入法正在替换或组合文字，远端可能已有部分内容。待处理文字已保留在本机，请复制后先核对再手动粘贴；剪贴板同步开启时可能同步到远端。暂存仅在当前页面有效。';
    }
    if (this.pendingKeyboardContextText.length > 0) {
      message = '输入法组合文字和粘贴的原文已分别保留在本机，插入位置无法确认。请分别复制并核对远端已有内容；复制后可再次点击键盘继续处理。剪贴板同步开启时可能同步到远端。暂存仅在当前页面有效。';
    }
    const later = (): void => { if (revision === this.pendingKeyboardRevision) this.pendingKeyboardDialogVisible = false; };
    try {
      if (this.pendingKeyboardContextText.length > 0) {
        this.getUIContext().showAlertDialog({
          title: translate('待处理的输入文字', this.uiLanguage),
          message: translate(message, this.uiLanguage), autoCancel: false, cancel: later,
          buttons: [
            { value: translate('稍后处理', this.uiLanguage), action: later },
            { value: translate('复制粘贴原文', this.uiLanguage), action: () => {
              later(); this.copyPendingKeyboardText(revision, false);
            } },
            { value: translate('复制组合文字', this.uiLanguage), action: () => {
              later(); this.copyPendingKeyboardText(revision, true);
            } },
            { value: translate('结束处理', this.uiLanguage), action: () => {
              later(); this.confirmDiscardPendingKeyboardText(revision);
            } }
          ]
        });
        return;
      }
      this.getUIContext().showAlertDialog({
        title: translate('待处理的输入文字', this.uiLanguage),
        message: translate(message, this.uiLanguage), autoCancel: false, cancel: later,
        buttons: [
          { value: translate('稍后处理', this.uiLanguage), action: later },
          { value: translate('复制并继续', this.uiLanguage), action: () => {
            later(); this.copyPendingKeyboardText(revision);
          } },
          { value: translate('丢弃', this.uiLanguage), fontColor: RustDeskTheme.ERROR, action: () => {
            later(); this.confirmDiscardPendingKeyboardText(revision);
          } }
        ]
      });
    } catch (_error) {
      this.pendingKeyboardDialogVisible = false;
      RustDeskNapi.appendDiagnosticLog('input-keyboard', 'pending_text outcome=dialog_unavailable');
      this.showFileToast('待处理文字已保留，请再次点击键盘');
    }
  }

  async copyPendingKeyboardText(revision: number, context: boolean = false): Promise<void> {
    if (revision !== this.pendingKeyboardRevision || this.pendingKeyboardText.length === 0 || this.pendingKeyboardCopying) return;
    if (context && this.pendingKeyboardContextText.length === 0) return;
    this.pendingKeyboardCopying = true;
    const text: string = context ? this.pendingKeyboardContextText : this.pendingKeyboardText;
    try {
      const result: number = await RustDeskNapi.setClipboardTextAsync(text);
      if (revision !== this.pendingKeyboardRevision) return;
      if (result === 0) {
        if (this.pendingKeyboardContextText.length === 0) {
          this.pendingKeyboardText = '';
          this.pendingKeyboardNeedsReview = false;
          this.pendingKeyboardReason = '';
          this.pendingKeyboardRevision++;
        }
        RustDeskNapi.appendDiagnosticLog('input-keyboard', 'pending_text outcome=copied_local');
        this.showFileToast('已复制到本机剪贴板，请核对后在远端粘贴');
      } else {
        RustDeskNapi.appendDiagnosticLog('input-keyboard', 'pending_text outcome=copy_failed');
        this.showFileToast('复制失败，待处理文字仍保留');
      }
    } catch (_error) {
      if (revision === this.pendingKeyboardRevision) {
        RustDeskNapi.appendDiagnosticLog('input-keyboard', 'pending_text outcome=copy_failed');
        this.showFileToast('复制失败，待处理文字仍保留');
      }
    } finally { this.pendingKeyboardCopying = false; }
  }

  confirmDiscardPendingKeyboardText(revision: number): void {
    if (revision !== this.pendingKeyboardRevision || this.pendingKeyboardText.length === 0) return;
    try {
      this.getUIContext().showAlertDialog({ title: translate('丢弃待处理文字？', this.uiLanguage),
        message: translate('请先确认远端内容。清除本机暂存后无法恢复。', this.uiLanguage),
        primaryButton: { value: translate('保留', this.uiLanguage), action: () => {} },
        secondaryButton: { value: translate('丢弃', this.uiLanguage), fontColor: RustDeskTheme.ERROR, action: () => {
          if (revision !== this.pendingKeyboardRevision) return;
          this.pendingKeyboardText = '';
          this.pendingKeyboardContextText = '';
          this.pendingKeyboardNeedsReview = false;
          this.pendingKeyboardReason = '';
          this.pendingKeyboardRevision++;
          RustDeskNapi.appendDiagnosticLog('input-keyboard', 'pending_text outcome=discarded_by_user');
        } } });
    } catch (_error) {
      RustDeskNapi.appendDiagnosticLog('input-keyboard', 'pending_text outcome=discard_dialog_unavailable');
    }
  }

  isCurrentKeyboardCapture(generation: number): boolean {
    return generation === this.remoteKeyboardFocusGeneration && this.remotePageVisible &&
      this.showKeyboardPanel && this.connectionStatus === ConnectionStatus.CONNECTED;
  }

  handleRemoteKeyboardSubmit(event?: SubmitEvent): void {
    if (!this.remotePageVisible || !this.showKeyboardPanel || this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    if (this.pendingKeyboardText.length > 0) {
      try { event?.keepEditableState(); } catch (_error) {}
      RustDeskNapi.appendDiagnosticLog('input-keyboard', 'submit_blocked_pending_text');
      return;
    }
    if (this.keyboardComposing) {
      // Do not erase the IME's in-progress composition or send Enter before its
      // committed text. If the IME cancels, no deferred Enter is sent.
      this.keyboardSubmitPending = true;
      try { event?.keepEditableState(); } catch (_error) {}
      RustDeskNapi.appendDiagnosticLog('input-keyboard', 'submit_waiting_for_composition');
      return;
    }
    this.finishRemoteKeyboardSubmit();
  }

  finishRemoteKeyboardSubmit(): void {
    if (!this.remotePageVisible || !this.showKeyboardPanel || this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    this.keyboardSubmitPending = false;
    this.sendControlKey(13);
    this.resetKeyboardCaptureBuffer();
    this.traceRemoteKeyboardState('submit');
    if (this.keyboardHideOnSubmit) this.closeRemoteKeyboard();
  }

  sendVirtualControlKey(keyCode: number, label: string): void {
    ConnectionService.sendKeyEvent(keyCode, 2);
    RustDeskNapi.appendDiagnosticLog('input-shortcut', 'virtual_key=redacted');
  }

  sendPresetShortcut(keyCode: number, modifierMask: number, label: string): void {
    const result: number = ConnectionService.sendShortcutKey(keyCode,
      modifierMask | this.getVirtualModifierMask());
    this.showFileToast(result === 0 ? `已发送 ${label}` : `${label} 发送失败`);
  }

  sendCtrlAltDel(): void {
    this.releaseVirtualModifiers();
    const result: number = ConnectionService.sendCtrlAltDel();
    this.showFileToast(result === 0 ? '已发送 Ctrl+Alt+Del' : 'Ctrl+Alt+Del 发送失败');
  }

  handleDirectKeyboardChange(value: string, previewText?: PreviewText): void {
    if (!this.remotePageVisible || !this.showKeyboardPanel || this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    if (this.pendingKeyboardText.length > 0) return;
    this.keyboardInput = value;
    const wasComposing: boolean = this.keyboardComposing;
    const composing: boolean = previewText !== undefined && previewText.value.length > 0;
    if (composing !== wasComposing) {
      RustDeskNapi.appendDiagnosticLog('input-navigation', `ime_composition active=${composing ? 1 : 0}`);
    }
    this.keyboardComposing = composing;
    if (composing) {
      return;
    }

    const hadPendingSubmit: boolean = this.keyboardSubmitPending;
    let previous: string = this.directKeyboardCommittedText;
    if (value.length === 0 && previous.startsWith(KEYBOARD_CAPTURE_SENTINEL)) {
      // A whole-field clear can be emitted by an IME during blur/reset. The
      // private sentinel is not remote content; never turn its removal into
      // dozens of Backspace events in the remote document.
      this.resetKeyboardCaptureBuffer();
      RustDeskNapi.appendDiagnosticLog('input-keyboard', 'empty_capture_reset');
      return;
    }
    if (previous.startsWith(KEYBOARD_CAPTURE_SENTINEL) && value.length > 0 &&
      !value.startsWith(KEYBOARD_CAPTURE_SENTINEL) && !KEYBOARD_CAPTURE_SENTINEL.startsWith(value)) {
      // Some IMEs replace the whole hidden field when pasting. In that case the
      // missing sentinel is not a request to erase the remote document.
      previous = '';
    }
    let commonLength: number = 0;
    let maxCommonLength: number = Math.min(previous.length, value.length);
    while (commonLength < maxCommonLength && previous.charAt(commonLength) === value.charAt(commonLength)) {
      commonLength++;
    }
    // A shared UTF-16 high surrogate is not a shared character.
    if (commonLength > 0 && commonLength < previous.length &&
      previous.charCodeAt(commonLength) >= 0xDC00 && previous.charCodeAt(commonLength) <= 0xDFFF) {
      commonLength--;
    }

    const removedLength: number = Array.from(previous.substring(commonLength)).length;
    const addedText: string = value.substring(commonLength);
    const changed: boolean = removedLength > 0 || addedText.length > 0;
    const editId: number = changed ? ++this.keyboardEditId : 0;
    if (changed) {
      RustDeskNapi.appendDiagnosticLog('input-ime',
        `edit=${editId} phase=commit removed_chars=${removedLength} added_units=${addedText.length}`);
    } else if (wasComposing) {
      RustDeskNapi.appendDiagnosticLog('input-ime', 'phase=composition_ended_without_delta');
    }
    if (addedText.includes('\n') || addedText.includes('\r')) {
      // No deletion or text has been sent for this edit. If the IME replaced
      // earlier text, keep the full new value so the user can reconcile it.
      const pending: string = removedLength > 0 ?
        (value.startsWith(KEYBOARD_CAPTURE_SENTINEL) ? value.substring(KEYBOARD_CAPTURE_SENTINEL.length) : value) : addedText;
      RustDeskNapi.appendDiagnosticLog('input-ime', `edit=${editId} phase=staged reason=multiline`);
      this.stagePendingKeyboardText(pending, removedLength > 0, 'multiline');
      return;
    }
    if (changed) {
      const result: number = removedLength === 0 ? this.sendKeyboardText(addedText, editId) :
        ((addedText.length === 0 || this.allowWaylandText()) ?
          ConnectionService.sendImeEdit(editId, removedLength, addedText, this.softKeyboardMap) : -1);
      RustDeskNapi.appendDiagnosticLog('input-ime',
        `edit=${editId} phase=${result === 0 ? 'queued' : 'rejected'} result=${result}`);
      if (result !== 0) {
        this.keyboardSubmitPending = false;
        const pending: string = removedLength > 0 ?
          (value.startsWith(KEYBOARD_CAPTURE_SENTINEL) ? value.substring(KEYBOARD_CAPTURE_SENTINEL.length) : value) : addedText;
        if (pending.length > 0) {
          RustDeskNapi.appendDiagnosticLog('input-ime', `edit=${editId} phase=staged reason=queue_failed`);
          this.stagePendingKeyboardText(pending, removedLength > 0, 'queue_failed');
        } else {
          // A failed delete-all has no replacement text to keep. Preserve the
          // committed shadow and do not send a deferred Enter.
          this.keyboardInput = this.directKeyboardCommittedText;
          this.showFileToast(translate('未能发送删除操作，请重试', this.uiLanguage));
        }
        return;
      }
    }
    this.directKeyboardCommittedText = value;

    if (hadPendingSubmit) {
      this.keyboardSubmitPending = false;
      if (changed) {
        this.finishRemoteKeyboardSubmit();
      } else {
        RustDeskNapi.appendDiagnosticLog('input-keyboard', 'submit_composition_cancelled');
      }
      return;
    }

    // Keep the committed shadow until an explicit submit/close or an empty
    // field. Resetting on length alone makes a repeated IME callback resend it.
    if (value.length === 0) {
      this.resetKeyboardCaptureBuffer();
    }
  }

  handleThreeFingerGesture(event: TouchEvent): void {
    if (!this.threeFingerGestureActive) {
      // Discard queued taps and balance held buttons. Do not flush a pending
      // single click into the remote desktop when a multi-finger gesture wins.
      this.cancelActiveTouchGesture();
      this.threeFingerGestureActive = true;
      this.threeFingerDisplayAtStart = this.currentDisplay;
      this.threeFingerDisplayCountAtStart = this.displayCount;
      this.displaySwipe.begin(this.displaySwipePoints(event.touches), Date.now());
      RustDeskNapi.appendDiagnosticLog('display-swipe', `begin source=touchscreen displays=${this.displayCount} enabled=${this.displaySwipeEnabled}`);
      return;
    }

    if (event.touches.length > 3 || event.type === TouchType.Down) {
      RustDeskNapi.appendDiagnosticLog('display-swipe', 'cancel reason=fingers_changed');
      this.cancelActiveTouchGesture();
      this.touchSequenceDraining = true;
      return;
    }
    if (event.type === TouchType.Up) {
      // HarmonyOS may include or exclude released contacts in touches. Merge
      // the changed set by id so the final distance is independent of that.
      const points: TouchObject[] = event.touches.slice();
      for (const changed of event.changedTouches) {
        const index = points.findIndex((p: TouchObject) => p.id === changed.id);
        if (index < 0) points.push(changed); else points[index] = changed;
      }
      if (points.length === 3) this.displaySwipe.update(this.displaySwipePoints(points));
      this.finishThreeFingerGesture();
      return;
    }
    this.displaySwipe.update(this.displaySwipePoints(event.touches));
    if (event.touches.length !== 3) {
      this.finishThreeFingerGesture();
    }
  }

  displaySwipePoints(touches: TouchObject[]): DisplaySwipePoint[] {
    return touches.map((touch: TouchObject): DisplaySwipePoint => {
      const point = this.touchGesturePoint(touch);
      return { id: touch.id, x: point.x, y: point.y };
    });
  }

  finishThreeFingerGesture(): void {
    if (!this.threeFingerGestureActive) return;
    const now = Date.now();
    const result = this.displaySwipe.finish(now);
    const stableDisplay: boolean = this.currentDisplay === this.threeFingerDisplayAtStart &&
      this.displayCount === this.threeFingerDisplayCountAtStart;
    const canSwitch: boolean = this.canSwipeRemoteDisplays() && stableDisplay &&
      (this.lastDisplaySwipeAt < 0 || now - this.lastDisplaySwipeAt >= 400);
    const target = canSwitch ? adjacentRemoteDisplay(this.currentDisplay, this.displayCount, result.action) : -1;
    const keyboard: boolean = result.action === 'up' && this.isFullScreen && this.remotePageVisible &&
      this.connectionStatus === ConnectionStatus.CONNECTED && !this.pipSurfaceOwned &&
      !this.showRemoteFileBrowser && !this.showCommunicationPanel && !this.showGestureHelp;
    this.threeFingerGestureActive = false;
    RustDeskNapi.appendDiagnosticLog('display-swipe', `end action=${result.action} reason=${result.reason} ` +
      `duration_ms=${result.duration} dx=${Math.round(result.dx)} dy=${Math.round(result.dy)} ` +
      `eligible=${canSwitch} stable=${stableDisplay} target=${target} keyboard=${keyboard}`);
    if (target >= 0) {
      this.lastDisplaySwipeAt = now;
      this.requestDisplaySwitch(target, result.action);
    } else if (keyboard) {
      this.openRemoteKeyboard();
    }
    // switchDisplay also cancels touch state. Set these AFTER it so staggered
    // lifts cannot click/scroll on the new display or reopen the keyboard.
    this.touchSequenceDraining = true;
    this.ignoreTouchUntilNextDown = true;
  }

  sendManualClipboardText(text: string): void {
    if (!this.allowWaylandText()) return;
    if (text.length <= 0) {
      return;
    }
    let result: number = RustDeskNapi.sendClipboardText(text);
    this.recordClipboardDiagnostic('send', result > 0 ? 'manual_queued' : 'manual_queue_failed');
  }

  async stageUploadFolder(source: string, destination: string, generation: number, depth: number = 0): Promise<void> {
    if (generation !== this.uploadGeneration || depth > 32) throw new Error('已取消或目录层级过深');
    fileIo.mkdirSync(destination);
    const names = await fileIo.listFile(source);
    for (const name of names) {
      if (generation !== this.uploadGeneration) throw new Error('已取消');
      if (!name || name === '.' || name === '..' || /[\\/\u0000]/.test(name)) throw new Error('无效文件名');
      const path = `${source}/${name}`;
      const stat = fileIo.lstatSync(path);
      if (stat.isSymbolicLink()) throw new Error('文件夹含符号链接，请移除链接后重试');
      if (stat.isDirectory()) await this.stageUploadFolder(path, `${destination}/${name}`, generation, depth + 1);
      else if (stat.isFile()) {
        if (++this.uploadFolderFiles > 10000) throw new Error('文件数超过 10000，请分批发送');
        const sourceFile = await fileIo.open(path, fileIo.OpenMode.READ_ONLY);
        try { await fileIo.copyFile(sourceFile.fd, `${destination}/${name}`); }
        finally { await fileIo.close(sourceFile); }
        this.uploadFolderBytes += stat.size;
      } else { throw new Error('不支持特殊文件'); }
    }
  }

  async pickFolderForUpload(): Promise<void> {
    if (this.transferActive || this.fileOperationBusy || this.uploadStaging) return;
    this.uploadStaging = true;
    const generation = ++this.uploadGeneration;
    const trace = new OperationDiagnostic('file-transfer', 'prepare_folder');
    let staged = '';
    try {
      const context = getContext(this) as common.UIAbilityContext;
      trace.event('select');
      const uris = await new picker.DocumentViewPicker(context).select({
        maxSelectNumber: 1, selectMode: picker.DocumentSelectMode.FOLDER });
      if (!uris.length || generation !== this.uploadGeneration) { trace.end('cancelled'); return; }
      const selected = new fileUri.FileUri(uris[0]);
      const name = selected.name.replace(/[\\/:*?"<>|]/g, '_');
      if (!name || !selected.path || !fileIo.statSync(selected.path).isDirectory()) throw new Error('无法读取所选文件夹');
      staged = `${context.cacheDir}/upload-folder-${Date.now()}-${name}`;
      this.uploadFolderBytes = 0; this.uploadFolderFiles = 0;
      trace.event('copy');
      await this.stageUploadFolder(selected.path, staged, generation);
      if (generation !== this.uploadGeneration) throw new Error('已取消');
      if (this.uploadFolderFiles === 0) throw new Error('所选文件夹没有可发送的文件；空文件夹可在远端新建');
      this.clearUploadQueue(); this.cleanupPendingUploadFile();
      this.pendingUploadPath = staged; this.pendingUploadName = name; staged = '';
      this.remoteFileBrowserMode = 'upload'; this.selectedRemoteDownloads = [];
      this.showRemoteFileBrowser = true; this.openRemoteDirectory('/');
      trace.end('ready', { files: this.uploadFolderFiles, bytes: this.uploadFolderBytes });
    } catch (error) {
      if (generation === this.uploadGeneration) trace.fail(error as Object); else trace.end('cancelled');
      if (generation === this.uploadGeneration) this.showFileToast((error as Error).message || '文件夹读取失败');
    } finally {
      if (staged) this.removeSandboxTree(staged);
      this.uploadStaging = false;
      this.uploadPreparationCancelled = false;
    }
  }

  async pickFileForUpload(): Promise<void> {
    if (this.transferActive || this.fileOperationBusy || this.uploadStaging) return;
    this.uploadStaging = true;
    const generation = ++this.uploadGeneration;
    const trace = new OperationDiagnostic('file-transfer', 'prepare_files');
    try {
      let context = getContext(this) as common.UIAbilityContext;
      let documentPicker = new picker.DocumentViewPicker(context);
      let options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 100;
      options.fileSuffixFilters = ['All files (*.*)|.*'];
      trace.event('select');
      let uris: string[] = await documentPicker.select(options);
      if (generation !== this.uploadGeneration) { trace.end('stale'); return; }
      if (uris.length <= 0) {
        trace.end('cancelled');
        return;
      }

      this.clearUploadQueue();
      this.cleanupPendingUploadFile();
      trace.event('copy', { items: uris.length });
      for (let index = 0; index < uris.length; index++) {
        const selected = fileIo.openSync(uris[index], fileIo.OpenMode.READ_ONLY);
        const safeName = selected.name.replace(/[\\/:*?"<>|]/g, '_');
        const path = `${context.cacheDir}/batch-upload-${Date.now()}-${index}-${safeName}`;
        try {
          await fileIo.copyFile(selected.fd, path);
          if (generation !== this.uploadGeneration) {
            trace.end('cancelled');
            fileIo.unlinkSync(path);
            return;
          }
          this.uploadQueue.push({ path: path, name: safeName, size: fileIo.statSync(path).size });
        } catch (error) {
          try { fileIo.unlinkSync(path); } catch (_e) {}
          throw error as Error;
        } finally { fileIo.closeSync(selected); }
      }
      const first = this.uploadQueue.shift();
      if (!first) { trace.end('cancelled'); return; }
      this.pendingUploadPath = first.path;
      this.pendingUploadName = first.name;
      this.remoteFileBrowserMode = 'upload';
      this.selectedRemoteDownloads = [];
      this.showRemoteFileBrowser = true;
      this.openRemoteDirectory('/');
      trace.end('ready', { items: this.uploadQueue.length + 1 });
    } catch (_e) {
      if (generation === this.uploadGeneration) trace.fail(_e as Object); else trace.end('cancelled');
      this.clearUploadQueue();
      this.cleanupPendingUploadFile();
      if (generation === this.uploadGeneration) this.showFileToast('未选择文件或无法读取文件');
    } finally {
      this.uploadStaging = false;
      this.uploadPreparationCancelled = false;
    }
  }

  clearUploadQueue(): void {
    for (const item of this.uploadQueue) {
      try { fileIo.unlinkSync(item.path); } catch (_e) {}
    }
    this.uploadQueue = [];
  }

  editRemoteFileName(entry?: RemoteDirectoryEntry): void {
    if (this.fileOperationBusy || this.transferActive) return;
    if (entry && (entry.entryType === 3 || !this.safeRemoteLeaf(entry.name))) return;
    this.nameDialog = new CustomDialogController({
      builder: NameInputDialog({ title: entry ? '重命名远端项目' : '新建远端文件夹',
        initial: entry ? entry.name : '', onSubmit: (name: string) => {
          if (name === '.' || name === '..' || /[\\/:*?"<>|\u0000-\u001F]/.test(name)) {
            this.showFileToast('名称包含不允许的字符'); return;
          }
          this.runRemoteFileOperation(entry ? 1 : 0, this.joinRemotePath(entry ? entry.name : name), name);
        } }), autoCancel: true, customStyle: true
    });
    this.nameDialog.open();
  }

  deleteRemoteEntry(entry: RemoteDirectoryEntry): void {
    if (entry.entryType === 3 || !this.safeRemoteLeaf(entry.name) || this.fileOperationBusy || this.transferActive) return;
    const path = this.joinRemotePath(entry.name);
    AlertDialog.show({ title: translate('删除远端项目', this.uiLanguage), message: translate(`确定永久删除“${entry.name}”${this.isRemoteDirectory(entry) ? '及其全部内容' : ''}？此操作不能撤销。`, this.uiLanguage),
      primaryButton: { value: translate('取消', this.uiLanguage), action: () => {} },
      secondaryButton: { value: translate('删除', this.uiLanguage), fontColor: '#D64545', action: () => {
        this.runRemoteFileOperation(this.isRemoteDirectory(entry) ? 3 : 2, path, '');
      } }
    });
  }

  safeRemoteLeaf(name: string): boolean {
    return name.length > 0 && name !== '.' && name !== '..' && !/[\\/:\u0000-\u001F]/.test(name);
  }

  runRemoteFileOperation(kind: number, path: string, name: string): void {
    if (!this.remotePageVisible || this.connectionStatus !== ConnectionStatus.CONNECTED || this.fileOperationBusy || this.transferActive) return;
    const trace = new OperationDiagnostic('file-operation', 'remote_action');
    this.fileOperationTrace = trace;
    const id = RustDeskNapi.remoteFileOperation(kind, path, name);
    if (id <= 0) { trace.end('rejected', { kind: kind, result: id }); this.showFileToast(`无法发送文件操作 (${id})`); return; }
    trace.event('queued', { kind: kind, job: id });
    this.fileOperationBusy = true;
    const poll = (attempt: number): void => {
      const raw = RustDeskNapi.takeFileOperationResult();
      if (raw) {
        try {
          const result = JSON.parse(raw) as FileOperationResult;
          if (result.id === id) {
            trace.end(result.ok ? 'completed' : 'rejected', { job: id, kind: kind });
            this.fileOperationBusy = false;
            this.showFileToast(result.ok ? '远端操作已完成' : '远端拒绝操作，请检查权限、名称及客户端版本');
            if (this.showRemoteFileBrowser) this.openRemoteDirectory(this.remoteDirectoryPath);
            return;
          }
        } catch (_e) {}
      }
      if (attempt >= 150 || this.connectionStatus !== ConnectionStatus.CONNECTED) {
        trace.end(attempt >= 150 ? 'timeout' : 'cancelled', { job: id, kind: kind });
        this.fileOperationBusy = false;
        RustDeskNapi.cancelFileOperation();
        this.showFileToast('未收到远端确认，请刷新核对结果，不要重复删除');
        return;
      }
      this.fileOperationTimer = setTimeout(() => { poll(attempt + 1); }, 100);
    };
    poll(0);
  }

  openRemoteDirectory(path: string): void {
    this.remoteDirectoryLoading = true;
    this.remoteDirectoryEntries = [];
    if (this.remoteFileBrowserMode === 'download') {
      this.selectedRemoteDownloads = [];
    }
    if (this.remoteDirectoryTimer !== -1) {
      clearTimeout(this.remoteDirectoryTimer);
    }
    let result: number = RustDeskNapi.requestRemoteDirectory(path);
    if (result !== 0) {
      this.remoteDirectoryLoading = false;
      this.showFileToast(`无法读取远端目录 (${result})`);
      return;
    }
    this.pollRemoteDirectoryResult(0);
  }

  pollRemoteDirectoryResult(attempt: number): void {
    let raw: string = RustDeskNapi.takeRemoteDirectoryResult();
    if (raw.length > 0) {
      try {
        let result: RemoteDirectoryResult = JSON.parse(raw) as RemoteDirectoryResult;
        this.remoteDirectoryLoading = false;
        if (result.error.length > 0) {
          this.showFileToast(`读取远端目录失败：${translate(result.error, this.uiLanguage)}`);
          return;
        }
        this.remoteDirectoryPath = result.path;
        this.remoteDirectoryEntries = result.entries;
        return;
      } catch (_e) {
        this.remoteDirectoryLoading = false;
        this.showFileToast('远端目录数据无效');
        return;
      }
    }
    if (attempt >= 150 || !this.showRemoteFileBrowser) {
      this.remoteDirectoryLoading = false;
      if (this.showRemoteFileBrowser) this.showFileToast('读取远端目录超时');
      return;
    }
    this.remoteDirectoryTimer = setTimeout(() => {
      this.pollRemoteDirectoryResult(attempt + 1);
    }, 100);
  }

  openRemoteDownloadBrowser(): void {
    if (this.transferActive) return;
    this.remoteFileBrowserMode = 'download';
    this.selectedRemoteDownloads = [];
    this.showRemoteFileBrowser = true;
    this.openRemoteDirectory('/');
  }

  getVisibleRemoteEntries(): RemoteDirectoryEntry[] {
    if (this.remoteFileBrowserMode === 'download') {
      return sortRemoteFiles(this.remoteDirectoryEntries, this.remoteFileSortField, this.remoteFileSortDescending);
    }
    return sortRemoteFiles(this.remoteDirectoryEntries.filter((entry: RemoteDirectoryEntry) => {
      return this.isRemoteDirectory(entry);
    }), this.remoteFileSortField, this.remoteFileSortDescending);
  }

  remoteFileSortLabel(): string {
    if (this.remoteFileSortField === 'type') return '类型';
    if (this.remoteFileSortField === 'size') return '大小';
    if (this.remoteFileSortField === 'modified') return '修改时间';
    return '名称';
  }

  getSelectableRemoteEntries(): RemoteDirectoryEntry[] {
    return this.remoteDirectoryEntries.filter((entry: RemoteDirectoryEntry) => entry.entryType !== 3);
  }

  isRemoteDirectory(entry: RemoteDirectoryEntry): boolean {
    return entry.entryType === 0 || entry.entryType === 2 || entry.entryType === 3;
  }

  remoteEntryTypeLabel(entry: RemoteDirectoryEntry): string {
    if (entry.entryType === 3) return '磁盘';
    if (entry.entryType === 0 || entry.entryType === 2) return '文件夹';
    let extension: string = this.remoteFileExtension(entry.name);
    switch (extension) {
      case 'jpg':
      case 'jpeg':
      case 'png':
      case 'gif':
      case 'webp':
      case 'bmp':
        return '图片';
      case 'mp4':
      case 'mkv':
      case 'mov':
      case 'avi':
      case 'webm':
        return '视频';
      case 'mp3':
      case 'wav':
      case 'flac':
      case 'aac':
        return '音频';
      case 'zip':
      case '7z':
      case 'rar':
      case 'tar':
      case 'gz':
        return '压缩包';
      case 'pdf':
        return 'PDF 文档';
      case 'doc':
      case 'docx':
        return 'Word 文档';
      case 'xls':
      case 'xlsx':
      case 'csv':
        return '表格';
      case 'ppt':
      case 'pptx':
        return '演示文稿';
      case 'txt':
      case 'md':
      case 'log':
        return '文本';
      case 'exe':
      case 'msi':
      case 'hap':
      case 'app':
      case 'apk':
        return '安装包';
      default:
        return extension.length > 0 ? `${extension.toUpperCase()} 文件` : '文件';
    }
  }

  remoteEntryBadge(entry: RemoteDirectoryEntry): string {
    if (entry.entryType === 3) return '盘';
    if (entry.entryType === 0 || entry.entryType === 2) return '夹';
    let extension: string = this.remoteFileExtension(entry.name).toUpperCase();
    return extension.length > 0 ? extension.substring(0, 4) : '文件';
  }

  remoteFileExtension(name: string): string {
    let dotIndex: number = name.lastIndexOf('.');
    if (dotIndex <= 0 || dotIndex >= name.length - 1) return '';
    return name.substring(dotIndex + 1).toLowerCase();
  }

  remoteEntryMetadata(entry: RemoteDirectoryEntry): string {
    let typeText: string = this.remoteEntryTypeLabel(entry);
    let sizeText: string = this.isRemoteDirectory(entry) ? '目录' : this.formatFileSize(entry.size);
    let modifiedText: string = this.formatRemoteModifiedTime(entry.modifiedTime);
    return `${typeText} · ${sizeText} · ${modifiedText}`;
  }

  formatRemoteModifiedTime(timestamp: number): string {
    if (timestamp <= 0) return '时间未知';
    let milliseconds: number = timestamp > 100000000000 ? timestamp : timestamp * 1000;
    let date: Date = new Date(milliseconds);
    let pad = (value: number): string => value.toString().padStart(2, '0');
    return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}`;
  }

  formatFileSize(bytes: number): string {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return `${Math.floor(bytes)} B`;
    if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
    if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
    return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
  }

  formatTransferSpeed(bytesPerSecond: number): string {
    if (this.transferPhase === 'waiting_confirmation') return '等待远端确认';
    if (this.transferPhase === 'starting') return '正在准备传输';
    return bytesPerSecond > 0 ? `${this.formatFileSize(bytesPerSecond)}/s` : '等待数据';
  }

  remoteEntryKey(entry: RemoteDirectoryEntry): string {
    return this.joinRemotePath(entry.name);
  }

  isRemoteEntrySelected(entry: RemoteDirectoryEntry): boolean {
    let key: string = this.remoteEntryKey(entry);
    return this.selectedRemoteDownloads.some((item: RemoteDownloadSelection) => item.key === key);
  }

  toggleRemoteDownloadEntry(entry: RemoteDirectoryEntry): void {
    if (entry.entryType === 3) return;
    let key: string = this.remoteEntryKey(entry);
    if (this.isRemoteEntrySelected(entry)) {
      this.selectedRemoteDownloads = this.selectedRemoteDownloads.filter(
        (item: RemoteDownloadSelection) => item.key !== key);
      return;
    }
    let selection: RemoteDownloadSelection = {
      key: key,
      remotePath: key,
      localName: entry.name,
      isDirectory: this.isRemoteDirectory(entry),
      size: this.isRemoteDirectory(entry) ? 0 : entry.size
    };
    this.selectedRemoteDownloads = [...this.selectedRemoteDownloads, selection];
  }

  areAllRemoteEntriesSelected(): boolean {
    let entries: RemoteDirectoryEntry[] = this.getSelectableRemoteEntries();
    return entries.length > 0 && entries.every((entry: RemoteDirectoryEntry) => this.isRemoteEntrySelected(entry));
  }

  toggleSelectAllRemoteEntries(): void {
    if (this.areAllRemoteEntriesSelected()) {
      this.selectedRemoteDownloads = [];
      return;
    }
    let selections: RemoteDownloadSelection[] = [];
    this.getSelectableRemoteEntries().forEach((entry: RemoteDirectoryEntry) => {
      let key: string = this.remoteEntryKey(entry);
      selections.push({
        key: key,
        remotePath: key,
        localName: entry.name,
        isDirectory: this.isRemoteDirectory(entry),
        size: this.isRemoteDirectory(entry) ? 0 : entry.size
      });
    });
    this.selectedRemoteDownloads = selections;
  }

  joinRemotePath(name: string): string {
    if (this.remoteDirectoryPath === '/') return /^[A-Za-z]:$/.test(name) ? `${name}\\` : `/${name}`;
    if (this.remoteDirectoryPath.length === 0) return name;
    if (this.remoteDirectoryPath.endsWith('\\') || this.remoteDirectoryPath.endsWith('/')) {
      return `${this.remoteDirectoryPath}${name}`;
    }
    let separator: string = this.remoteDirectoryPath.includes('\\') || this.remoteDirectoryPath.includes(':') ? '\\' : '/';
    return `${this.remoteDirectoryPath}${separator}${name}`;
  }

  getRemoteParentPath(): string {
    let path: string = this.remoteDirectoryPath;
    if (path.length === 0 || path === '/') return '/';
    while (path.length > 1 && (path.endsWith('\\') || path.endsWith('/'))) {
      path = path.substring(0, path.length - 1);
    }
    if (/^[A-Za-z]:$/.test(path)) return '/';
    let separatorIndex: number = Math.max(path.lastIndexOf('\\'), path.lastIndexOf('/'));
    if (separatorIndex < 0) return '/';
    let parent: string = path.substring(0, separatorIndex);
    if (/^[A-Za-z]:$/.test(parent)) return `${parent}\\`;
    return parent;
  }

  prepareCurrentRemoteFolderDownload(): void {
    if (this.remoteDirectoryPath.length === 0 || this.remoteDirectoryPath === '/') return;
    let name: string = this.remoteFolderDisplayName(this.remoteDirectoryPath);
    let selection: RemoteDownloadSelection = {
      key: this.remoteDirectoryPath,
      remotePath: this.remoteDirectoryPath,
      localName: name,
      isDirectory: true,
      size: 0
    };
    this.prepareRemoteDownload([selection]);
  }

  remoteFolderDisplayName(path: string): string {
    let value: string = path;
    while (value.length > 1 && (value.endsWith('\\') || value.endsWith('/'))) {
      value = value.substring(0, value.length - 1);
    }
    if (/^[A-Za-z]:$/.test(value)) return value.substring(0, 1);
    let index: number = Math.max(value.lastIndexOf('\\'), value.lastIndexOf('/'));
    return index >= 0 ? value.substring(index + 1) : value;
  }

  safeDownloadName(name: string): string {
    let safeName: string = name.replace(/[\\/:*?"<>|]/g, '_').replace(/[. ]+$/g, '').trim();
    if (safeName.length === 0 || safeName === '.' || safeName === '..') {
      safeName = `远端文件-${Date.now()}`;
    }
    return safeName.substring(0, 180);
  }

  async prepareRemoteDownload(items: RemoteDownloadSelection[]): Promise<void> {
    if (items.length <= 0 || this.transferActive) return;
    const trace = new OperationDiagnostic('file-transfer', 'prepare_download');
    try {
      let context = getContext(this) as common.UIAbilityContext;
      let requests: FileDownloadRequest[] = [];
      let usedNames: Map<string, number> = new Map<string, number>();
      items.forEach((item: RemoteDownloadSelection) => {
        let baseName: string = this.safeDownloadName(item.localName);
        let count: number = usedNames.get(baseName) ?? 0;
        usedNames.set(baseName, count + 1);
        let localName: string = count === 0 ? baseName : `${baseName}-${count + 1}`;
        requests.push({
          remotePath: item.remotePath,
          localName: localName,
          isDirectory: item.isDirectory
        });
      });

      let documentPicker = new picker.DocumentViewPicker(context);
      let options = new picker.DocumentSaveOptions();
      let singleFile: boolean = requests.length === 1 && !requests[0].isDirectory;
      let asArchive: boolean = !singleFile;
      let archiveName: string = requests.length === 1 ?
        `${requests[0].localName}.zip` : `芝麻远控-批量取回-${this.downloadTimestamp()}.zip`;
      if (singleFile) {
        options.newFileNames = [requests[0].localName];
      } else {
        options.newFileNames = [archiveName];
      }
      trace.event('select', { items: requests.length });
      let uris: string[] = await documentPicker.save(options);
      if (uris.length <= 0) { trace.end('cancelled'); return; }

      trace.event('open_target');
      this.cleanupPendingDownloadFiles();
      let localRoot: string = `${context.cacheDir}/StarRustDesk-取回-${Date.now()}`;
      fileIo.mkdirSync(localRoot);
      this.pendingDownloadRoot = localRoot;
      this.pendingDownloadDestinationUri = uris[0];
      this.pendingDownloadItems = requests;
      this.pendingDownloadSingleFile = singleFile;
      this.pendingDownloadAsArchive = asArchive;
      this.pendingDownloadArchivePath = asArchive ? `${localRoot}.zip` : '';

      let estimatedBytes: number = 0;
      items.forEach((item: RemoteDownloadSelection) => {
        estimatedBytes += item.size;
      });
      this.beginFileTransferHistory(
        'download',
        singleFile ? requests[0].localName : archiveName,
        asArchive ? 'ZIP 压缩包' : this.fileTypeFromName(requests[0].localName),
        requests.length,
        estimatedBytes
      );

      let result: number = RustDeskNapi.startFileDownloadBatch(requests, localRoot);
      if (result !== 0) {
        trace.end('rejected', { result: result });
        this.finishFileTransferHistory('failed', `无法启动取回任务 (${result})`);
        this.cleanupPendingDownloadFiles();
        this.showFileToast(`取回文件失败 (${result})`);
        return;
      }
      this.transferDirection = 'download';
      this.transferActive = true;
      RemoteSessionBackgroundTask.setDataTransferActive(true);
      this.resetTransferTracking(requests.length);
      trace.end('queued', { items: requests.length, bytes: estimatedBytes });
      this.closeRemoteFileBrowser(false);
      this.showFileToast(asArchive ? `开始取回，完成后将生成 ${archiveName}` : '开始取回文件');
    } catch (_e) {
      trace.fail(_e);
      this.cleanupPendingDownloadFiles();
      this.showFileToast('未选择保存位置或无法创建下载任务');
    }
  }

  downloadTimestamp(): string {
    let now: Date = new Date();
    let pad = (value: number): string => value.toString().padStart(2, '0');
    return `${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}-${pad(now.getHours())}${pad(now.getMinutes())}${pad(now.getSeconds())}`;
  }

  async exportDownloadedItems(): Promise<void> {
    if (this.pendingDownloadRoot.length === 0 || this.pendingDownloadDestinationUri.length === 0) {
      this.finishFileTransferHistory('failed', '下载完成，但保存位置无效');
      this.showFileToast('下载完成，但保存位置无效');
      return;
    }
    let itemCount: number = this.pendingDownloadItems.length;
    let asArchive: boolean = this.pendingDownloadAsArchive;
    try {
      if (asArchive) {
        let archiveOptions: zlib.Options = {
          level: zlib.CompressLevel.COMPRESS_LEVEL_DEFAULT_COMPRESSION,
          memLevel: zlib.MemLevel.MEM_LEVEL_DEFAULT,
          strategy: zlib.CompressStrategy.COMPRESS_STRATEGY_DEFAULT_STRATEGY
        };
        RustDeskNapi.appendDiagnosticLog('file-download', `archive_start items=${itemCount}`);
        this.transferTrace?.event('archive', { items: itemCount });
        await zlib.compressFile(this.pendingDownloadRoot, this.pendingDownloadArchivePath, archiveOptions);
        let archiveSize: number = this.copyDownloadedFileToDestination(
          this.pendingDownloadArchivePath, this.pendingDownloadDestinationUri);
        if (archiveSize <= 0) {
          throw new Error('archive is empty');
        }
        RustDeskNapi.appendDiagnosticLog(
          'file-download', `archive_saved items=${itemCount} bytes=${archiveSize}`);
      } else {
        let item: FileDownloadRequest = this.pendingDownloadItems[0];
        let source: DownloadedFileCandidate = this.resolveSingleDownloadedFile(
          this.pendingDownloadRoot, item.localName);
        let directPath: string = `${this.pendingDownloadRoot}/${item.localName}`;
        RustDeskNapi.appendDiagnosticLog(
          'file-download',
          `single_source layout=${source.path === directPath ? 'direct' : 'nested'} bytes=${source.size}`
        );
        let savedSize: number = this.copyDownloadedFileToDestination(
          source.path, this.pendingDownloadDestinationUri);
        RustDeskNapi.appendDiagnosticLog('file-download', `single_saved bytes=${savedSize}`);
      }
      this.finishFileTransferHistory('completed', '');
      this.cleanupPendingDownloadFiles();
      this.showFileToast(asArchive ?
        `${itemCount} 项已压缩并保存` : '文件已保存到所选位置');
    } catch (error) {
      this.logDownloadExportError(asArchive ? 'archive' : 'single-file', error);
      this.finishFileTransferHistory('failed', asArchive ?
        '文件已取回，但压缩或保存 ZIP 失败' : '文件已取回，但保存到所选位置失败');
      this.showFileToast(asArchive ?
        '文件已取回，但压缩或保存 ZIP 失败' : '文件已取回，但保存到所选位置失败');
    }
  }

  resolveSingleDownloadedFile(root: string, localName: string): DownloadedFileCandidate {
    let directPath: string = `${root}/${localName}`;
    try {
      let directStat: fileIo.Stat = fileIo.statSync(directPath);
      if (directStat.isFile() && directStat.size > 0) {
        return { path: directPath, size: directStat.size };
      }
    } catch (_e) {
    }

    let candidates: DownloadedFileCandidate[] = [];
    this.collectDownloadedFiles(root, candidates, 0);
    if (candidates.length <= 0) {
      throw new Error('downloaded source file is missing');
    }
    candidates.sort((left: DownloadedFileCandidate, right: DownloadedFileCandidate) => right.size - left.size);
    if (candidates[0].size <= 0) {
      throw new Error('downloaded source file is empty');
    }
    return candidates[0];
  }

  collectDownloadedFiles(path: string, candidates: DownloadedFileCandidate[], depth: number): void {
    if (depth > 32) return;
    let stat: fileIo.Stat = fileIo.statSync(path);
    if (stat.isDirectory()) {
      fileIo.listFileSync(path).forEach((name: string) => {
        if (!name.endsWith('.digest')) {
          this.collectDownloadedFiles(`${path}/${name}`, candidates, depth + 1);
        }
      });
      return;
    }
    if (stat.isFile()) {
      candidates.push({ path: path, size: stat.size });
    }
  }

  copyDownloadedFileToDestination(sourcePath: string, destinationUri: string): number {
    let source: fileIo.File | undefined = undefined;
    let destination: fileIo.File | undefined = undefined;
    try {
      this.transferTrace?.event('open_source');
      source = fileIo.openSync(sourcePath, fileIo.OpenMode.READ_ONLY);
      let sourceSize: number = fileIo.statSync(source.fd).size;
      if (sourceSize <= 0) {
        throw new Error('downloaded source file is empty');
      }
      this.transferTrace?.event('open_target', { source_bytes: sourceSize });
      destination = fileIo.openSync(
        destinationUri, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      this.transferTrace?.event('copy');
      fileIo.copyFileSync(source.fd, destination.fd);
      fileIo.fsyncSync(destination.fd);
      let destinationSize: number = fileIo.statSync(destination.fd).size;
      this.transferTrace?.event('verify', { source_bytes: sourceSize, written_bytes: destinationSize });
      if (destinationSize !== sourceSize) {
        throw new Error(`saved file size mismatch source=${sourceSize} destination=${destinationSize}`);
      }
      return destinationSize;
    } finally {
      if (destination !== undefined) {
        fileIo.closeSync(destination);
      }
      if (source !== undefined) {
        fileIo.closeSync(source);
      }
    }
  }

  logDownloadExportError(name: string, error: Object): void {
    this.transferTrace?.fail(error);
    RustDeskNapi.appendDiagnosticLog(
      'file-download',
      `export_error kind=${name === 'archive' ? 'archive' : 'single-file'} code=${OperationDiagnostic.errorCode(error)}`
    );
  }

  cleanupPendingDownloadFiles(): void {
    let root: string = this.pendingDownloadRoot;
    let archivePath: string = this.pendingDownloadArchivePath;
    this.pendingDownloadRoot = '';
    this.pendingDownloadDestinationUri = '';
    this.pendingDownloadItems = [];
    this.pendingDownloadSingleFile = false;
    this.pendingDownloadAsArchive = false;
    this.pendingDownloadArchivePath = '';
    if (root.length > 0) {
      this.removeSandboxTree(root);
    }
    if (archivePath.length > 0) {
      try {
        fileIo.unlinkSync(archivePath);
      } catch (_e) {
      }
    }
  }

  removeSandboxTree(path: string): void {
    try {
      let stat: fileIo.Stat = fileIo.statSync(path);
      if (stat.isDirectory()) {
        fileIo.listFileSync(path).forEach((name: string) => {
          this.removeSandboxTree(`${path}/${name}`);
        });
        fileIo.rmdirSync(path);
      } else {
        fileIo.unlinkSync(path);
      }
    } catch (_e) {
    }
  }

  startPendingFileUpload(): void {
    if (this.pendingUploadPath.length === 0 || this.pendingUploadName.length === 0) return;
    this.uploadQueueDirectory = this.remoteDirectoryPath;
    let uploadSize: number = 0;
    let folder: boolean = false;
    try {
      folder = fileIo.statSync(this.pendingUploadPath).isDirectory();
      uploadSize = folder ? this.uploadFolderBytes : fileIo.statSync(this.pendingUploadPath).size;
    } catch (_e) {
    }
    this.beginFileTransferHistory(
      'upload', this.pendingUploadName, folder ? '文件夹' : this.fileTypeFromName(this.pendingUploadName),
      folder ? this.uploadFolderFiles : 1, uploadSize);
    let result: number = RustDeskNapi.startFileUpload(
      this.pendingUploadPath,
      this.pendingUploadName,
      this.remoteDirectoryPath
    );
    if (result !== 0) {
      this.finishFileTransferHistory('failed', `无法启动发送任务 (${result})`);
      this.showFileToast(`发送文件失败 (${result})`);
      return;
    }
    this.transferActive = true;
    RemoteSessionBackgroundTask.setDataTransferActive(true);
    this.transferDirection = 'upload';
    this.resetTransferTracking(1);
    this.closeRemoteFileBrowser(false);
    this.showFileToast('文件开始传输');
  }

  resetTransferTracking(totalItems: number): void {
    this.transferPhase = 'starting';
    this.transferIgnoredDirection = false;
    this.transferProgress = 0;
    this.transferTransferredBytes = 0;
    this.transferTotalBytes = 0;
    this.transferSpeedBytesPerSecond = 0;
    this.transferCompletedItems = 0;
    this.transferTotalItems = totalItems;
    this.transferCancelling = false;
    this.lastTransferSampleAt = Date.now();
    this.lastTransferSampleBytes = 0;
  }

  beginFileTransferHistory(direction: string, displayName: string, fileType: string,
    itemCount: number, estimatedBytes: number): void {
    this.transferTrace?.end('cancelled');
    this.transferTrace = new OperationDiagnostic('file-transfer', 'transfer');
    this.transferTrace.event('queued', { upload: direction === 'upload', items: itemCount, bytes: estimatedBytes });
    this.transferLastDiagnosticAt = Date.now();
    this.transferTransferredBytes = 0;
    this.transferTotalBytes = 0;
    this.transferHistoryStartedAt = Date.now();
    this.transferHistoryDirection = direction;
    this.transferHistoryDisplayName = displayName;
    this.transferHistoryFileType = fileType;
    this.transferHistoryItemCount = itemCount;
    this.transferHistoryEstimatedBytes = estimatedBytes;
  }

  finishFileTransferHistory(status: string, error: string): void {
    if (this.transferHistoryStartedAt <= 0) return;
    if (status === 'completed' || status === 'cancelled') {
      this.transferTrace?.end(status, { bytes: this.transferTransferredBytes, items: this.transferCompletedItems });
    } else {
      this.transferTrace?.fail(new Error(error), { bytes: this.transferTransferredBytes, items: this.transferCompletedItems });
    }
    let finishedAt: number = Date.now();
    let durationMs: number = Math.max(1, finishedAt - this.transferHistoryStartedAt);
    let totalBytes: number = Math.max(
      this.transferHistoryEstimatedBytes, this.transferTotalBytes, this.transferTransferredBytes);
    let record: FileTransferHistoryRecord = {
      id: `${this.transferHistoryStartedAt}-${finishedAt}`,
      direction: this.transferHistoryDirection,
      peerId: this.connectedPeerId,
      displayName: this.transferHistoryDisplayName,
      fileType: this.transferHistoryFileType,
      totalBytes: totalBytes,
      itemCount: Math.max(1, this.transferHistoryItemCount),
      startedAt: this.transferHistoryStartedAt,
      finishedAt: finishedAt,
      durationMs: durationMs,
      averageSpeed: totalBytes > 0 ? totalBytes * 1000 / durationMs : 0,
      status: status,
      error: error
    };
    FileTransferHistoryService.add(record);
    this.transferHistoryStartedAt = 0;
    this.transferHistoryDisplayName = '';
    this.transferHistoryFileType = '';
    this.transferHistoryItemCount = 0;
    this.transferHistoryEstimatedBytes = 0;
  }

  fileTypeFromName(name: string): string {
    let extension: string = this.remoteFileExtension(name);
    return extension.length > 0 ? `${extension.toUpperCase()} 文件` : '文件';
  }

  cancelActiveFileTransfer(): void {
    if (!this.transferActive || this.transferCancelling) return;
    let result: number = RustDeskNapi.cancelFileTransfer();
    this.transferTrace?.event('cancel_requested', { result: result });
    if (result !== 0) {
      this.showFileToast(`无法取消文件传输 (${result})`);
      return;
    }
    this.transferCancelling = true;
    RustDeskNapi.appendDiagnosticLog('file-transfer', `cancel_requested direction=${this.transferDirection}`);
  }

  closeRemoteFileBrowser(removePendingFile: boolean): void {
    this.showRemoteFileBrowser = false;
    this.remoteDirectoryLoading = false;
    this.selectedRemoteDownloads = [];
    if (this.remoteDirectoryTimer !== -1) {
      clearTimeout(this.remoteDirectoryTimer);
      this.remoteDirectoryTimer = -1;
    }
    if (removePendingFile) {
      this.clearUploadQueue();
      this.cleanupPendingUploadFile();
      this.pendingUploadName = '';
    }
  }

  pollFileTransferStatus(): void {
    if (!this.transferActive) return;
    let raw: string = RustDeskNapi.getFileTransferStatus();
    if (raw.length === 0) return;
    try {
      let status: FileTransferStatus = JSON.parse(raw) as FileTransferStatus;
      // The UI owns the selected operation. An unrelated/late native response
      // must not turn an upload into a download (or trigger a local export).
      if (status.direction && status.direction !== this.transferDirection) {
        if (!this.transferIgnoredDirection) {
          this.transferIgnoredDirection = true;
          this.transferTrace?.event('stale', { upload: this.transferDirection === 'upload' });
        }
        return;
      }
      if (status.state !== this.transferPhase) {
        this.transferPhase = status.state;
        const step: string = status.state === 'waiting_confirmation' ? 'waiting_confirmation' :
          status.state === 'completed' ? 'verify' : status.state === 'transferring' ? 'progress' :
          status.state === 'failed' ? 'rejected' : status.state === 'cancelled' ? 'cancel_requested' : 'started';
        this.transferTrace?.event(step, { upload: this.transferDirection === 'upload',
          bytes: status.transferred, source_bytes: status.total, items: status.completedItems ?? 0 });
      }
      this.updateTransferMetrics(status);
      this.transferProgress = status.total > 0 ? Math.min(100, status.transferred * 100 / status.total) : 0;
      if (status.state === 'completed') {
        this.transferActive = false;
        RemoteSessionBackgroundTask.setDataTransferActive(false);
        this.transferCancelling = false;
        this.transferSpeedBytesPerSecond = 0;
        this.transferProgress = 100;
        if (this.transferDirection === 'download') {
          this.showFileToast(this.pendingDownloadAsArchive ?
            '取回完成，正在生成 ZIP 文件' : '取回完成，正在保存到所选位置');
          this.exportDownloadedItems();
        } else {
          this.finishFileTransferHistory('completed', '');
          this.cleanupPendingUploadFile();
          this.pendingUploadName = '';
          const next = this.uploadQueue.shift();
          if (next) {
            this.pendingUploadPath = next.path;
            this.pendingUploadName = next.name;
            this.remoteDirectoryPath = this.uploadQueueDirectory;
            this.startPendingFileUpload();
            return;
          }
          this.showFileToast('文件传输完成');
        }
      } else if (status.state === 'failed') {
        this.clearUploadQueue();
        this.transferActive = false;
        RemoteSessionBackgroundTask.setDataTransferActive(false);
        this.transferCancelling = false;
        this.transferSpeedBytesPerSecond = 0;
        this.finishFileTransferHistory('failed', status.error.length > 0 ? status.error : '文件传输失败');
        if (this.transferDirection === 'download') {
          this.cleanupPendingDownloadFiles();
        }
        this.showFileToast(status.error.length > 0 ? `文件传输失败：${status.error}` : '文件传输失败');
      } else if (status.state === 'cancelled') {
        this.clearUploadQueue();
        this.transferActive = false;
        RemoteSessionBackgroundTask.setDataTransferActive(false);
        this.transferCancelling = false;
        this.transferSpeedBytesPerSecond = 0;
        this.finishFileTransferHistory('cancelled', '用户取消了文件传输');
        if (this.transferDirection === 'download') {
          this.cleanupPendingDownloadFiles();
        } else {
          this.cleanupPendingUploadFile();
          this.pendingUploadName = '';
        }
        this.showFileToast('文件传输已取消');
      }
    } catch (_e) {
    }
  }

  updateTransferMetrics(status: FileTransferStatus): void {
    let now: number = Date.now();
    if (now - this.transferLastDiagnosticAt >= 10000) {
      this.transferLastDiagnosticAt = now;
      this.transferTrace?.event('progress', { bytes: status.transferred, source_bytes: status.total,
        items: status.completedItems ?? 0, bytes_per_second: Math.round(this.transferSpeedBytesPerSecond) });
    }
    let elapsed: number = now - this.lastTransferSampleAt;
    if (status.transferred < this.lastTransferSampleBytes) {
      this.lastTransferSampleBytes = status.transferred;
      this.lastTransferSampleAt = now;
      this.transferSpeedBytesPerSecond = 0;
    } else if (elapsed >= 500) {
      let delta: number = status.transferred - this.lastTransferSampleBytes;
      let instantSpeed: number = delta * 1000 / elapsed;
      this.transferSpeedBytesPerSecond = this.transferSpeedBytesPerSecond > 0 ?
        this.transferSpeedBytesPerSecond * 0.4 + instantSpeed * 0.6 : instantSpeed;
      this.lastTransferSampleBytes = status.transferred;
      this.lastTransferSampleAt = now;
    }
    this.transferTransferredBytes = status.transferred;
    this.transferTotalBytes = status.total;
    this.transferCompletedItems = status.completedItems ?? 0;
    this.transferTotalItems = status.totalItems ?? this.transferTotalItems;
  }

  showFileToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: translate(message, this.uiLanguage), duration: 2500 });
    } catch (_e) {
    }
  }

  sendControlKey(code: number): void {
    ConnectionService.sendKeyEvent(code, 2);
  }

  async checkInsecureFallback(): Promise<void> {
    const scope = ConnectionService.insecureConsentScope();
    if (!scope) {
      this.connectionError = '服务器配置或账号已改变，请返回首页重新连接';
      return;
    }
    let remembered: boolean = false;
    try {
      if (!ConnectionService.requiresExplicitDiscoveryConsent()) {
        remembered = await InsecureConsentStore.has(getContext(this) as common.UIAbilityContext, scope);
      }
    }
    catch (_error) { remembered = false; }
    if (!this.remotePageVisible || this.isLeavingAfterDisconnect) return;
    if (!ConnectionService.isInsecureConsentScopeCurrent(scope)) {
      this.insecureFallbackPromptShown = false;
      return;
    }
    if (remembered) {
      RustDeskNapi.appendDiagnosticLog('connection-security', `insecure_grant_used reason=${scope.reason}`);
      this.continueInsecureConnection(scope, true);
      return;
    }
    this.showInsecureFallbackPrompt(scope);
  }

  showInsecureFallbackPrompt(scope: InsecureConsentScope): void {
    const direct: boolean = scope.reason === INSECURE_DIRECT_ENDPOINT;
    const missingSignature: boolean = scope.reason === INSECURE_MISSING_SIGNATURE;
    const title: string = direct ? '直连未加密' : (missingSignature ? '无法验证远端身份' : '服务器密钥不正确');
    const message: string = direct ?
      '直接通过 IP 或域名连接无法验证远端身份，且连接未加密。屏幕、输入和文件可能被窃听或篡改。仅在信任网络及远端设备时继续。' :
      (missingSignature ? '本次连接未获取到远端身份签名，无法建立加密连接。继续将无法验证远端身份，屏幕、输入和文件可能被窃听或篡改。' :
        '无法验证自建服务器密钥。继续将无法验证远端身份，屏幕、输入和文件可能被窃听或篡改。');
    this.insecureFallbackController = new CustomDialogController({
      builder: InsecureConnectionDialog({ title: title, message: message,
        canRemember: !ConnectionService.requiresExplicitDiscoveryConsent(),
        onCancel: () => {
          if (!this.remotePageVisible || this.isLeavingAfterDisconnect ||
            !ConnectionService.isInsecureConsentScopeCurrent(scope)) return;
          RustDeskNapi.appendDiagnosticLog('connection-security', 'user_rejected_insecure_fallback');
          this.disconnectSession();
        },
        onContinue: (remember: boolean) => { this.acceptInsecureConnection(scope, remember); } }),
      autoCancel: false, customStyle: true, alignment: DialogAlignment.Center,
    });
    this.insecureFallbackController.open();
  }

  async acceptInsecureConnection(scope: InsecureConsentScope, remember: boolean): Promise<void> {
    if (!this.remotePageVisible || !ConnectionService.isInsecureConsentScopeCurrent(scope)) return;
    if (remember && !ConnectionService.requiresExplicitDiscoveryConsent()) {
      let saved: boolean = false;
      try {
        saved = await InsecureConsentStore.remember(getContext(this) as common.UIAbilityContext, scope,
          () => this.remotePageVisible && !this.isLeavingAfterDisconnect &&
            ConnectionService.isInsecureConsentScopeCurrent(scope));
      } catch (_error) { saved = false; }
      RustDeskNapi.appendDiagnosticLog('connection-security', `insecure_grant_saved=${saved} reason=${scope.reason}`);
      if (!saved && this.remotePageVisible) this.showFileToast('免提醒保存失败，本次仍可继续');
    }
    if (!this.remotePageVisible || this.isLeavingAfterDisconnect ||
      !ConnectionService.isInsecureConsentScopeCurrent(scope)) return;
    this.continueInsecureConnection(scope, false);
  }

  continueInsecureConnection(scope: InsecureConsentScope, remembered: boolean): void {
    this.connectionError = '';
    this.connectionStatus = ConnectionStatus.CONNECTING;
    if (ConnectionService.retryWithoutEncryption(scope.reason, remembered)) {
      // A different failure on the new attempt needs its own warning.
      this.insecureFallbackPromptShown = false;
    } else {
      this.connectionStatus = ConnectionStatus.FAILED;
      this.connectionError = ConnectionService.getLastConnectionError();
    }
  }

  async retrySession(): Promise<void> {
    if (this.isLeavingAfterDisconnect || ConnectionService.isReconnecting()) return;
    const generation = ++this.retryRequestGeneration;
    this.connectionError = '';
    this.reconnecting = true;
    this.reconnectAttempt = 0;
    this.connectionStatus = ConnectionStatus.CONNECTING;
    this.insecureFallbackPromptShown = false;
    this.directLoginStartedAt = 0;
    this.releaseHeldMouseButtons('manual_retry');
    this.releaseRemoteNavigationKeys('manual_retry');
    this.rememberDisplayForReconnect();
    this.resetRemoteViewportForSession();
    this.displayStateInitialized = false;
    let started: boolean = false;
    try {
      started = await ConnectionService.retryCurrentSession();
    } catch (_error) {
      RustDeskNapi.appendDiagnosticLog('connection-recovery', 'manual_retry_failed reason=client_error');
    }
    if (generation !== this.retryRequestGeneration || !this.remotePageVisible || this.isLeavingAfterDisconnect) return;
    if (!started) {
      this.reconnecting = false;
      this.connectionStatus = ConnectionStatus.FAILED;
      this.connectionError = ConnectionService.getLastConnectionError() || '重新连接失败，请重试';
    }
  }

  requestDisconnect(): void {
    if (this.isLeavingAfterDisconnect || this.pipDisconnectPending || this.disconnectConfirmationVisible) return;
    if (this.pendingKeyboardText.length > 0) { this.showPendingKeyboardTextDialog(); return; }
    if (this.connectionStatus !== ConnectionStatus.CONNECTED && !ConnectionService.isReconnecting() &&
      !this.transferActive && !this.uploadStaging && !this.recordingActive) {
      this.disconnectSession();
      return;
    }
    const epoch = ++this.disconnectConfirmationEpoch;
    this.disconnectConfirmationVisible = true;
    RustDeskNapi.appendDiagnosticLog('remote-page', 'disconnect_confirmation_shown');
    const cancel = (): void => {
      if (epoch !== this.disconnectConfirmationEpoch) return;
      this.disconnectConfirmationVisible = false;
      RustDeskNapi.appendDiagnosticLog('remote-page', 'disconnect_confirmation_cancelled');
    };
    try {
      this.getUIContext().showAlertDialog({
        title: translate('断开远程连接', this.uiLanguage),
        message: translate('是否断开当前远程连接？正在进行的文件传输和录像也会停止。', this.uiLanguage),
        autoCancel: true,
        cancel: cancel,
        primaryButton: { value: translate('继续远控', this.uiLanguage), action: cancel },
        secondaryButton: { value: translate('断开连接', this.uiLanguage), fontColor: RustDeskTheme.ERROR, action: () => {
          if (epoch !== this.disconnectConfirmationEpoch || !this.remotePageVisible) return;
          this.disconnectConfirmationVisible = false;
          this.disconnectConfirmationEpoch++;
          RustDeskNapi.appendDiagnosticLog('remote-page', 'disconnect_confirmation_accepted');
          this.disconnectSession();
        } }
      });
    } catch (_error) {
      this.disconnectConfirmationVisible = false;
      RustDeskNapi.appendDiagnosticLog('remote-page', 'disconnect_confirmation_unavailable');
      // A failed confirmation UI must not disconnect the live session.
    }
  }

  disconnectSession(): void {
    if (this.pipDisconnectPending) return;
    if (this.pipSurfaceOwned && this.pictureInPicture) {
      this.pipDisconnectPending = true;
      this.pictureInPicture.dispose().finally(() => {
        this.pipSurfaceOwned = false;
        this.pipPhase = 'idle';
        this.pipDisconnectPending = false;
        this.disconnectSession();
      });
      return;
    }
    if (this.isLeavingAfterDisconnect) {
      return;
    }
    this.isLeavingAfterDisconnect = true;
    this.clearPeerPasswordInput();
    this.retryRequestGeneration++;
    this.disconnectConfirmationEpoch++;
    this.disconnectConfirmationVisible = false;
    this.stopDesktopWindowTracking();
    if (this.transferHistoryStartedAt > 0) {
      this.finishFileTransferHistory('cancelled', '远控连接已断开');
    }
    this.stopEdgeAutoPan();
    this.releaseHeldMouseButtons('disconnect');
    this.releaseRemoteNavigationKeys('disconnect');
    ConnectionService.releaseModifiers();
    this.restoreFullscreenOnLeave();
    this.restoreImmersiveWindowOnLeave();
    this.resetControlMenuAnimation();
    if (this.statusTimer !== -1) {
      clearTimeout(this.statusTimer);
      this.statusTimer = -1;
    }
    this.stopFramePolling();
    if (this.surfaceRebindTimer !== -1) {
      clearTimeout(this.surfaceRebindTimer);
      this.surfaceRebindTimer = -1;
    }
    this.hasVideo = false;
    this.showRemoteSurface = false;
    this.surfaceEpoch += 1;
    this.connectionStatus = ConnectionStatus.DISCONNECTED;
    this.showKeyboardPanel = false;
    this.restoreKeyboardAvoidMode();
    this.showMobileActions = false;
    this.isPeerAndroid = false;
    this.showCursor = false;
    this.pointerOverRemoteViewport = false;
    this.setSystemPointerHidden(false);
    this.stopClipboardSync();
    this.clearLongPressTimer();
    this.clearTapTimer();
    this.pinchStartDistance = 0;
    this.isPinching = false;
    RustDeskNapi.setSurfaceId('');
    ConnectionService.disconnect();
    // XComponent owns a separate native surface layer. Let ArkUI remove that
    // layer before starting the router transition, otherwise the old video
    // surface can remain above the connection page for one animation frame.
    setTimeout(() => {
      try {
        router.back();
      } catch (_e) {
        this.isLeavingAfterDisconnect = false;
      }
    }, 80);
  }

  refreshPcClipboardPermission(): void {
    if (RustDeskNapi.pcObserver) return;
    if (!this.isPcDevice()) return;
    let state: string = 'undeclared';
    try {
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_REQUESTED_PERMISSION);
      for (let i = 0; i < info.reqPermissionDetails.length; i++) {
        if (info.reqPermissionDetails[i].name === 'ohos.permission.READ_PASTEBOARD') {
          state = info.permissionGrantStates[i] === bundleManager.PermissionGrantState.PERMISSION_GRANTED ?
            'granted' : 'needs_grant';
          break;
        }
      }
    } catch (_e) {
      state = 'unavailable';
    }
    if (this.pcClipboardPermission !== state) {
      this.pcClipboardPermission = state;
      RustDeskNapi.appendDiagnosticLog('clipboard-sync', 'permission=' + state);
    }
  }

  async requestPcClipboardPermission(): Promise<void> {
    if (!this.isPcDevice() || !this.clipboardCanAccess() || this.pcClipboardRequestPending ||
      this.pcClipboardPermission !== 'needs_grant') return;
    const generation: number = this.clipboardGeneration;
    const context = getContext(this) as common.UIAbilityContext;
    this.pcClipboardRequestPending = true;
    try {
      await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context, ['ohos.permission.READ_PASTEBOARD']);
    } catch (_e) {
      RustDeskNapi.appendDiagnosticLog('clipboard-sync', 'permission=request_failed');
    } finally {
      this.pcClipboardRequestPending = false;
    }
    if (generation !== this.clipboardGeneration || !this.clipboardCanAccess()) return;
    this.refreshPcClipboardPermission();
    if (this.pcClipboardPermission === 'needs_grant') {
      this.showFileToast('请在系统「隐私与安全」允许读取剪贴板，或使用手动同步');
    } else {
      this.requestClipboardPoll();
    }
  }

  toggleClipboardSync(): void {
    if (this.clipboardSyncEnabled) {
      this.stopClipboardSync();
    } else {
      this.startClipboardSync();
    }
  }

  startClipboardSync(): void {
    if (!this.clipboardMonitor.current || this.clipboardPageHidden) return;
    if (RustDeskNapi.pcObserver) {
      this.clipboardSyncEnabled = false;
      this.showFileToast('仅观看时不共享剪贴板');
      return;
    }
    this.pauseClipboardSync();
    // A copy made while sharing was switched off is not a new user action.
    if (this.isPcDevice()) RustDeskNapi.takeRemoteClipboardText();
    this.clipboardSyncEnabled = true;
    if (this.connectionStatus === ConnectionStatus.CONNECTED) {
      this.ensureClipboardSyncRunning();
    }
  }

  stopClipboardSync(): void {
    this.clipboardSyncEnabled = false;
    this.pauseClipboardSync();
  }

  pauseClipboardSync(): void {
    if (this.desktopPaste) this.desktopPaste.keys = [];
    this.desktopPaste = undefined;
    this.clipboardWriteBase = -1;
    this.clipboardGeneration++;
    this.clipboardMonitor.stop();
    this.clipboardWakePending = false;
    this.clipboardSession = -1;
    this.clipboardPermissionRevision = -1;
    this.clipboardInactiveAt = 0;
    this.clipboardRemoteRevision = 0;
    this.clipboardRemoteAt = 0;
    this.clipboardWriteSequence = -1;
    this.clipboardRemoteDiagnostic = '';
    this.clipboardChangeRevision++;
    this.clipboardObservedSequence = -1;
    this.clipboardStartSequence = -1;
    this.clipboardInitialUploadSuppressed = false;
    this.clipboardLastUnavailableSequence = -1;
    this.clipboardTextTicket = 0;
    this.clipboardCopyOrdinal = 0;
    this.clipboardTextSynchronized = false;
    this.clipboardLastLocalSequence = -1;
    this.clipboardPasteBusy = false;
    this.desktopPasteWorker = false;
    this.clipboardWriteInFlight = false;
    this.clipboardPasteKeyHeld = false;
    this.clipboardCopyKeyHeld = false;
    this.clipboardCopyReleaseAt = 0;
    this.clipboardPasteReleaseAt = 0;
    this.clipboardPastePressSequence = -1;
    this.clipboardLastLocalWasFile = false;
    this.clipboardFileOfferSequence = -1;
    this.clipboardFileAutoPublishSequence = -1;
    this.clipboardFileAutoPublishRevision = -1;
    this.clipboardFilePublishedUris = [];
    this.clipboardFileWriting = false;
    if (this.clipboardMonitor.current && this.fileClipboardStatus.enabled) {
      RustDeskNapi.fileClipboardCommand(FileClipboardCommand.DISABLE, '', this.fileClipboardStatus.session);
      this.fileClipboardStatus = new FileClipboardStatus();
    }
    this.clipboardPolling = false;
    this.clipboardPollRequested = false;
    this.clipboardPendingRemoteText = '';
    this.lastLocalClipboardText = '';
    this.clipboardBaselineInitialized = false;
    if (this.clipboardTimer !== -1) {
      clearTimeout(this.clipboardTimer);
      this.clipboardTimer = -1;
    }
  }

  ensureClipboardSyncRunning(): void {
    if (RustDeskNapi.pcObserver || !this.clipboardSyncEnabled || !this.clipboardMonitor.current ||
      this.clipboardPageHidden || !this.remotePageVisible || this.isLeavingAfterDisconnect) return;
    const pc: boolean = this.isPcDevice();
    const status: FileClipboardStatus = RustDeskNapi.getFileClipboardStatus();
    const session: number = status.session;
    if (this.clipboardSession !== -1 && !this.clipboardScopeValid(status)) this.pauseClipboardSync();
    if (status.textBlocked) {
      this.recordClipboardDiagnostic('read', 'peer_disabled');
      return;
    }
    if (!this.clipboardMonitor.started) {
      this.refreshPcClipboardPermission();
      this.clipboardStartSequence = RustDeskNapi.getClipboardChangeCount();
      const generation: number = this.clipboardGeneration;
      this.clipboardSession = session;
      this.clipboardPermissionRevision = status.textRevision ?? 0;
      const wake = (): void => {
        if (generation !== this.clipboardGeneration || !this.clipboardSyncEnabled ||
          !this.clipboardMonitor.started || this.clipboardPageHidden ||
          !this.clipboardScopeValid(RustDeskNapi.getFileClipboardStatus())) return;
        if (!this.remotePageVisible || this.isLeavingAfterDisconnect ||
          this.connectionStatus !== ConnectionStatus.CONNECTED) return;
        if (!this.receiveClipboardSnapshot()) return;
        this.clipboardWakePending = true;
        if (!this.clipboardPolling && !this.clipboardPasteBusy && !this.clipboardFileWriting) {
          this.pollClipboardSync();
        }
      };
      const listener = (): void => {
        if (generation !== this.clipboardGeneration || !this.clipboardSyncEnabled ||
          !this.clipboardMonitor.started || this.clipboardPageHidden) return;
        const sequence: number = RustDeskNapi.getClipboardChangeCount();
        // The OS may deliver an update after the shortcut already started
        // reading this exact copy. Do not cancel that read on a late notice.
        if (sequence >= 0 && sequence === this.clipboardObservedSequence) {
          this.recordClipboardDiagnostic('read', 'duplicate_notice');
          return;
        }
        this.clipboardChangeRevision++;
        this.clipboardObservedSequence = sequence;
        if (this.clipboardCanAccess()) this.requestClipboardPoll();
      };
      this.clipboardMonitor.start(listener, pc ? wake : undefined);
    }
    if (!this.clipboardPolling && this.clipboardTimer === -1) this.scheduleClipboardPoll(100);
  }

  clipboardScopeValid(status: FileClipboardStatus): boolean {
    return this.clipboardMonitor.current && !status.textBlocked && status.session > 0 &&
      status.session === this.clipboardSession &&
      (status.textRevision ?? 0) === this.clipboardPermissionRevision;
  }

  clipboardCanAccess(): boolean {
    if (RustDeskNapi.pcObserver) return false;
    return this.remotePageVisible && !this.isLeavingAfterDisconnect && this.clipboardSyncEnabled &&
      this.clipboardMonitor.current && !this.clipboardPageHidden &&
      this.connectionStatus === ConnectionStatus.CONNECTED && !RemoteSessionBackgroundTask.isAppBackground() &&
      (!this.isPcDevice() || this.desktopWindowActive);
  }

  receiveClipboardSnapshot(): boolean {
    if (RustDeskNapi.pcObserver) return false;
    const value: string = RustDeskNapi.takeRemoteClipboardText();
    if (!value.length) return false;
    if (this.multilinePasteActive && value === this.pendingKeyboardText) {
      this.recordClipboardDiagnostic('remote', 'multiline_echo');
      return false;
    }
    // A peer may echo the most recent focus sync before or during Ctrl+V.
    // Do not start a competing OS write or invalidate the pending chord.
    if (this.clipboardTextTicket > 0 && !this.clipboardLastLocalWasFile && !this.clipboardFileWriting &&
      !this.clipboardWriteInFlight && this.clipboardPendingRemoteText.length === 0 && value === this.lastLocalClipboardText &&
      this.clipboardLastLocalSequence >= 0 && this.clipboardCanAccess() &&
      this.clipboardLastLocalSequence === RustDeskNapi.getClipboardChangeCount()) {
      const age: number = RustDeskNapi.getClipboardSendAgeMs(this.clipboardTextTicket);
      if (age >= 0 && age <= 1200) {
        this.recordClipboardDiagnostic('remote', 'same_paste_echo');
        return false;
      }
    }
    this.clipboardRemoteRevision++;
    this.clipboardRemoteAt = Date.now();
    this.clipboardPendingRemoteText = value;
    this.recordClipboardDiagnostic('remote', 'received');
    return true;
  }

  // During a quick switch to the destination app only finish an incoming
  // update. Never read local text, offer files or dispatch input while blurred.
  clipboardCanFinishReceive(): boolean {
    if (RustDeskNapi.pcObserver || !this.clipboardMonitor.current || this.clipboardPageHidden) return false;
    const elapsed: number = Date.now() - this.clipboardInactiveAt;
    return this.isPcDevice() && !this.desktopWindowActive && this.desktopWindowVisible === true &&
      this.clipboardInactiveAt > 0 && elapsed >= 0 && elapsed <= 800 &&
      this.remotePageVisible && !this.isLeavingAfterDisconnect && this.clipboardSyncEnabled &&
      this.connectionStatus === ConnectionStatus.CONNECTED && !RemoteSessionBackgroundTask.isAppBackground() &&
      !this.showRemoteFileBrowser && !this.pipSurfaceOwned;
  }

  clipboardSnapshot(): number {
    this.clipboardObservedSequence = RustDeskNapi.getClipboardChangeCount();
    return this.clipboardObservedSequence;
  }

  clipboardSnapshotValid(sequence: number, revision: number): boolean {
    return revision === this.clipboardChangeRevision &&
      (sequence < 0 || sequence === RustDeskNapi.getClipboardChangeCount());
  }

  queueClipboardText(text: string, sequence: number, phase: string): boolean {
    if (!this.clipboardCanAccess() || !this.clipboardScopeValid(RustDeskNapi.getFileClipboardStatus())) return false;
    if (sequence >= 0 && sequence !== RustDeskNapi.getClipboardChangeCount()) {
      this.recordClipboardDiagnostic('send', 'copy_changed');
      return false;
    }
    const sameCopy = sequence >= 0 && sequence === this.clipboardLastLocalSequence &&
      !this.clipboardLastLocalWasFile && text === this.lastLocalClipboardText;
    // A repeated OS notification is not a new copy. Explicit manual sync may
    // still resend it. Never deduplicate just by comparing the text.
    if (sameCopy && phase !== 'user_' && this.clipboardTextTicket > 0 &&
      RustDeskNapi.getClipboardSendAgeMs(this.clipboardTextTicket) >= -1) {
      this.recordClipboardDiagnostic('send', 'duplicate_copy');
      return true;
    }
    const started: number = Date.now();
    const ticket: number = RustDeskNapi.sendClipboardText(text);
    const queued: boolean = ticket > 0;
    this.recordClipboardDiagnostic('send', phase + (queued ? 'queued' : 'queue_failed'));
    if (queued) this.logClipboardTiming('queue', started);
    if (!queued) return false;
    if (this.isPcDevice()) {
      // Ephemeral, per-monitor counter, never the OS clipboard sequence or a content fingerprint.
      if (!sameCopy || !this.clipboardCopyOrdinal) this.clipboardCopyOrdinal++;
      const source: string = phase === 'paste_' ? 'shortcut' : phase === 'user_' ? 'manual' :
        phase === 'retry_' ? 'recheck' : 'auto';
      RustDeskNapi.appendDiagnosticLog('clipboard-sync', `source=${source} copy=${this.clipboardCopyOrdinal}`);
    }
    // A paste can beat the focus poll. Do not let a value that was already
    // waiting in the native inbox replace the user's just-sent copy.
    if (phase === 'paste_' || phase === 'user_') RustDeskNapi.takeRemoteClipboardText();
    this.clipboardTextTicket = ticket;
    this.clipboardTextSynchronized = false;
    this.clipboardPendingRemoteText = '';
    this.lastLocalClipboardText = text;
    this.clipboardBaselineInitialized = true;
    this.clipboardLastLocalWasFile = false;
    this.clipboardLastLocalSequence = sequence;
    this.clipboardFileOfferSequence = -1;
    return true;
  }

  recordClipboardDiagnostic(kind: string, state: string): void {
    let previous: string = '';
    if (kind === 'remote') { previous = this.clipboardRemoteDiagnostic; this.clipboardRemoteDiagnostic = state; }
    else if (kind === 'read') { previous = this.clipboardReadDiagnostic; this.clipboardReadDiagnostic = state; }
    else if (kind === 'write') { previous = this.clipboardWriteDiagnostic; this.clipboardWriteDiagnostic = state; }
    else if (kind === 'paste') { previous = this.clipboardPasteDiagnostic; this.clipboardPasteDiagnostic = state; }
    else { previous = this.clipboardSendDiagnostic; this.clipboardSendDiagnostic = state; }
    if (previous !== state) RustDeskNapi.appendDiagnosticLog('clipboard-sync', `${kind}=${state}`);
  }

  requestClipboardPoll(): void {
    if (!this.clipboardMonitor.started || this.clipboardPageHidden ||
      !this.clipboardSyncEnabled || this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    if (this.clipboardPolling) { this.clipboardPollRequested = true; return; }
    this.scheduleClipboardPoll(this.clipboardWakePending ? 0 : 50);
  }

  scheduleClipboardPoll(delayMs: number): void {
    if (this.clipboardTimer !== -1) {
      clearTimeout(this.clipboardTimer);
    }
    this.clipboardTimer = setTimeout(() => {
      this.pollClipboardSync();
    }, delayMs);
  }

  get clipboardShortcutActive(): boolean {
    return this.clipboardCopyKeyHeld || this.clipboardPasteKeyHeld || this.clipboardPasteBusy;
  }

  // Local overlays can consume key-up. A reset can lose it altogether. Clear
  // the held flags and invalidate all pending input. Keep the worker until
  // its read/file cleanup drains; focus alone must never schedule a paste.
  cancelClipboardShortcut(): void {
    if (this.desktopPaste) {
      this.desktopPaste.keys = [];
      this.desktopPaste = undefined;
      this.recordClipboardDiagnostic('paste', 'cancelled');
    }
    this.clipboardChangeRevision++;
    this.clipboardCopyKeyHeld = false;
    this.clipboardPasteKeyHeld = false;
    this.clipboardCopyReleaseAt = 0;
    this.clipboardPasteReleaseAt = 0;
    this.clipboardPastePressSequence = -1;
  }

  handlePcClipboardPasteKey(hid: number, action: number, source: string, eventModifiers?: number): boolean {
    if (RustDeskNapi.pcObserver) return false;
    if ((hid !== 0x19 && hid !== 0x06) || !this.isPcDevice()) return false;
    // A late key-down must not fall through to the raw HID path on a retired
    // page. Still allow key-up for any physical key forwarded before hiding.
    if (action === 0 && (this.clipboardPageHidden || !this.clipboardMonitor.current)) return true;
    // A Mac Map-mode key uses the current hardware flags, not the modifier
    // snapshot. Keep Cmd+C atomic too. Do not turn a terminal Ctrl+C into Copy.
    if (hid === 0x06) {
      if (action === 1) {
        if (!this.clipboardCopyKeyHeld) {
          return source !== this.clipboardCopyReleaseSource && Date.now() - this.clipboardCopyReleaseAt < 100;
        }
        this.clipboardCopyKeyHeld = false;
        this.clipboardCopyReleaseAt = Date.now();
        this.clipboardCopyReleaseSource = source;
        return true;
      }
      if (this.clipboardCopyKeyHeld) return true;
      if (action !== 0 || !this.clipboardCanAccess() || this.showRemoteFileBrowser || this.pipSurfaceOwned ||
        (RustDeskNapi.getInputCapabilities() & 8) === 0 ||
        ConnectionService.getClipboardShortcutModifiers(eventModifiers) !== 8) return false;
      if (source !== this.clipboardCopyReleaseSource && Date.now() - this.clipboardCopyReleaseAt < 100) return true;
      if (this.desktopPaste) this.cancelClipboardShortcut();
      this.clipboardCopyReleaseAt = 0;
      this.clipboardCopyKeyHeld = true;
      const sent: boolean = RustDeskNapi.sendPrintableShortcutKey(67, 8) === 0;
      this.recordClipboardDiagnostic('remote', sent ? 'copy_requested' : 'copy_request_failed');
      return true;
    }
    if (action === 1) {
      if (this.clipboardPasteKeyHeld) {
        this.clipboardPasteKeyHeld = false;
        this.clipboardPasteReleaseAt = Date.now();
        this.clipboardPasteReleaseSource = source;
        return true;
      }
      return source !== this.clipboardPasteReleaseSource && Date.now() - this.clipboardPasteReleaseAt < 100;
    }
    if (this.clipboardPasteKeyHeld) return true; // native/Ark duplicate or key repeat
    const modifiers: number = ConnectionService.getClipboardShortcutModifiers(eventModifiers);
    if (action !== 0 || modifiers === 0 || !this.clipboardCanAccess() ||
      this.showRemoteFileBrowser || this.pipSurfaceOwned) return false;
    // Compare the versions at key-down, not key-up: the clipboard can change
    // while V is held. A peer write or an unknown version is not a new copy.
    const sequence: number = RustDeskNapi.getClipboardChangeCount();
    const sinceRelease: number = Date.now() - this.clipboardPasteReleaseAt;
    if (source !== this.clipboardPasteReleaseSource && this.clipboardPasteReleaseAt > 0 &&
      sinceRelease >= 0 && sinceRelease < 100) {
      if (sequence < 0 || this.clipboardPastePressSequence < 0 || sequence === this.clipboardPastePressSequence ||
        this.clipboardWriteInFlight || sequence === this.clipboardWriteSequence) {
        this.recordClipboardDiagnostic('paste', 'duplicate_route');
        return true;
      }
      this.recordClipboardDiagnostic('paste', 'cross_route_new_copy');
    }
    this.clipboardPastePressSequence = sequence;
    this.clipboardPasteReleaseAt = 0;
    this.clipboardPasteKeyHeld = true;
    this.syncBeforeDesktopPaste(modifiers, sequence);
    return true;
  }

  desktopPasteContextValid(generation: number, revision: number, session: number): boolean {
    return generation === this.clipboardGeneration && revision === this.clipboardChangeRevision &&
      this.clipboardCanAccess() && !this.controlMenu && !this.pipSurfaceOwned &&
      !this.showKeyboardPanel && !this.showRemoteFileBrowser && !this.showCommunicationPanel &&
      session === this.clipboardSession && this.clipboardScopeValid(RustDeskNapi.getFileClipboardStatus());
  }

  async readBeforeDesktopPaste(explicitFiles: boolean = true): Promise<ClipboardPasteReadResult> {
    let timer: number = -1;
    try {
      const timeout: Promise<ClipboardPasteReadResult> = new Promise<ClipboardPasteReadResult>((resolve) => {
        timer = setTimeout(() => resolve({
          text: '', fileUris: [], containsFiles: false, failed: true, code: -1
        }), 500);
      });
      const allowFiles: boolean = explicitFiles && RustDeskNapi.getFileClipboardStatus().enabled;
      return await Promise.race([RustDeskNapi.getClipboardTextForSyncAsync(allowFiles), timeout]);
    } finally {
      if (timer !== -1) clearTimeout(timer);
    }
  }

  async waitForClipboardTransport(ticket: number, current: () => boolean,
    fromKeyboard: boolean = false): Promise<'ready' | 'stale' | 'cancelled' | 'timeout'> {
    // No peer OS acknowledgement in RustDesk. Start the grace period at socket
    // write completion, not enqueue; an earlier focus sync may already be ready.
    const started: number = Date.now();
    const settleMs: number = 150 + Math.min(150, Math.max(0, Math.round(this.delayMs)));
    for (let poll: number = 0; poll <= 32; poll++) {
      if (!current() || (!fromKeyboard && this.clipboardTextTicket !== ticket)) return 'cancelled';
      const age: number = RustDeskNapi.getClipboardSendAgeMs(ticket);
      const elapsed: number = Date.now() - started;
      if (elapsed < 0 || elapsed > 1000 || (age === -1 && (poll === 32 || elapsed >= 700))) {
        this.logClipboardTiming('transport', started);
        return 'timeout';
      }
      if (age === -1) {
        await new Promise<void>((resolve) => setTimeout(resolve, 22));
        continue;
      }
      this.logClipboardTiming('transport', started);
      if (age < -1) return 'stale';
      if (age < settleMs) {
        await new Promise<void>((resolve) => setTimeout(resolve, settleMs - age));
      }
      if (!current() || (!fromKeyboard && this.clipboardTextTicket !== ticket)) return 'cancelled';
      if (Date.now() < started || Date.now() - started > 1100) return 'timeout';
      if (RustDeskNapi.getClipboardSendAgeMs(ticket) < 0) return 'stale';
      if (!fromKeyboard) this.clipboardTextSynchronized = true;
      return 'ready';
    }
    return 'timeout';
  }

  async prepareTextPaste(request: DesktopPasteRequest, cached: boolean, current: () => boolean): Promise<boolean> {
    // A cached delivery can be superseded between refocus and Ctrl/Cmd+V.
    // Allow one fresh read for this press, never a replay of the shortcut.
    for (let attempt = 0; attempt < 2; attempt++) {
      const ticket = this.clipboardTextTicket;
      const result = await this.waitForClipboardTransport(ticket, current);
      if (!current() || ticket !== this.clipboardTextTicket || result === 'cancelled') return false;
      if (result === 'ready') return true;
      if (result === 'timeout') {
        this.recordClipboardDiagnostic('paste', 'transport_timeout');
        break;
      }
      this.clipboardTextTicket = 0;
      this.clipboardTextSynchronized = false;
      this.recordClipboardDiagnostic('paste', 'transport_invalidated');
      if (attempt !== 0 || !cached || request.sequence < 0 || request.sequence !== this.clipboardLastLocalSequence ||
        request.sequence === this.clipboardWriteSequence || this.clipboardLastLocalWasFile ||
        this.clipboardPendingRemoteText.length || this.clipboardWriteInFlight || this.clipboardFileWriting ||
        this.pcClipboardPermission === 'needs_grant' || !this.lastLocalClipboardText.length ||
        Date.now() < request.started || Date.now() - request.started > 700 ||
        ((RustDeskNapi.getInputCapabilities() & 4) !== 0 && !this.waylandTextAllowed)) break;
      if (this.receiveClipboardSnapshot() || !current()) return false;
      const permission = this.pcClipboardPermission;
      const started = Date.now();
      const read = await this.readBeforeDesktopPaste(false);
      if (!current() || this.receiveClipboardSnapshot()) return false;
      this.logClipboardTiming('recheck', started);
      if (permission !== this.pcClipboardPermission || read.failed || read.containsFiles || read.remoteOrigin ||
        read.text !== this.lastLocalClipboardText ||
        this.clipboardTextTicket !== 0 || Date.now() - request.started > 700 || Date.now() < request.started ||
        ((RustDeskNapi.getInputCapabilities() & 4) !== 0 && !this.waylandTextAllowed)) {
        this.recordClipboardDiagnostic('paste', 'recheck_rejected');
        break;
      }
      if (!this.queueClipboardText(read.text, request.sequence, 'retry_')) break;
    }
    if (current()) this.showFileToast('剪贴板同步失败，未发送粘贴');
    return false;
  }

  async syncBeforeDesktopPaste(modifiers: number, pressSequence?: number): Promise<void> {
    if (!this.clipboardCanAccess()) return;
    if ((RustDeskNapi.getInputCapabilities() & 4) !== 0 && !this.waylandTextAllowed) {
      this.showFileToast('请先允许远端文字输入');
      return;
    }
    const generation: number = this.clipboardGeneration;
    const status: FileClipboardStatus = RustDeskNapi.getFileClipboardStatus();
    if (!this.clipboardScopeValid(status)) {
      this.recordClipboardDiagnostic('paste', status.textBlocked ? 'peer_disabled' : 'scope_changed');
      this.showFileToast(status.textBlocked ? '远端未允许剪贴板同步，未发送粘贴' : '剪贴板状态已变化，请重试');
      return;
    }
    const sequence: number = pressSequence ?? RustDeskNapi.getClipboardChangeCount();
    const active = this.desktopPaste;
    if (this.clipboardFileWriting || (this.clipboardPasteBusy && !this.desktopPasteWorker)) {
      this.recordClipboardDiagnostic('paste', 'manual_or_file_busy');
      this.showFileToast('剪贴板正在准备，请稍候');
      return;
    }
    if (active && (sequence < 0 || sequence === active.sequence || this.clipboardWriteInFlight)) {
      this.recordClipboardDiagnostic('paste', 'busy_coalesced');
      return;
    }
    // One slot per explicit shortcut. A copy alone never starts a new paste.
    // Serialise file handle cleanup and reads even when the request changes.
    const next: DesktopPasteRequest = {
      generation, session: status.session, revision: ++this.clipboardChangeRevision,
      sequence, incoming: this.clipboardRemoteRevision, started: Date.now(), modifiers, keys: []
    };
    this.clipboardObservedSequence = sequence;
    this.desktopPaste = next;
    if (this.desktopPasteWorker) {
      if (active) active.keys = [];
      this.recordClipboardDiagnostic('paste', active ? 'new_copy_replaced' : 'handoff_pending');
      return;
    }
    this.desktopPasteWorker = true;
    this.clipboardPasteBusy = true;
    try {
      while (this.desktopPaste && generation === this.clipboardGeneration) {
        const request: DesktopPasteRequest = this.desktopPaste;
        if (request !== next) this.logClipboardTiming('handoff_wait', request.started);
        await this.dispatchDesktopPaste(request);
        request.keys = [];
        if (this.desktopPaste === request) break;
      }
    } finally {
      if (generation === this.clipboardGeneration) {
        this.desktopPaste = undefined;
        this.desktopPasteWorker = false;
        this.clipboardPasteBusy = false;
        this.requestClipboardPoll();
      }
    }
  }

  // Only hold input that began behind this shortcut. A key-up belonging
  // to a previous down (notably Ctrl/Meta) must still reach the peer now.
  deferDesktopKey(keyCode: number, control: number, hid: number, action: number, source: string,
    deviceId: number, mask?: number): boolean {
    const request = this.desktopPaste;
    if (!request || this.isModifierControlCode(control) || control === 20) return false;
    const at = Date.now();
    const keys = request.keys;
    let previous: DesktopPasteKey | undefined;
    for (let i = keys.length - 1; i >= 0; i--) {
      const item = keys[i];
      if (item.keyCode === keyCode && (item.deviceId === deviceId || item.deviceId < 0 || deviceId < 0)) {
        previous = item;
        break;
      }
    }
    if (action === 1) {
      if (!previous) return false;
      if (previous.action === 1) return true;
      // Native down may only have an Ark release (or the reverse). Balance
      // the route that owns this press instead of losing its sole key-up.
      source = previous.source;
      deviceId = previous.deviceId;
    } else if (previous && previous.source !== source &&
      (previous.action === 0 || (at >= previous.at && at - previous.at < 100))) {
      // A complete native pair can arrive before its Ark duplicate. Do
      // not debounce intentional repeated strokes from the same route.
      return true;
    }
    if (keys.length >= 32 || at < request.started || at - request.started > 1600) {
      this.cancelClipboardShortcut();
      this.recordClipboardDiagnostic('paste', 'input_wait_limit');
      this.showFileToast('剪贴板正在准备，请稍候');
      return true;
    }
    if (keys.length === 0) this.recordClipboardDiagnostic('paste', 'following_input_wait');
    const modifiers = ConnectionService.getDeferredInputModifiers(mask);
    keys.push({ at, keyCode, control, hid, action, source, deviceId, modifiers, mask });
    return true;
  }

  flushDesktopPasteKeys(request: DesktopPasteRequest): void {
    const keys = request.keys;
    request.keys = [];
    if (Date.now() - request.started > 1600 || Date.now() < request.started) {
      this.recordClipboardDiagnostic('paste', 'following_input_expired');
      return;
    }
    // Never turn e.g. Shift+Enter into a plain Enter if modifiers changed
    // during the wait. Check the whole batch before publishing any down.
    const live = ConnectionService.getDeferredInputModifiers();
    if (keys.some((key: DesktopPasteKey) => key.action === 0 && key.modifiers !== live)) {
      this.recordClipboardDiagnostic('paste', 'following_modifiers_changed');
      this.showFileToast('按键状态已变化，请重新输入');
      return;
    }
    for (const key of keys) {
      if (isNavigationControlKey(key.control)) {
        this.forwardRemoteNavigationKey(key.control, key.action === 0, key.source, key.deviceId);
      } else if (key.control > 0) {
        ConnectionService.sendHardwareControlKey(key.control, key.action, key.keyCode, key.source, key.deviceId);
      } else {
        const letter: string = this.mapHarmonyKeyCodeToLetter(key.keyCode);
        if (letter.length > 0) ConnectionService.sendLetterKeyEvent(letter, key.hid, key.action, key.mask);
        else ConnectionService.sendPhysicalKeyEvent(key.hid, key.action, key.mask);
      }
    }
    this.recordClipboardDiagnostic('paste', 'following_input_sent');
  }

  async waitForDesktopClipboardWrite(request: DesktopPasteRequest): Promise<boolean> {
    // Only follow the single local OS transition caused by this peer write.
    // A failed write, another copy or an unknown sequence is not a receipt.
    const base: number = this.clipboardWriteBase;
    const start = Date.now();
    this.recordClipboardDiagnostic('paste', 'await_local_write');
    for (let i: number = 0; i < 30 && this.clipboardWriteInFlight; i++) {
      if (this.desktopPaste !== request || !this.clipboardCanAccess() ||
        this.clipboardRemoteRevision !== request.incoming || Date.now() - start >= 600) break;
      await new Promise<void>((resolve) => setTimeout(resolve, 20));
    }
    if (this.desktopPaste !== request) return false;
    this.logClipboardTiming('local_write_wait', start);
    if (this.clipboardWriteInFlight || Date.now() < start || Date.now() - start > 650) {
      this.recordClipboardDiagnostic('paste', 'write_timeout');
      if (this.clipboardCanAccess()) this.showFileToast('剪贴板正在同步，请再按一次粘贴');
      return false;
    }
    const after = RustDeskNapi.getClipboardChangeCount();
    const ownNotice = this.clipboardObservedSequence === after &&
      this.clipboardChangeRevision === request.revision + 1;
    if (base < 0 || after !== base + 1 || (request.sequence !== base && request.sequence !== after) ||
      this.clipboardWriteSequence !== after || !this.clipboardTextSynchronized ||
      (!ownNotice && request.revision !== this.clipboardChangeRevision) ||
      request.incoming !== this.clipboardRemoteRevision ||
      !this.desktopPasteContextValid(request.generation, this.clipboardChangeRevision, request.session)) {
      this.recordClipboardDiagnostic('paste', 'write_invalidated');
      return false;
    }
    request.revision = this.clipboardChangeRevision;
    request.sequence = after;
    this.clipboardObservedSequence = after;
    return true;
  }

  async dispatchDesktopPaste(request: DesktopPasteRequest): Promise<void> {
    const generation = request.generation;
    const session = request.session;
    const started = request.started;
    const current = (): boolean => this.desktopPaste === request &&
      (!request.keys.length || (Date.now() >= started && Date.now() - started <= 1600)) &&
      this.desktopPasteContextValid(generation, request.revision, session) &&
      this.clipboardSnapshotValid(request.sequence, request.revision) &&
      request.incoming === this.clipboardRemoteRevision;
    let revokeOnFailure: boolean = false;
    try {
      if (Date.now() - started > 700 || Date.now() < started) {
        this.recordClipboardDiagnostic('paste', 'replacement_expired');
        return;
      }
      if (this.clipboardWriteInFlight && !await this.waitForDesktopClipboardWrite(request)) return;
      if (!current()) return;
      const sequence: number = request.sequence;
      let files: boolean = sequence >= 0 && sequence === this.clipboardFileOfferSequence &&
        this.isCurrentFileClipboardOfferReady();
      const knownText: boolean = !this.clipboardLastLocalWasFile && sequence >= 0 &&
        (sequence === this.clipboardWriteSequence || ((this.clipboardTextSynchronized || this.clipboardTextTicket > 0) &&
          this.lastLocalClipboardText.length > 0 && sequence === this.clipboardLastLocalSequence));
      if (!files && !knownText) {
        const readStarted: number = Date.now();
        const read: ClipboardPasteReadResult = await this.readBeforeDesktopPaste();
        if (generation === this.clipboardGeneration) this.logClipboardTiming('read', readStarted);
        if (!current()) {
          if (generation === this.clipboardGeneration) this.recordClipboardDiagnostic('paste', 'read_invalidated');
          return;
        }
        if (read.failed) {
          this.recordClipboardDiagnostic('read', read.code < 0 ? 'paste_timeout' : 'paste_read_unavailable');
          this.showFileToast('无法自动读取剪贴板，请到「输入」手动同步后再粘贴');
          return;
        }
        if (read.containsFiles) {
          this.clipboardFileOfferSequence = -1;
          if (!await this.offerLocalClipboardFiles(read.fileUris, sequence, current)) return;
          revokeOnFailure = true;
          files = true;
          if (current()) {
            this.clipboardLastLocalWasFile = true;
            this.lastLocalClipboardText = '';
            this.clipboardPendingRemoteText = '';
            this.clipboardBaselineInitialized = true;
            this.clipboardLastLocalSequence = sequence;
          }
        } else if (!read.text.length) {
          this.recordClipboardDiagnostic('paste', 'empty_or_unsupported');
          this.showFileToast('剪贴板为空或内容不支持，未发送粘贴');
          return;
        } else if (!this.queueClipboardText(read.text, sequence, 'paste_')) {
          this.showFileToast('剪贴板同步失败，未发送粘贴');
          return;
        }
      }
      // Files have their own ready/served handshake. Incoming remote text
      // already belongs to the peer and needs no local transport receipt.
      if (!files && this.clipboardTextTicket > 0 &&
        !await this.prepareTextPaste(request, knownText, current)) {
        if (generation === this.clipboardGeneration && !current()) {
          this.recordClipboardDiagnostic('paste', 'dispatch_invalidated');
        }
        return;
      }
      if (!current() || (files && !this.isCurrentFileClipboardOfferReady()) ||
        ((RustDeskNapi.getInputCapabilities() & 4) !== 0 && !this.waylandTextAllowed)) {
        if (generation === this.clipboardGeneration) this.recordClipboardDiagnostic('paste', 'dispatch_invalidated');
        return;
      }
      // Raw HID Map events depend on keys still held on the host. A Legacy
      // printable press carries the captured Ctrl/Meta even after physical up.
      const result: number = RustDeskNapi.sendPrintableShortcutKey(86, request.modifiers);
      this.recordClipboardDiagnostic('paste', result === 0 ?
        (files ? 'file_chord_queued' : 'text_chord_queued') : 'chord_failed');
      this.logClipboardTiming('paste', started);
      if (result === 0) {
        revokeOnFailure = false;
        if (request.keys.length > 0) this.flushDesktopPasteKeys(request);
        this.desktopPaste = undefined;
      } else this.showFileToast('粘贴按键发送失败，请重试');
    } catch (_e) {
      if (generation === this.clipboardGeneration) this.recordClipboardDiagnostic('paste', 'prepare_failed');
      if (current()) this.showFileToast('剪贴板同步失败，未发送粘贴');
    } finally {
      if (revokeOnFailure) {
        RustDeskNapi.fileClipboardCommand(FileClipboardCommand.REVOKE_OFFER, '', session);
        if (generation === this.clipboardGeneration) this.clipboardFileOfferSequence = -1;
      }
      if (request.keys.length > 0 && this.desktopPaste === request) {
        this.recordClipboardDiagnostic('paste', 'following_input_cancelled');
      }
    }
  }

  // Called only from the system PasteButton after an explicit user gesture.
  // The temporary authorization is consumed immediately, not by a timer.
  async syncClipboardFromUserPaste(): Promise<void> {
    if (!this.clipboardCanAccess()) return;
    if (this.clipboardPasteBusy || this.clipboardWriteInFlight || this.clipboardFileWriting) {
      this.showFileToast('剪贴板正在准备，请稍候');
      return;
    }
    if ((RustDeskNapi.getInputCapabilities() & 4) !== 0 && !this.waylandTextAllowed) {
      this.showFileToast('请先允许远端文字输入');
      return;
    }
    const generation: number = this.clipboardGeneration;
    const revision: number = ++this.clipboardChangeRevision;
    const sequence: number = this.clipboardSnapshot();
    const status: FileClipboardStatus = RustDeskNapi.getFileClipboardStatus();
    if (!this.clipboardScopeValid(status)) {
      this.showFileToast(status.textBlocked ? '远端未允许剪贴板同步' : '剪贴板状态已变化，请重试');
      return;
    }
    const incoming: number = this.clipboardRemoteRevision;
    this.clipboardPasteBusy = true;
    try {
      const started: number = Date.now();
      const read: ClipboardPasteReadResult = await this.readBeforeDesktopPaste(false);
      if (generation !== this.clipboardGeneration || !this.clipboardCanAccess()) return;
      this.logClipboardTiming('read', started);
      if (!this.clipboardSnapshotValid(sequence, revision) || !this.clipboardScopeValid(RustDeskNapi.getFileClipboardStatus()) ||
        incoming !== this.clipboardRemoteRevision) {
        this.showFileToast('剪贴板内容已变化，请重新同步');
        return;
      }
      if (read.failed) {
        this.recordClipboardDiagnostic('read', 'user_read_unavailable');
        this.showFileToast('无法读取剪贴板，请检查系统权限后重试');
      } else if (read.containsFiles) {
        this.showFileToast('这是文件，请使用「文件剪贴板」');
      } else if (read.text.length === 0) {
        this.showFileToast('剪贴板没有可同步的文字');
      } else {
        if (this.queueClipboardText(read.text, sequence, 'user_')) {
          this.showFileToast('已请求同步，请在远端粘贴');
        } else {
          this.showFileToast('剪贴板同步失败，请重试');
        }
      }
    } catch (_e) {
      if (generation === this.clipboardGeneration && this.clipboardCanAccess()) {
        this.recordClipboardDiagnostic('read', 'user_read_failed');
        this.showFileToast('无法读取剪贴板，请检查系统权限后重试');
      }
    } finally {
      if (generation === this.clipboardGeneration) {
        this.clipboardPasteBusy = false;
        this.requestClipboardPoll();
      }
    }
  }

  async applyRemoteClipboard(sequence: number, generation: number, session: number): Promise<void> {
    const pending: string = this.clipboardPendingRemoteText;
    if (!pending.length || (!this.clipboardCanAccess() && !this.clipboardCanFinishReceive()) ||
      this.clipboardPasteBusy || this.clipboardFileWriting ||
      (sequence >= 0 && sequence !== RustDeskNapi.getClipboardChangeCount())) return;
    const incoming: number = this.clipboardRemoteRevision;
    const started: number = this.clipboardRemoteAt;
    this.clipboardWriteBase = sequence;
    this.clipboardWriteInFlight = true;
    const writeStarted: number = Date.now();
    const result: number = await RustDeskNapi.setClipboardTextAsync(pending, this.isPcDevice());
    if (generation !== this.clipboardGeneration || session !== this.clipboardSession ||
      !this.clipboardScopeValid(RustDeskNapi.getFileClipboardStatus())) return;
    this.logClipboardTiming('write', writeStarted);
    if (result !== 0) {
      this.recordClipboardDiagnostic('write', 'failed');
      return;
    }
    if (incoming === this.clipboardRemoteRevision) this.clipboardPendingRemoteText = '';
    const after: number = RustDeskNapi.getClipboardChangeCount();
    // setData is asynchronous. Never label an intervening local copy as our
    // own write, even when the OS listener has not delivered its update yet.
    if (sequence >= 0 && after !== sequence + 1) {
      this.clipboardTextSynchronized = false;
      this.clipboardWriteSequence = -1;
      this.clipboardPollRequested = true;
      this.recordClipboardDiagnostic('write', 'sequence_changed');
      return;
    }
    this.clipboardWriteSequence = after;
    this.clipboardTextTicket = 0;
    this.clipboardFileOfferSequence = -1;
    if (this.clipboardCanAccess()) {
      this.lastLocalClipboardText = pending;
      this.clipboardTextSynchronized = true;
      this.clipboardLastLocalSequence = after;
      this.clipboardBaselineInitialized = true;
      this.clipboardLastLocalWasFile = false;
    }
    this.recordClipboardDiagnostic('write', 'applied');
    this.logClipboardTiming('receive', started);
  }

  logClipboardTiming(stage: string, started: number): void {
    if (!this.isPcDevice()) return;
    const ms: number = Math.min(60000, Math.max(0, Date.now() - started));
    RustDeskNapi.appendDiagnosticLog('clipboard-sync', `stage=${stage} elapsed_ms=${ms}`);
  }

  async pollClipboardSync(): Promise<void> {
    if (this.clipboardTimer !== -1) clearTimeout(this.clipboardTimer);
    this.clipboardTimer = -1;
    if (!this.clipboardMonitor.started || this.clipboardPageHidden || RustDeskNapi.pcObserver ||
      !this.clipboardSyncEnabled || this.clipboardPolling || this.connectionStatus !== ConnectionStatus.CONNECTED) {
      return;
    }
    if ((RustDeskNapi.getInputCapabilities() & 4) !== 0 && !this.waylandTextAllowed) {
      this.scheduleClipboardPoll(1000);
      return;
    }
    const active: boolean = this.clipboardCanAccess();
    if ((!active && !this.clipboardCanFinishReceive()) || this.clipboardPasteBusy || this.clipboardFileWriting) {
      this.scheduleClipboardPoll(1000);
      return;
    }
    this.clipboardPolling = true;
    this.clipboardPollRequested = false;
    this.clipboardWakePending = false;
    const generation: number = this.clipboardGeneration;
    try {
      const status: FileClipboardStatus = RustDeskNapi.getFileClipboardStatus();
      if (!this.clipboardScopeValid(status)) return;
      const session: number = status.session;
      this.receiveClipboardSnapshot();
      const revision: number = this.clipboardChangeRevision;
      const sequence: number = active ? this.clipboardSnapshot() : RustDeskNapi.getClipboardChangeCount();
      const previousSequence: number = this.clipboardBaselineInitialized ?
        this.clipboardLastLocalSequence : this.clipboardStartSequence;
      const ownWrite: boolean = sequence >= 0 && sequence === this.clipboardWriteSequence;
      // If the system version is unchanged we can receive without an OS read
      // permission. In particular, do not wait for getData on the switch to a
      // local editor, or inspect its clipboard while the remote view is inactive.
      if (this.isPcDevice() && this.clipboardPendingRemoteText.length && sequence >= 0 &&
        (sequence === previousSequence || ownWrite)) {
        await this.applyRemoteClipboard(sequence, generation, session);
        return;
      }
      if (!active) return;
      if (ownWrite && sequence !== previousSequence) {
        this.clipboardLastLocalSequence = sequence;
        this.clipboardLastLocalWasFile = false;
        this.clipboardBaselineInitialized = true;
        this.clipboardTextSynchronized = false;
        this.lastLocalClipboardText = '';
      }
      // Do not read the same system data on every timer tick.
      if (this.clipboardBaselineInitialized && sequence >= 0 && sequence === this.clipboardLastLocalSequence &&
        !this.clipboardPendingRemoteText.length) return;
      const incoming: number = this.clipboardRemoteRevision;
      const read: ClipboardPasteReadResult = this.pcClipboardPermission === 'needs_grant' ?
        { text: '', containsFiles: false, fileUris: [], failed: true, code: 201 } :
        await this.readBeforeDesktopPaste(false);
      if (generation !== this.clipboardGeneration || !this.clipboardCanAccess()) return;
      if (!this.clipboardScopeValid(RustDeskNapi.getFileClipboardStatus())) return;
      if (!this.clipboardSnapshotValid(sequence, revision)) { this.clipboardPollRequested = true; return; }
      this.recordClipboardDiagnostic('read', read.failed ? `unavailable_code_${Math.max(0, Math.min(999999999, Math.trunc(read.code)))}` : 'available');
      const localText: string = read.text;
      if (read.remoteOrigin && !read.containsFiles) {
        this.clipboardTextTicket = 0;
        // An ambiguous write completion (another copy or late OS event) must
        // not turn a peer's own clipboard into an upload, even after re-focus.
        this.lastLocalClipboardText = localText;
        this.clipboardBaselineInitialized = true;
        this.clipboardLastLocalWasFile = false;
        this.clipboardLastLocalSequence = sequence;
        this.clipboardTextSynchronized = ownWrite;
        if (this.clipboardPendingRemoteText.length && incoming === this.clipboardRemoteRevision) {
          await this.applyRemoteClipboard(sequence, generation, session);
        }
        return;
      }
      const copiedAgain: boolean = sequence >= 0 && previousSequence >= 0 && sequence !== previousSequence;
      const justUnavailable: boolean = read.failed && sequence !== this.clipboardLastUnavailableSequence;
      this.clipboardLastUnavailableSequence = read.failed ? sequence : -1;
      if (justUnavailable && copiedAgain && this.clipboardPendingRemoteText.length > 0) {
        // Another app copied while we were away. A failed read is not consent
        // to replace it. Leave manual sync available and retry the local read.
        this.clipboardPendingRemoteText = '';
        this.recordClipboardDiagnostic('write', 'new_copy_protected');
        return;
      }
      if (!read.failed && read.containsFiles &&
        (!this.clipboardLastLocalWasFile || sequence !== this.clipboardLastLocalSequence)) {
        // A newly copied file must not be overwritten by an older text update.
        this.clipboardPendingRemoteText = '';
        this.lastLocalClipboardText = '';
        this.clipboardTextSynchronized = false;
        this.clipboardBaselineInitialized = true;
        this.clipboardLastLocalWasFile = true;
        this.clipboardLastLocalSequence = sequence;
        return;
      }
      if (!read.failed) this.clipboardLastLocalWasFile = read.containsFiles;
      const changed: boolean = !read.failed && (copiedAgain ||
        (this.clipboardBaselineInitialized && localText !== this.lastLocalClipboardText));
      if (changed) {
        // A fresh local copy wins over a queued remote update; never overwrite
        // the user's new clipboard with an older remote value.
        this.clipboardPendingRemoteText = '';
        this.clipboardFileOfferSequence = -1;
        if (localText.length === 0) {
          this.lastLocalClipboardText = '';
          this.clipboardTextSynchronized = false;
          this.clipboardBaselineInitialized = true;
        } else if (!this.queueClipboardText(localText, sequence, '')) {
          // Even when the value is identical, do not mark this revision sent.
          return;
        }
      } else if (this.clipboardPendingRemoteText.length > 0) {
        if (incoming !== this.clipboardRemoteRevision) return;
        const pending: string = this.clipboardPendingRemoteText;
        if (!read.failed && pending === localText) {
          this.clipboardTextTicket = 0;
          this.lastLocalClipboardText = localText;
          this.clipboardBaselineInitialized = true;
          this.clipboardTextSynchronized = true;
          this.clipboardPendingRemoteText = '';
        } else {
          await this.applyRemoteClipboard(sequence, generation, session);
        }
      } else if (!read.failed && !this.clipboardBaselineInitialized) {
        // On PC a permission grant must not upload pre-session text to a new
        // peer. Keep it local until a new copy or an explicit paste.
        if (localText.length === 0 || this.isPcDevice() || this.clipboardInitialUploadSuppressed) {
          this.lastLocalClipboardText = localText;
          this.clipboardTextSynchronized = false;
          this.clipboardBaselineInitialized = true;
        } else {
          this.queueClipboardText(localText, sequence, 'initial_');
        }
      }
      if (!read.failed && !this.clipboardWriteInFlight && this.clipboardBaselineInitialized &&
        localText === this.lastLocalClipboardText && sequence === RustDeskNapi.getClipboardChangeCount()) {
        this.clipboardLastLocalSequence = sequence;
      }
    } catch (_e) {
      if (generation === this.clipboardGeneration) this.recordClipboardDiagnostic('read', 'poll_failed');
    } finally {
      if (generation === this.clipboardGeneration) {
        this.clipboardPolling = false;
        this.clipboardWriteInFlight = false;
        if (this.clipboardSyncEnabled && this.connectionStatus === ConnectionStatus.CONNECTED) {
          this.scheduleClipboardPoll(this.clipboardWakePending ? 0 : (this.clipboardPollRequested ? 50 : 1000));
        }
      }
    }
  }

  isCurrentFileClipboardOfferReady(): boolean {
    const state: FileClipboardStatus = RustDeskNapi.getFileClipboardStatus();
    return state.enabled && (state.outgoing === 'ready' || state.outgoing === 'served');
  }

  toggleFileClipboard(): void {
    if (!this.isPcDevice() || !this.clipboardCanAccess()) return;
    const live: FileClipboardStatus = RustDeskNapi.getFileClipboardStatus();
    if (!live.enabled && !live.supported) {
      this.showFileToast('需要加密连接，且远端需支持并允许文件剪贴板');
      return;
    }
    const result: number = RustDeskNapi.fileClipboardCommand(live.enabled ?
      FileClipboardCommand.DISABLE : FileClipboardCommand.ENABLE);
    this.clipboardFileOfferSequence = -1;
    this.clipboardFileAutoPublishSequence = -1;
    this.clipboardFileAutoPublishRevision = -1;
    this.clipboardChangeRevision++;
    this.refreshFileClipboardStatus();
    if (result !== 0) this.showFileToast('无法启用文件剪贴板，请使用文件传输菜单');
  }

  async offerLocalClipboardFiles(uris: string[], sequence: number, current: () => boolean): Promise<boolean> {
    const scope: FileClipboardStatus = RustDeskNapi.getFileClipboardStatus();
    if (!scope.enabled) {
      this.recordClipboardDiagnostic('paste', 'file_disabled');
      this.showFileToast('文件剪贴板未开启，请到「输入」开启或使用发送文件');
      return false;
    }
    if (uris.length === 0 || uris.length > MAX_FILE_CLIPBOARD_ROOTS) {
      this.recordClipboardDiagnostic('paste', 'file_selection_unavailable');
      this.showFileToast('无法读取完整的文件或文件夹列表，请使用「发送文件」');
      return false;
    }
    // Do not bounce an incoming file bundle back to its source.
    if (uris.some((uri: string) => this.clipboardFilePublishedUris.includes(uri))) {
      this.showFileToast('这些文件已在本机剪贴板，请在本机文件管理器粘贴');
      return false;
    }
    const context = getContext(this) as common.UIAbilityContext;
    const ownUriPrefix: string = 'file://' + context.abilityInfo.bundleName + '/';
    const opened: fileIo.File[] = [];
    const handles: FileClipboardHandle[] = [];
    let revokePending: boolean = false;
    try {
      for (const uri of uris) {
        if (!current()) return false;
        if (!uri.startsWith('file://') || uri.startsWith('file:///') ||
          uri.startsWith(ownUriPrefix) || uri.length > 8192) {
          this.showFileToast('此文件地址不能共享，请使用「发送文件」');
          return false;
        }
        const file: fileIo.File = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
        opened.push(file);
        handles.push({ fd: file.fd, name: file.name });
      }
      if (!current()) return false;
      const result: number = RustDeskNapi.fileClipboardCommand(FileClipboardCommand.OFFER, JSON.stringify(handles), scope.session);
      // Native duplicates the handles before returning; do not retain both
      // sets while the directory is prepared or the peer acknowledges it.
      for (const file of opened) {
        try { fileIo.closeSync(file); } catch (_e) {}
      }
      opened.length = 0;
      if (result !== 0) {
        this.showFileToast('暂时无法共享这批文件，请稍后重试或使用「发送文件」');
        return false;
      }
      const deadline: number = Date.now() + 15000;
      revokePending = true;
      let warned: boolean = false;
      while (current() && Date.now() < deadline) {
        const status: FileClipboardStatus = RustDeskNapi.getFileClipboardStatus();
        if (!status.enabled || status.session !== scope.session || status.outgoing === 'rejected' ||
          status.outgoing === 'idle') break;
        if (status.outgoing === 'invalid_selection' || status.outgoing === 'source_unavailable') {
          RustDeskNapi.appendDiagnosticLog('file-clipboard', 'outgoing=' + status.outgoing);
          this.showFileToast(status.outgoing === 'invalid_selection' ?
            '所选目录包含不支持的名称、链接或过多条目，请使用「发送文件」' :
            '无法读取完整目录，请检查访问权限或使用「发送文件」');
          return false;
        }
        if (status.outgoing === 'ready' || status.outgoing === 'served') {
          this.recordClipboardDiagnostic('paste', 'file_ready');
          this.clipboardFileOfferSequence = sequence;
          this.refreshFileClipboardStatus();
          revokePending = false;
          return true;
        }
        if (!warned && Date.now() > deadline - 14500) {
          warned = true;
          this.showFileToast('正在准备文件，请保持远控窗口打开');
        }
        await new Promise<void>((resolve) => setTimeout(resolve, 80));
      }
      this.recordClipboardDiagnostic('paste', current() ? 'file_not_confirmed' : 'file_cancelled');
      if (current()) this.showFileToast('文件准备超时或远端未确认，请使用「发送文件」');
      return false;
    } catch (_e) {
      if (current()) this.showFileToast('无法读取本机剪贴板文件，请检查文件访问权限');
      return false;
    } finally {
      if (revokePending) RustDeskNapi.fileClipboardCommand(FileClipboardCommand.REVOKE_OFFER, '', scope.session);
      for (const file of opened) {
        try { fileIo.closeSync(file); } catch (_e) {}
      }
    }
  }

  async offerFileFromAuthorizedPasteButton(): Promise<void> {
    if (!this.isPcDevice() || !this.clipboardCanAccess() || this.clipboardPasteBusy ||
      this.clipboardFileWriting || this.clipboardWriteInFlight || !RustDeskNapi.getFileClipboardStatus().enabled) return;
    const generation: number = this.clipboardGeneration;
    const revision: number = ++this.clipboardChangeRevision;
    const sequence: number = this.clipboardSnapshot();
    const session: number = RustDeskNapi.getFileClipboardStatus().session;
    const current = (): boolean => this.clipboardCanAccess() && generation === this.clipboardGeneration &&
      this.clipboardSnapshotValid(sequence, revision) && session === RustDeskNapi.getFileClipboardStatus().session;
    this.clipboardPasteBusy = true;
    try {
      const data: ClipboardPasteReadResult = await this.readBeforeDesktopPaste();
      if (!current()) return;
      if (data.failed || !data.containsFiles) {
        this.showFileToast(data.failed ? '无法读取文件剪贴板' : '剪贴板没有可同步的文件');
        return;
      }
      this.clipboardFileOfferSequence = -1;
      if (await this.offerLocalClipboardFiles(data.fileUris, sequence, current)) {
        if (!current() || !this.isCurrentFileClipboardOfferReady()) {
          RustDeskNapi.fileClipboardCommand(FileClipboardCommand.REVOKE_OFFER, '', session);
          if (generation === this.clipboardGeneration) this.clipboardFileOfferSequence = -1;
          return;
        }
        this.clipboardLastLocalWasFile = true;
        this.clipboardTextSynchronized = false;
        this.clipboardPendingRemoteText = '';
        this.lastLocalClipboardText = '';
        this.clipboardLastLocalSequence = sequence;
        this.clipboardBaselineInitialized = true;
        this.showFileToast('文件已就绪，请在远端目标文件夹粘贴');
      }
    } finally {
      if (generation === this.clipboardGeneration) {
        this.clipboardPasteBusy = false;
        this.requestClipboardPoll();
      }
    }
  }

  receiveFileClipboard(): void {
    if (!this.isPcDevice() || !this.clipboardCanAccess() || this.clipboardFileWriting) return;
    const context = getContext(this) as common.UIAbilityContext;
    const directory: string = context.cacheDir + '/remote-clipboard-' + Date.now() + '-' + (++this.clipboardFileReceiveId);
    const result: number = RustDeskNapi.fileClipboardCommand(FileClipboardCommand.RECEIVE, directory);
    if (result !== 0) {
      this.showFileToast('没有可取回的文件，或远端不允许此方向传输');
      return;
    }
    this.clipboardFileAutoPublishSequence = this.clipboardSnapshot();
    this.clipboardFileAutoPublishRevision = this.clipboardChangeRevision;
    this.refreshFileClipboardStatus();
  }

  refreshFileClipboardStatus(): void {
    if (RustDeskNapi.pcObserver || !this.clipboardMonitor.current || this.clipboardPageHidden) return;
    const status: FileClipboardStatus = RustDeskNapi.getFileClipboardStatus();
    const previous: string = this.fileClipboardStatus.phase;
    this.fileClipboardStatus = status;
    if (previous !== status.phase) {
      RustDeskNapi.appendDiagnosticLog('file-clipboard', 'phase=' + status.phase);
      if (status.phase === 'no_space' || status.phase === 'space_unknown' || status.phase === 'too_many_roots' ||
        status.phase === 'size_unavailable' || status.phase === 'invalid_manifest' || status.phase === 'timed_out' ||
        status.phase === 'receive_failed' || status.phase === 'unsupported_or_failed') {
        this.clipboardFileAutoPublishSequence = -1;
        if (status.phase === 'no_space') this.showFileToast('本机剩余空间不足，未取回文件');
        else if (status.phase === 'too_many_roots') this.showFileToast('超过系统剪贴板的顶层条目上限，请分批复制');
        else if (status.phase === 'size_unavailable') this.showFileToast('无法确认远端文件大小，请使用「取回文件」');
        else if (status.phase === 'invalid_manifest') this.showFileToast('远端文件清单含不支持的目录或名称');
        else this.showFileToast('取回剪贴板文件失败，请使用「取回文件」');
      }
    }
    if (status.phase === 'ready' && this.clipboardFileAutoPublishSequence >= 0) {
      const sequence: number = this.clipboardFileAutoPublishSequence;
      this.clipboardFileAutoPublishSequence = -1;
      if (this.clipboardCanAccess() && sequence === RustDeskNapi.getClipboardChangeCount() &&
        this.clipboardFileAutoPublishRevision === this.clipboardChangeRevision) this.copyReceivedFileClipboard();
    }
  }

  async copyReceivedFileClipboard(): Promise<void> {
    if (!this.isPcDevice() || !this.clipboardCanAccess() || this.clipboardFileWriting || this.clipboardPasteBusy ||
      this.clipboardWriteInFlight) return;
    const status: FileClipboardStatus = RustDeskNapi.getFileClipboardStatus();
    if (!status.enabled || status.phase !== 'ready' || status.paths.length === 0) return;
    const generation: number = this.clipboardGeneration;
    ++this.clipboardChangeRevision;
    this.clipboardFileWriting = true;
    try {
      const uris: string[] = await RustDeskNapi.setLocalFileClipboard(status.paths, status.folders ?? []);
      if (generation !== this.clipboardGeneration || !this.clipboardCanAccess()) return;
      this.clipboardFilePublishedUris = uris;
      this.clipboardLastLocalWasFile = uris.length > 0;
      this.clipboardLastLocalSequence = -1;
      this.clipboardPendingRemoteText = '';
      this.showFileToast(uris.length > 0 ? '文件已复制，请到本机文件管理器粘贴' :
        '系统未能写入文件剪贴板，请使用「取回文件」');
      RustDeskNapi.appendDiagnosticLog('file-clipboard', uris.length > 0 ? 'local_write=applied' : 'local_write=failed');
    } finally {
      if (generation === this.clipboardGeneration) {
        this.clipboardFileWriting = false;
        this.requestClipboardPoll();
      }
    }
  }

  makeDisplayIndexes(): number[] {
    let displays: number[] = [];
    for (let i: number = 0; i < this.displayCount; i++) {
      displays.push(i);
    }
    return displays;
  }

  private refreshDisplayControls(): RemoteDisplayControlInfo {
    if (this.connectionStatus !== ConnectionStatus.CONNECTED || this.fileOnly) return new RemoteDisplayControlInfo();
    const info = RustDeskNapi.getDisplayControls();
    if (JSON.stringify(this.remoteDisplayControls) !== JSON.stringify(info)) this.remoteDisplayControls = info;
    const request = this.virtualDisplayRequest;
    if (request !== undefined) {
      if (request.generation !== this.videoSessionGeneration) {
        this.virtualDisplayRequest = undefined;
      } else if (request.added(info)) {
        this.virtualDisplayRequest = undefined;
        this.displayCount = Math.max(1, info.displayCount);
        this.multiDisplayMonitor?.setRemoteCount(this.displayCount);
        RustDeskNapi.appendDiagnosticLog('remote-display', 'virtual_display result=added');
        this.showFileToast('虚拟显示器已添加，请在屏幕菜单中选择');
      } else if (request.failed(info) || Date.now() >= request.deadline) {
        this.virtualDisplayRequest = undefined;
        RustDeskNapi.appendDiagnosticLog('remote-display',
          request.failed(info) ? 'virtual_display result=peer_rejected' : 'virtual_display result=unconfirmed');
        this.showFileToast('未确认添加成功，请检查被控端的虚拟显示驱动');
      }
    }
    return info;
  }

  private requestDisplayResolution(width: number, height: number): void {
    if (this.connectionStatus !== ConnectionStatus.CONNECTED || this.fileOnly || !this.hasVideo ||
      this.displaySwitchRequest !== undefined || this.remoteResolutionSwitch !== undefined ||
      this.virtualDisplayRequest !== undefined) return;
    const info = this.refreshDisplayControls();
    const supported = info.display === this.currentDisplay && info.modes.some((mode: RemoteResolutionMode) =>
      mode.width === width && mode.height === height);
    if (!supported) {
      this.showFileToast('被控端未提供此分辨率');
      return;
    }
    const frame = RustDeskNapi.getVideoFrame();
    if (!frame.hasFrame || frame.generation === undefined || frame.generation !== this.videoSessionGeneration) return;
    if ((frame.width === width && frame.height === height) ||
      (info.activeMode.width === width && info.activeMode.height === height)) return;
    this.cancelActiveTouchGesture();
    this.releaseVirtualMouseButtons();
    this.pointerDelivery?.invalidateQueuedMove();
    const request = new RemoteResolutionSwitch(this.currentDisplay, { width, height }, frame, Date.now());
    const result = RustDeskNapi.requestDisplayResolution(request.display, width, height);
    RustDeskNapi.appendDiagnosticLog('remote-display',
      `resolution stage=request display=${request.display} size=${width}x${height} result=${result}`);
    if (result !== 0) {
      this.showFileToast('未能发送分辨率请求');
      return;
    }
    this.remoteResolutionSwitch = request;
    this.resolutionMenuExpanded = false;
  }

  private pollDisplayResolution(frame: VideoFrameInfo): void {
    const request = this.remoteResolutionSwitch;
    if (!request || frame.generation !== request.generation || this.currentDisplay !== request.display ||
      this.connectionStatus !== ConnectionStatus.CONNECTED) return;
    // Frame polling has already updated the viewport dimensions above.
    if (request.canConfirm(this.currentDisplay, frame) &&
      RustDeskNapi.confirmDisplayResolution(request.display, frame.width, frame.height)) {
      this.remoteResolutionSwitch = undefined;
      this.refreshDisplayControls();
      RustDeskNapi.appendDiagnosticLog('remote-display',
        `resolution stage=confirmed display=${request.display} frame=${frame.width}x${frame.height}`);
      this.showFileToast('远端分辨率已更新');
    } else if (Date.now() >= request.deadline) {
      this.resetPointerAfterResolutionChange();
      this.remoteResolutionSwitch = undefined;
      this.refreshDisplayControls();
      RustDeskNapi.appendDiagnosticLog('remote-display', 'resolution stage=unconfirmed');
      this.showFileToast('被控端未确认分辨率切换');
    }
  }

  private resetPointerAfterResolutionChange(): void {
    this.cancelActiveTouchGesture();
    this.touchSequenceDraining = true;
    this.ignoreTouchUntilNextDown = true;
    this.clearKeyboardInputAnchor('remote_resolution_changed');
    this.pointerDelivery?.resetTarget();
    this.physicalMouseDeduplicator.clear();
    this.relativePointerSampleValid = false;
    this.pointerInitialized = false;
    this.virtualMouseInitialized = false;
    this.hasAuthoritativeRemoteCursor = false;
    this.lastRemoteCursorSequence = RustDeskNapi.getRemoteCursorPosition().sequence;
    this.deferredRemoteCursorSequence = -1;
    this.showCursor = false;
  }

  private confirmVirtualDisplay(): void {
    const info = this.refreshDisplayControls();
    if (!info.virtualAvailable || this.videoSessionGeneration < 0 || this.virtualDisplayRequest !== undefined ||
      this.remoteResolutionSwitch !== undefined || this.displaySwitchRequest !== undefined) return;
    const generation = this.videoSessionGeneration;
    AlertDialog.show({
      title: translate('添加虚拟显示器', this.uiLanguage),
      message: translate('将在 Windows 被控端添加一个虚拟显示器。可能需要在被控端确认显示驱动安装；不会自动切换当前屏幕。', this.uiLanguage),
      primaryButton: { value: translate('取消', this.uiLanguage), action: () => {} },
      secondaryButton: { value: translate('确定', this.uiLanguage), action: () => {
        if (!this.remotePageVisible || this.connectionStatus !== ConnectionStatus.CONNECTED ||
          generation !== this.videoSessionGeneration || this.virtualDisplayRequest !== undefined ||
          this.remoteResolutionSwitch !== undefined || this.displaySwitchRequest !== undefined) return;
        const latest = this.refreshDisplayControls();
        if (!latest.virtualAvailable) return;
        const result = RustDeskNapi.addVirtualDisplay();
        RustDeskNapi.appendDiagnosticLog('remote-display', `virtual_display stage=request result=${result}`);
        if (result === 0) this.virtualDisplayRequest = new RemoteVirtualDisplayRequest(generation, latest, Date.now());
        else this.showFileToast('未能发送虚拟显示器请求');
      } }
    });
  }

  switchDisplay(display: number): boolean {
    this.relativePointerSampleValid = false;
    this.physicalMouseDeduplicator.clear();
    if (display < 0 || display >= this.displayCount || display === this.currentDisplay) {
      return false;
    }
    if (this.desktopPaste) this.cancelClipboardShortcut();
    this.cancelActiveTouchGesture();
    this.touchSequenceDraining = true;
    this.ignoreTouchUntilNextDown = true;
    this.stopEdgeAutoPan();
    this.clearKeyboardInputAnchor('display_changed');
    this.virtualMouseDragActive = false;
    this.virtualMouseInitialized = false;
    this.showCursor = false;
    this.remoteCursorEmbedded = false;
    this.embeddedCursorOverlayFallback = false;
    this.lastRemoteCursorSequence = -1;
    this.deferredRemoteCursorSequence = -1;
    this.deferredRemoteCursorInputRevision = this.localPointerInputRevision;
    this.lastRemoteCursorImageSequence = -1;
    this.hasAuthoritativeRemoteCursor = false;
    this.remoteCursorAbsX = 0;
    this.remoteCursorAbsY = 0;
    this.lastAbsX = 0;
    this.lastAbsY = 0;
    this.pointerInitialized = false;
    this.localPointerGestureActive = false;
    this.lastLocalPointerInputAt = 0;
    this.preferAuthoritativeCursor = false;
    this.lastStatsTime = 0;
    RustDeskNapi.appendDiagnosticLog('input', `display_cursor_state_reset display=${display}`);
    const result = RustDeskNapi.switchDisplay(display);
    RustDeskNapi.appendDiagnosticLog('display-swipe', `request from=${this.currentDisplay} target=${display} result=${result}`);
    if (result !== 0) {
      hilog.error(LOG_DOMAIN, 'StarRustDesk', `Switch display failed display=${display} result=${result}`);
      return false;
    }
    this.pointerDelivery?.resetTarget();
    this.currentDisplay = display;
    this.resolutionMenuExpanded = false;
    this.showDisplaySwitchHint(display);
    // The cached position belongs to the previous display until a fresh peer
    // position or display acknowledgement advances the sequence.
    const cachedCursor: RemoteCursorPosition = RustDeskNapi.getRemoteCursorPosition();
    this.lastRemoteCursorSequence = cachedCursor.sequence;
    RustDeskNapi.refreshVideo();
    this.bindSurfaceIfReady();
    return true;
  }

  getDisplayLeft(): number {
    return Math.max(0, (this.componentWidth - this.getDisplayWidth()) / 2);
  }

  getDisplayTop(): number {
    return Math.max(0, (this.componentHeight - this.getDisplayHeight()) / 2);
  }

  bindSurfaceIfReady(): void {
    if (this.pipSurfaceOwned) return;
    if (this.surfaceId.length <= 0) {
      try {
        this.surfaceId = this.xComponentController.getXComponentSurfaceId();
      } catch (_e) {
        return;
      }
    }
    if (this.surfaceId.length > 0) {
      if (this.lastBoundSurfaceId.length > 0 && this.surfaceId !== this.lastBoundSurfaceId) {
        // A genuinely new XComponent target must also redirect hardware output.
        // Do not overwrite the previous target/size before the safe rebind.
        this.scheduleSurfaceRebindIfSizeChanged(true);
        return;
      }
      if (this.surfaceRebindTimer !== -1) return;
      const result = RustDeskNapi.setSurfaceId(this.surfaceId);
      if (result !== 0) {
        RustDeskNapi.appendDiagnosticLog('surface', `bind_failed result=${result}`);
        return;
      }
      if (this.lastBoundSurfaceId !== this.surfaceId || this.lastSurfaceWidth <= 0 || this.lastSurfaceHeight <= 0) {
        this.lastSurfaceWidth = this.getDisplayWidth();
        this.lastSurfaceHeight = this.getDisplayHeight();
        this.lastBoundSurfaceId = this.surfaceId;
      }
      this.scheduleSurfaceRebindIfSizeChanged();
      this.requestVideoRefreshAfterSurfaceRebind();
    }
  }

  scheduleSurfaceRebindIfSizeChanged(force: boolean = false): void {
    if (this.pipSurfaceOwned) return; // The system owns/resizes the same surface in PiP.
    if (this.componentWidth <= 0 || this.componentHeight <= 0 || this.connectionStatus !== ConnectionStatus.CONNECTED) {
      return;
    }
    // Letterbox/container changes are not surface changes. For example,
    // 1318x800 -> 1318x866 still displays 16:9 video at 1318x741.375.
    const width = this.getDisplayWidth();
    const height = this.getDisplayHeight();
    const currentSurfaceId = this.readCurrentSurfaceId();
    if (currentSurfaceId.length === 0 || this.lastBoundSurfaceId.length === 0) return;
    const targetChanged = currentSurfaceId !== this.lastBoundSurfaceId;
    const sizeChanged = Math.abs(width - this.lastSurfaceWidth) > 1 || Math.abs(height - this.lastSurfaceHeight) > 1;
    const viewportChanged = Math.abs(this.componentWidth - this.lastLayoutViewportWidth) > 1 ||
      Math.abs(this.componentHeight - this.lastLayoutViewportHeight) > 1;
    this.lastLayoutViewportWidth = this.componentWidth;
    this.lastLayoutViewportHeight = this.componentHeight;
    if (!force && !targetChanged && !sizeChanged) {
      if (viewportChanged) {
        RustDeskNapi.appendDiagnosticLog('surface',
          `layout_reused reason=viewport_only viewport=${Math.round(this.componentWidth)}x${Math.round(this.componentHeight)} surface=${Math.round(width)}x${Math.round(height)}`);
      }
      return;
    }
    this.surfaceRebindForced = this.surfaceRebindForced || force;
    if (this.surfaceRebindTimer !== -1) {
      clearTimeout(this.surfaceRebindTimer);
    } else {
      RustDeskNapi.appendDiagnosticLog('surface',
        `layout_change_prepare viewport=${Math.round(this.componentWidth)}x${Math.round(this.componentHeight)} surface=${Math.round(width)}x${Math.round(height)} target_changed=${targetChanged} force=${force}`)
      RustDeskNapi.prepareSurfaceRebind();
    }
    const generation = this.videoSessionGeneration;
    const display = this.currentDisplay;
    const timer = setTimeout(() => {
      if (timer !== this.surfaceRebindTimer) return;
      this.surfaceRebindTimer = -1;
      if (!this.videoTaskCurrent(generation, display)) {
        this.surfaceRebindForced = false;
        RustDeskNapi.appendDiagnosticLog('video-recovery', 'layout_rebind_cancelled context_changed');
        return;
      }
      this.rebindSurfaceAfterLayoutChange();
    }, 180);
    this.surfaceRebindTimer = timer;
  }

  rebindSurfaceAfterLayoutChange(): void {
    if (this.pipSurfaceOwned) return;
    const force = this.surfaceRebindForced;
    this.surfaceRebindForced = false;
    if (this.connectionStatus !== ConnectionStatus.CONNECTED || this.componentWidth <= 0 || this.componentHeight <= 0) {
      return;
    }
    const reboundSurfaceId = this.readCurrentSurfaceId();
    if (reboundSurfaceId.length <= 0) {
      RustDeskNapi.appendDiagnosticLog('surface', 'layout_rebind_empty_surface_id')
      RustDeskNapi.setSurfaceId('');
      return;
    }
    const width = this.getDisplayWidth();
    const height = this.getDisplayHeight();
    // A rapid resize can settle back to the original target while the render
    // writer is paused. Resume it without destroying the decoder/native window.
    if (!force && reboundSurfaceId === this.lastBoundSurfaceId &&
      Math.abs(width - this.lastSurfaceWidth) <= 1 && Math.abs(height - this.lastSurfaceHeight) <= 1) {
      const result = RustDeskNapi.setSurfaceId(reboundSurfaceId);
      RustDeskNapi.appendDiagnosticLog('surface', `layout_reused reason=settled_original result=${result}`);
      return;
    }
    this.surfaceId = reboundSurfaceId;
    const result = RustDeskNapi.rebindSurface(reboundSurfaceId);
    RustDeskNapi.appendDiagnosticLog('surface',
      `layout_rebind_completed result=${result} surface=${Math.round(width)}x${Math.round(height)} force=${force}`);
    if (result === 0) {
      this.lastBoundSurfaceId = reboundSurfaceId;
      this.lastSurfaceWidth = width;
      this.lastSurfaceHeight = height;
    }
    this.requestVideoRefreshAfterSurfaceRebind();
  }

  readCurrentSurfaceId(): string {
    try {
      const current = this.xComponentController.getXComponentSurfaceId();
      if (current.length > 0) return current;
    } catch (_e) {}
    return this.surfaceId;
  }

  videoTaskCurrent(generation: number, display: number): boolean {
    if (!this.remotePageVisible || this.isLeavingAfterDisconnect || this.pipSurfaceOwned ||
      this.desktopWindowVisible === false || this.connectionStatus !== ConnectionStatus.CONNECTED ||
      generation !== this.videoSessionGeneration || display !== this.currentDisplay) return false;
    // The native connection can advance between two UI frame samples.
    try {
      return generation < 0 || RustDeskNapi.getVideoFrame().generation === generation;
    } catch (_e) {
      return false;
    }
  }

  requestVideoRefreshAfterSurfaceRebind(): void {
    if (this.connectionStatus !== ConnectionStatus.CONNECTED) {
      return;
    }
    const generation: number = this.videoSessionGeneration;
    const display: number = this.currentDisplay;
    RustDeskNapi.refreshVideo();
    setTimeout(() => {
      if (this.surfaceRebindTimer === -1 && this.videoTaskCurrent(generation, display)) {
        RustDeskNapi.refreshVideo();
      }
    }, 700);
  }

  updateStats(frame: VideoFrameInfo): void {
    this.hdrText = this.videoDynamicRangeStatus(frame);
    this.codecText = this.videoCodecStatus(frame.codec ?? 0, frame.decoderMode ?? 0);
    this.codecNameText = this.videoCodecName(frame.codec ?? 0);
    this.decoderText = this.videoDecoderName(frame.codec ?? 0, frame.decoderMode ?? 0);
    const delayMs: number = frame.delayMs ?? 0;
    const targetBitrateKb: number = frame.targetBitrateKb ?? 0;
    this.delayMs = delayMs;
    if (delayMs > 0 && this.connectionStatus === ConnectionStatus.CONNECTED) {
      ConnectionService.observeLatency(frame.generation ?? -1, frame.delaySampleSeq ?? 0, delayMs);
    }
    this.delayText = delayMs > 0 ? `${delayMs} ms` : '-';
    this.targetBitrateText = targetBitrateKb > 0 ? `${targetBitrateKb} kb` : '-';
    const requestedFps: number = frame.requestedFps ?? 0;
    const requestedBitrate: number = frame.requestedBitratePercent ?? 0;
    this.requestedFpsText = requestedFps > 0 ? `${requestedFps} FPS` : '-';
    this.requestedBitrateText = requestedFps <= 0 ? '-' : requestedBitrate > 0 ? `${requestedBitrate}%` : translate('自动', this.uiLanguage);
    let now: number = Date.now();
    let totalFrames: number = frame.renderedFrames ?? frame.totalFrames ?? this.lastStatsFrames;
    let totalBytes: number = frame.totalBytes ?? this.lastStatsBytes;
    if (this.lastStatsTime === 0) {
      this.lastStatsTime = now;
      this.lastStatsFrames = totalFrames;
      this.lastStatsBytes = totalBytes;
      return;
    }
    let elapsed: number = now - this.lastStatsTime;
    if (elapsed < 1000) {
      return;
    }
    let frameDelta: number = Math.max(0, totalFrames - this.lastStatsFrames);
    let byteDelta: number = Math.max(0, totalBytes - this.lastStatsBytes);
    let fps: number = frameDelta * 1000 / elapsed;
    let kbps: number = byteDelta * 1000 / elapsed / 1024;
    this.smoothFps = this.smoothFps <= 0 ? fps : this.smoothFps * 0.65 + fps * 0.35;
    this.smoothKbps = this.smoothKbps <= 0 ? kbps : this.smoothKbps * 0.65 + kbps * 0.35;
    this.fpsText = `${this.smoothFps.toFixed(1)} fps`;
    this.speedText = this.smoothKbps >= 1024 ? `${(this.smoothKbps / 1024).toFixed(2)} MB/s` : `${this.smoothKbps.toFixed(0)} KB/s`;
    this.lastStatsTime = now;
    this.lastStatsFrames = totalFrames;
    this.lastStatsBytes = totalBytes;
  }

  videoCodecName(codec: number): string {
    if (codec === 1) {
      return 'H.264';
    }
    if (codec === 2) {
      return 'VP9';
    }
    if (codec === 3) {
      return 'H.265';
    }
    if (codec === 4) {
      return 'VP8';
    }
    if (codec === 5) {
      return 'AV1';
    }
    return '等待视频';
  }

  videoDynamicRangeStatus(frame: VideoFrameInfo): string {
    if (!frame.hasFrame) return '-';
    const source: number = frame.dynamicRange ?? 0;
    const output: number = frame.colorOutput ?? 0;
    const bits: number = frame.bitDepth ?? 0;
    const name: string = source === 2 ? 'HDR10/PQ' : source === 3 ? 'HLG' : source === 4 ? 'HDR Vivid' :
      source === 1 ? 'SDR' : translate('未标记', this.uiLanguage);
    if (source >= 2 && output === 3) return `${name} → SDR`;
    if (source >= 2 && output === 2) return `${name} · Surface`;
    if (source >= 2 && output === 4) return `${name} · ${translate('系统适配', this.uiLanguage)}`;
    if (source >= 2 && output === 5) return `${name} · ${translate('输出不支持', this.uiLanguage)}`;
    return bits > 0 ? `${name} · ${bits} bit` : name;
  }

  videoCodecStatus(codec: number, decoderMode: number): string {
    const codecName: string = this.videoCodecName(codec);
    if (codec <= 0) {
      return codecName;
    }
    if (decoderMode === 1) {
      return `${codecName} · 硬解`;
    }
    if (decoderMode === 2) {
      return `${codecName} · 软解`;
    }
    return `${codecName} · 检测中`;
  }

  videoDecoderName(codec: number, decoderMode: number): string {
    if (codec <= 0) return '-';
    if (decoderMode === 1) return '硬解';
    if (decoderMode === 2) return '软解';
    return '检测中';
  }

  updateConnectionRoute(): void {
    let route: number = ConnectionService.getConnectionRoute();
    let transport: number = ConnectionService.getConnectionTransport();
    let routeLabel: string = '未知';
    let transportLabel: string = '';
    if (route === 1) {
      routeLabel = '直连';
    } else if (route === 2) {
      routeLabel = '中继';
    }
    if (transport === 1) {
      transportLabel = 'TCP';
    } else if (transport === 2) {
      transportLabel = 'UDP/KCP';
    } else if (transport === 3) {
      transportLabel = 'IPv6/KCP';
    } else if (transport === 4) {
      transportLabel = 'WebRTC';
    } else if (transport === 5) {
      transportLabel = 'WebSocket';
    }
    this.routeText = transportLabel.length > 0 ? `${translate(routeLabel, this.uiLanguage)} · ${transportLabel}` : routeLabel;
    this.gameTransportText = ConnectionService.gameTransportDescription();
  }
}
