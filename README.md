# 芝麻远控

原名 **StarRustDesk**，仍在原应用记录下持续更新；包名、签名、应用标识及既有数据格式不变。覆盖升级无需卸载，原有连接、密码、设置和云备份继续沿用。

Previously **StarRustDesk**. Existing application identity, data and backup formats are retained. The repository URL and internal project names remain unchanged.

## 2.1.7

修复部分 SCTGDesk 服务器无法打开 GitHub 授权页，以及快速检测一直显示「测试中」的问题。详见 [2.1.7 更新说明](docs/releases/2.1.7-2001007.md)。

## 2.1.6

已保存连接新增快速检测和单台设备 ID 预测速。区分服务器建连耗时、设备预测速与近期真实会话延迟。详见 [2.1.6 更新说明](docs/releases/2.1.6-2001006.md)。

## 2.1.5

新增多组服务器方案和延迟测试，支持分别查看服务器建连耗时与设备会话延迟。优化部分第三方服务器的 GitHub 登录兼容性。详见 [2.1.5 更新说明](docs/releases/2.1.5-2001005.md)。

## 2.1.4

修复部分第三方服务器的 GitHub 登录跳转问题，优化登录设备识别和错误提示。详见 [2.1.4 更新说明](docs/releases/2.1.4-2001004.md)。

## 2.1.3

优化多行粘贴、华为触控板双指滚动和触控模式视频双击，新增适用于 VirtualBox 等虚拟机的「模拟实体键盘」输入选项。详见 [2.1.3 更新说明](docs/releases/2.1.3-2001003.md)。

## 2.1.2

新增平板竖屏上下分屏键盘。触控板可从左侧或右侧滑入，悬浮在键盘上，换边时不改变远控画面大小。详见 [2.1.2 更新说明](docs/releases/2.1.2-2001002.md)。

## 2.1.1

修复鸿蒙 PC 连续复制后远端偶尔需要多次粘贴的问题，优化切换窗口和重复复制相同文字时的同步。详见 [2.1.1 更新说明](docs/releases/2.1.1-2001001.md)。

## 2.1.0

更新[鸿蒙 PC 首页和被控安全设置](docs/pc-host-beta.md)，可信设备免确认控制与无人值守可分别设置。优化临时协助、远程画面和触控双击，修复部分自建服务器 GitHub 登录无法跳转的问题。详见 [2.1.0 更新说明](docs/releases/2.1.0-2001000.md)。

## 2.0.23

新增[鸿蒙 PC 被控（Beta）](docs/pc-host-beta.md)，默认关闭。修复仅更换中继服务器后无法使用已保存连接的问题，优化地址簿和备份恢复，调整折叠屏悬停角度。详见 [2.0.23 更新说明](docs/releases/2.0.23-2000023.md)。

GitHub Release 分别提供手机／平板和 PC 的未签名 HAP，需要自行签名。正式版请在华为应用市场搜索「芝麻远控」。自签名不会自动获得 PC 被控所需的受限权限。

## 2.0.3

优化 Mac 实体键盘识别与校准、远控重连选屏和键盘诊断隐私，改善部分多屏设备在登录阶段黑屏的问题。具体使用方法与验证边界见 [2.0.3 更新说明](docs/releases/2.0.3-2000003.md)。

## 2.0.0

新增鸿蒙 PC 多屏扩展显示、三类账号登录入口、游戏与高性能优先设置、键鼠映射手柄及屏幕按键编辑；完善二次验证、网页登录、连接安全与诊断。功能条件和验证边界见 [2.0.0 更新说明](docs/releases/2.0.0-2000000.md)。

改名范围、兼容性边界与上架材料待办见 [品牌更新说明](docs/branding-zhima.md)。

Thanks to Codex and Huawei's DevEco CLI. They made it possible for a beginner like me to build the HarmonyOS app I wanted.

感谢 Codex 和华为研发的 DevEco CLI，让我这样的小白也能做一个自己想要的鸿蒙 APP。

芝麻远控 is a HarmonyOS remote desktop client inspired by RustDesk. It is built with ArkTS/ArkUI, C++ NAPI, and a Rust networking core, targeting HarmonyOS phones, tablets, and 2-in-1 devices.

芝麻远控 是一个受 RustDesk 启发的鸿蒙远程桌面客户端，基于 ArkTS/ArkUI、C++ NAPI 和 Rust 网络核心实现，适配 HarmonyOS 手机、平板和二合一设备。

## Features / 功能特性

- Connect to RustDesk-compatible remote IDs.  
  连接兼容 RustDesk 协议的远程 ID。
- Custom ID server, relay server, API server, and server key configuration.  
  支持自定义 ID 服务器、中继服务器、API 服务器和服务器 Key。
- TCP rendezvous and relay connection support.  
  支持 TCP rendezvous 和 TCP relay 中继连接。
- Encrypted peer transport handshake.  
  支持远端传输加密握手。
- H264/VP9 video decode path through native rendering.  
  基于 Native 渲染链路支持 H264/VP9 视频解码。
- Mouse, keyboard, text input, multi-display switching, and pinch zoom/pan.  
  支持鼠标、键盘、文本输入、多屏切换、双指缩放和平移。
- Optional clipboard text synchronization.  
  支持可选的剪切板文本同步。
- Connection presets for stability, high FPS, smoothness, and lower latency.  
  提供稳定、高帧率、高流畅、低延迟等连接预设。
- Phone and tablet UI adaptation.  
  支持手机和平板界面适配。

## Project Layout / 项目结构

```text
AppScope/                  App-level HarmonyOS resources / 应用级鸿蒙资源
entry/src/main/ets/        ArkTS UI, pages, services, models / ArkTS 页面、服务和模型
entry/src/main/cpp/        Native NAPI bridge and video rendering / Native NAPI 桥接和视频渲染
entry/src/main/rust/       Rust remote desktop transport core / Rust 远程桌面传输核心
entry/libs/                Prebuilt Rust static libraries linked by CMake / CMake 链接的 Rust 静态库
tools/deveco.ps1           Local DevEco CLI wrapper / 本地 DevEco CLI 包装脚本
```

## Requirements / 环境要求

- DevEco Studio installed locally.  
  本机已安装 DevEco Studio。
- Latest `@deveco/deveco-cli`.  
  已安装最新版 `@deveco/deveco-cli`。
- HarmonyOS device or emulator with developer mode enabled.  
  已开启开发者模式的 HarmonyOS 真机或模拟器。
- PowerShell on Windows.  
  Windows PowerShell 环境。

This repo includes `tools/deveco.ps1`, which points to the local DevEco Studio installation used during development. If your DevEco Studio path is different, update the `$devecoPath` value in that script.

仓库内置 `tools/deveco.ps1`，用于固定本地 DevEco Studio 路径并调用 DevEco CLI。如果你的 DevEco Studio 安装路径不同，请修改脚本中的 `$devecoPath`。

## Build / 构建

Debug build / Debug 构建：

```powershell
.\tools\deveco.ps1 build --build-mode debug
```

Release build / Release 构建：

```powershell
.\tools\deveco.ps1 build --build-mode release
```

## Run On Device / 真机运行

游戏串流的[主工程调试构建与实机测试](experiments/sunshine/README.md)使用原芝麻远控调试签名。
此可选构建在已配对的 Sunshine 画面上提供触屏和软键盘控制；普通构建和应用市场版本不因此开启串流。

List connected devices / 查看已连接设备：

```powershell
.\tools\deveco.ps1 device list
```

Install and launch / 安装并启动：

```powershell
.\tools\deveco.ps1 run --module entry
```

Install to a specific device / 安装到指定设备：

```powershell
.\tools\deveco.ps1 run --device <device-serial> --module entry
```

## Server Configuration / 服务器配置

Open the app settings and configure:

打开应用设置页，配置以下内容：

- ID server: rendezvous server, default port `21116`.  
  ID 服务器：rendezvous 服务器，默认端口 `21116`。
- Relay server: relay server, default port `21117`.  
  中继服务器：relay 服务器，默认端口 `21117`。
- API server: optional.  
  API 服务器：可选。
- Key: custom server public key.  
  Key：自定义服务器公钥。

In **Settings → Network & accounts → ID / Relay Server**, save up to 32 local profiles. Relay-only profiles keep the ID server, API and key unchanged. Full profiles replace all four fields. Choose a profile and tap **OK** to apply. Outgoing connections still use the negotiated relay.

在 **设置 → 网络与账号 → ID / 中继服务器** 中，点「新建方案」（已有方案时点「管理方案 → 新建方案」），填写名称并保存。本机最多保存 32 组。默认「仅中继」只更换中继地址，「整套配置」会同时切换 ID、中继、API 和公钥。下拉选用后核对字段，点「确定」生效。删除方案不会清空正在使用的设置。

方案列表只保存在本机，不随二维码、剪贴板或云备份分享；当前生效的配置仍沿用原来的备份规则。切换不会强制改变进行中会话的线路。作为主控时，最终中继以双方协商结果为准。

**Latency:** In **Manage profiles**, test one or all configured ID and relay endpoints. TCP setup excludes DNS time and does not log in. Under **Saved connections → ⋯ → Test latency**, direct addresses also support a TCP check. **Connect and measure** starts a normal remote session with the connection monitor open. Only a delay reported by the peer counts as session latency.

**测延迟：**「管理方案」可单测或批量测试已指定的 ID 和中继服务器，结果为 TCP 建连耗时，不含 DNS 解析。首页「已保存连接 → ⋯ → 测试延迟」可查看最近 30 分钟内的会话延迟和路线；直连地址还可单独测端口，端口测试不登录。设备 ID（含已关联 ID 的地址）点「连接并测量」才会正常发起远控并打开连接信息。会话延迟取自远端回报，不含画面编解码耗时；无回报时不估算。结果仅在本次应用运行期间保留。

The app first asks the rendezvous server for a connection path. If direct punch-through is available it tries direct connection first. If direct connection fails, or the server returns a relay response immediately, the client connects through the relay server.

连接时客户端会先向 rendezvous 服务器请求连接路径。如果可打洞，会优先尝试直连；如果直连失败，或者服务器直接返回 relay 响应，则会通过中继服务器连接。

## Connection Notes / 连接说明

- Rendezvous uses TCP port `21116`.  
  Rendezvous 使用 TCP `21116` 端口。
- Relay currently uses TCP port `21117`.  
  中继当前使用 TCP `21117` 端口。
- The current HarmonyOS client does not yet implement the full UDP/KCP relay path.  
  当前鸿蒙客户端尚未实现完整 UDP/KCP 中继链路。
- Relay smoothness depends on server bandwidth, latency, and remote encoding performance.  
  中继流畅度取决于服务器带宽、网络延迟和远端编码性能。

## Notes / 注意事项

- The Rust core is linked into `libentry.so` through prebuilt static libraries in `entry/libs/`.  
  Rust 核心通过 `entry/libs/` 中的预编译静态库链接进 `libentry.so`。
- Local files such as signing materials, build outputs, dependency folders, and local DevEco settings are ignored by Git.  
  签名文件、构建产物、依赖目录和本地 DevEco 配置已通过 Git 忽略。
- Clipboard synchronization should be enabled deliberately because clipboard contents may contain private data.  
  剪切板同步可能涉及隐私内容，建议按需开启。
- This project is still under active development. APIs and behavior may change.  
  本项目仍在开发中，接口和行为后续可能调整。

## Contributors & Acknowledgments / 贡献者与致谢

- [@zzmzz](https://github.com/zzmzz)：感谢你在 [PR #7](https://github.com/oliverhy/StarRustDesk/pull/7) 中提出「上画面下键盘」的分屏交互方案，在 Pura X Max 上实测半折布局，并提供布局说明和回归测试。

## License / 许可证

No license has been selected yet. Add a license before publishing this project publicly.

当前尚未选择许可证。如需公开发布，请先补充合适的开源许可证。
