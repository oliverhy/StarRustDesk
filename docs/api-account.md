# 服务器账号与 API 地址簿

入口：设置 → 服务器账号 / API 地址簿。

支持官方 RustDesk Server Pro 和兼容 RustDesk API 的第三方服务（例如 lejianwen/rustdesk-api）。SCTGDesk 的 GitHub 登录兼容范围见下文。
使用其兼容 RustDesk 客户端的 `/api` 接口，不是管理后台页面，也不是 ID / 中继端口。

## SCTGDesk 的 GitHub 登录

选择第三方 API，填写服务提供的 HTTPS 地址，刷新登录方式后点「继续使用 GitHub」。无需删除本地连接、清除已保存登录或开启 HTTP。

[SCTGDesk 的授权接口](https://github.com/sctg-development/sctgdesk-server/blob/sctg-v1.1.16-sctg.15/crates/api-server/src/lib.rs#L1732-L1741) 将 Base64 解码结果当作 UTF-8。对非官方地址的第三方旧式 `oidc/github` 入口，客户端复用可打印的文本标识，或用本机安装标识和当前 API 地址生成稳定的 32 字节文本标识后再编码。此标识仅用于识别设备，不是登录凭据。授权、轮询、二次验证和加密回退使用同一标识。恢复和注销仍使用原令牌对应的标识，不覆盖安装标识、旧版 UUID 或远控 ID。

诊断中的 `web_identity` 只记录格式选择（`text_existing`、`text_derived` 或 `unavailable`）。`web_start_rejected reason=uuid_rejected` 表示服务器明确拒绝设备标识；HTTP 500 本身不能确定原因。不要提供设备标识、令牌或授权链接。

## 网页登录的加密回退

GitHub 等网页登录优先使用 HTTPS。获取登录方式、申请授权地址、查询授权结果时，若遇到指定网络故障或 HTTP 5xx，对本次请求最多再尝试一次 RustDesk 加密 TCP 代理。仅限同主机的自建 API 和 ID 服务，需配置并验证公钥，服务端还需支持 HTTP 代理协议。不同主机、公共服务、WebSocket 模式及明文 HTTP 不启用此回退。

HTTP 4xx、跳转、证书异常、无效响应和已取消的请求不会触发代理；不会代发账号密码、二次验证码、Bearer 令牌或地址簿操作。网页登录仍须通过原有安全校验，连接权限认证的勾选状态不变。

诊断中按请求编号查看 `web_http_failure`、`web_proxy`、`request_end`。响应类型只是格式提示，不表示已确定故障来源。只需提供这些脱敏行，不要发送授权地址、账号、凭据或返回正文。

## 当前范围

- 账号密码登录、退出、恢复本机记住的登录。
- 服务器提供的 GitHub 等网页登录（OIDC），授权在浏览器中完成。
- 官方邮箱验证码和 TOTP 二次验证。
- 新版个人及共享地址簿、旧版 `/api/ab` 地址簿格式。
- 查看设备名称、ID、平台和标签，勾选后导入本地已保存连接。
- 已存在相同 ID 时跳过，不覆盖本地名称、密码、分组和连接参数。
- 新导入设备存入“地址簿 · 名称”分组，不导入服务端密码或密码哈希。
- 兼容分页响应，检测部分第三方版本忽略分页造成的列表不完整。

本次不包含管理后台功能、设备注册管理、服务端地址簿编辑及双向同步。
不会自动把本地连接上传到 API 服务器。
若用户原本开启华为个人云同步，导入后的本地连接会按既有云同步设置处理。

## Pro 连接权限认证

先在服务器配置中填入同一套服务的 ID 服务器、必要的中继地址和正确公钥。
登录时可勾选“用于当前自建 ID 服务器的连接权限认证”。
账号 token 用于 PunchHoleRequest / RequestRelay，不作为远端设备密码。
远控与独立文件传输均使用此绑定。符合安全条件的 Server Pro 首次可预选，第三方 API 需手动勾选。只使用地址簿或网页登录无需勾选。

令牌只绑定登录时的 ID 服务器及公钥，不跟随网络切换或服务器发现结果扩散。
发送前必须完成 ID 服务器签名验证和加密握手；失败时不把 token 明文发送，也不自动降级。
这比上游部分旧服务器的明文兼容回退更严格；不支持加密账号认证的服务器请仅使用地址簿模式。
修改服务器配置后需要重新登录并绑定，API 地址不自动改写 ID / 中继地址。

## 安全与退出

- 默认 HTTPS；HTTP 必须明确勾选风险确认。
- 不忽略证书错误，不自动跟随 HTTP 重定向，不向诊断日志记录账号密码、token、验证码或响应正文。
- “记住登录”仅保存 token 到 HarmonyOS AssetStore，禁止同步；不保存账号密码。
- 账号安全存储与连接备份、个人云同步隔离；它们最多包含 API 地址，不包含账号令牌。
- native 连接令牌仅保留内存，不写入常规配置文件。
- 退出、HTTP 401、服务器配置变化会清除 native 令牌。安全存储删除失败时，本机退出标记阻止下次恢复旧令牌。
- 网络异常时服务器注销可能未完成，会明确提示；可在服务端撤销会话。

## 验证

`tools/test-api-account.cjs`：模拟两类服务的登录、二次验证、地址簿分页、重定向拦截、令牌生命周期和安全导入。
Rust 单元测试覆盖网络/公钥绑定及账号 token 注入；还需真实 Pro 和第三方服务端联调确认部署差异。
未提供真实 API 地址和测试账号，因此不能把编译及模拟测试成功等同于线上登录、共享权限、认证远控已验证。

## 上游依据

- https://github.com/rustdesk/rustdesk/blob/master/flutter/lib/models/user_model.dart
- https://github.com/rustdesk/rustdesk/blob/master/flutter/lib/common/hbbs/hbbs.dart
- https://github.com/rustdesk/rustdesk/blob/master/flutter/lib/models/ab_model.dart
- https://github.com/rustdesk/rustdesk/blob/master/src/client.rs
- https://github.com/lejianwen/rustdesk-api/blob/master/http/router/api.go
- https://github.com/lejianwen/rustdesk-api/blob/master/http/controller/api/login.go
- https://github.com/lejianwen/rustdesk-api/blob/master/http/controller/api/ab.go
