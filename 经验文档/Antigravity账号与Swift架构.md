# AntiGravity 账号机制与 Swift 原生架构

> 什么时候读：修改切号逻辑、官方登录流程、额度探测或打包构建时必读；排查「登录失败 / no model selected / 聊天记录空白」时先读第 5 节。

## 1. 本机实测环境（Antigravity 2.0）
- **Swift 工具链**：Apple Swift 6.4 (`arm64-apple-macosx`)
- **客户端路径**：`/Applications/Antigravity.app`
- **应用数据目录**：`~/Library/Application Support/Antigravity`
  - 关键会话/状态文件：`app_storage.json`、`credential-user-scope`、`Cookies`（及 `-journal`）、`Local Storage/`、`Session Storage/`、`Network Persistent State`、`DIPS`（及 `-wal`）
  - 无需备份的大缓存目录：`Cache/`、`Code Cache/`、`GPUCache/`、`Dawn*Cache/`、`GraphiteDawnCache/`
  - 锁文件（切号前需确保进程已退出）：`SingletonLock`、`SingletonCookie`、`SingletonSocket`
- **Keychain 凭证**：`service = "gemini"`，`account = "antigravity"`
- **运行时目录**：`~/.gemini/antigravity/`
  - 服务发现文件：`~/.gemini/antigravity/daemon/hub_<httpPort>.json`
  - 包含字段：`pid`、`httpsPort`、`httpPort`、`lsVersion`、`csrfToken`

## 2. 本地运行时额度探测（零外部网页依赖）
- 扫描 `~/.gemini/antigravity/daemon/hub_*.json`，确认对应 `pid` 仍在运行。
- 请求本地回环接口：
  - `POST http://127.0.0.1:<httpPort>/exa.language_server_pb.LanguageServerService/GetUserStatus`
  - Header：`Content-Type: application/json`、`Connect-Protocol-Version: 1`、`x-codeium-csrf-token: <csrfToken>`
  - Body：`{}`
- 返回结构：
  - `userStatus.email`、`userStatus.name`、`userStatus.planStatus.planInfo.planName`
  - `userStatus.planStatus.availablePromptCredits` / `availableFlowCredits`
  - `userStatus.cascadeModelConfigData.clientModelConfigs[]`：每项含 `label` 与 `quotaInfo: { remainingFraction, resetTime }`
- **优雅降级**：若 `hub_*.json` 不存在或接口字段变更，跳过解析并保留最近缓存值；切号与官方登录不受任何影响。

## 3. 模式 A 原子切号与官方直接登录流程
- **切换账号**：
  1. 后台自动将当前账号状态保存到临时恢复点（切号失败时自动还原）。
  2. 优雅退出 `Antigravity.app`（`NSRunningApplication.terminate()`，超时再兜底），等待 `SingletonLock` 释放。
  3. 保存当前账号的认证文件集与 Keychain 凭证到其档案目录。
  4. 将目标账号档案的认证文件集与 Keychain 凭证原子替换回原位。
  5. 重新启动 `/Applications/Antigravity.app`，待 `hub_*.json` 就绪后自动刷新一次本地额度。
- **官方客户端直接登录**：
  1. 退出 `Antigravity.app` 后再保存当前账号档案，避免会话未落盘。
  2. 清理当前认证文件集与 Keychain 凭证，拉起干净的官方 `Antigravity.app`。
  3. 用户在官方界面完成 Google 登录后，应用通过轮询 `GetUserStatus`（或用户点击确认）捕获新账号邮箱与快照。
  4. **登录完成后自动重启校准**：优雅退出刚登录的 `Antigravity.app`，重新抓取完整离线快照并再次拉起客户端，轮询等待模型列表（`clientModelConfigs`）就绪，避免未登录态启动的 Language Server 无法热加载 Token 导致模型选不了。
- **代码签名、安装与钥匙串共享**：
  - `build_app.sh` 优先使用本地信任的代码签名证书 `AntigravitySwitcher Local Signer` 签名，确保 macOS 钥匙串“始终允许”持久有效，随后默认自动退出旧进程并用 `ditto` 覆盖同步到 `/Applications/AntigravitySwitcher.app`（如需跳过可设 `INSTALL_TO_APPLICATIONS=0`）。
  - `KeychainService` 在新建 `gemini / antigravity` 钥匙串项时通过 `SecAccessCreate` 同时信任 `/Applications/Antigravity.app` 与本切换器，避免双端互相弹窗。

## 4. 已确认配额规律与待验证边界

### 已确认规律
- **Pro / Ultra 账号**：`GetUserStatus` 平时返回 **5 小时窗口**的实时剩余百分比与重置倒计时（即使周额度低于 5 小时窗口，依然返回 5 小时窗口）。
- **Free / Plus（Starter）账号**：无 5 小时窗口，`GetUserStatus` 对 Gemini 返回 **周额度**；对 Claude / GPT 池本地接口固定返回 `100%`，与设置页 `0%` 不同步。

### 待验证边界：Pro 周额度归 0% 时的本地接口表现
- **问题**：当 Pro 账号的周额度真正耗尽归 `0%` 时，本地 `GetUserStatus` 是否会同步把 `remainingFraction` 设为 `0`（或省略）并把 `resetTime` 切到几天后的周重置时间？
- **届时处理与自查办法**：
  1. 遇到某个号彻底归零时，直接用 `AntigravitySwitcher` 切到另一个有额度的号（例如你的备用号），就能继续正常对话排查。
  2. 打开 Switcher 看该模型池是否已自动显示为 `剩余 0% · 周额度 · X天Yh 后重置`：若已这样显示，说明现有 `LocalQuotaProbe.swift` 逻辑直接生效，无需改动；若仍显示 `5小时窗口` 或非 `0%`，则说明本地接口未同步 Pro 周归零状态，届时在有额度的号里再按需补充处理即可。

## 5. 登录失败 / no model selected / 聊天记录空白的三个真凶

### 5.1 语言服务不认 macOS 系统代理（表现为 context deadline exceeded）

**症状**：浏览器能正常打开 Google 登录页，回到客户端却失败。日志报
`Post "https://oauth2.googleapis.com/token": context deadline exceeded`，
客户端界面报 `Sign-in failed while exchanging authorization code`，
平时表现为 `loadCodeAssist` 失败、`no model selected`。

**原因**：`Antigravity.app/Contents/Resources/bin/language_server` 是 Go 二进制
（`strings` 可见 `net/http.ProxyFromEnvironment` 与 `httpproxy.FromEnvironment`）。
Go 的 `net/http` 只读 `HTTPS_PROXY` / `HTTP_PROXY` / `NO_PROXY` 环境变量，
**完全不读 macOS 的 SystemConfiguration 系统代理**。
Electron 主进程和系统浏览器走系统代理，所以网页侧一切正常，只有 Go 侧直连必挂 ——
这就是「浏览器登得上、客户端换不到 token」的分叉。

**判定**：`~/Library/Logs/Antigravity/language_server.log` 里出现
`dial tcp <Google IP>:443: i/o timeout` 即直连；走代理会显示 `dial 127.0.0.1:<port>`。
辅助验证：`curl --noproxy '*' -m 8 https://oauth2.googleapis.com/token` 超时，
而 `curl -x http://127.0.0.1:7897 -m 8 https://oauth2.googleapis.com/token` 秒回。

**处理**：`AntigravityBridge.launchAntigravity()` 用 `SCDynamicStoreCopyProxies`
读出系统代理，写进 `NSWorkspace.OpenConfiguration.environment` 后再拉起客户端，
Electron 主进程与 language_server 子进程都会继承。
**只写大写变量名**（`HTTPS_PROXY` 等）：Go 认大写，Chromium 主要认小写，
只设大写就不会覆盖 Electron 自身的系统代理行为。

**坑 1：Clash 的 TUN 开关打开 ≠ 已接管。**
真接管时路由表会出现 `0.0.0.0/1` 与 `128.0.0.0/1` 两条抢占默认路由、DNS 变成 fake-ip。
用 `netstat -rn -f inet | grep -E "^0/1|^128.0/1"` 验证，输出为空就是没生效，
此时直连依旧超时，光看客户端界面上的开关会误判。

**坑 2：`launchctl setenv` 别当唯一手段。**
受限环境会直接报 `Not privileged to set domain environment`；
即使在普通 shell 里成功，也只在本次登录周期有效，重启后丢失。
把它当兜底，主路径走 `NSWorkspace.OpenConfiguration.environment`。

**坑 3：手工从 Finder 双击启动客户端不带代理。**
只有经切换器拉起的进程才带注入环境。手动启动后模型列表空，属于预期行为，
点切换器里的「重启客户端」即可。

### 5.2 快照被「未登录状态」覆盖，可用备份被永久毁掉

**症状**：切号后稳定报 `You are not logged into Antigravity`，
日志里 `[auth-status] rpc=has_auth_token has_token=false`，
`model_configs.go` 报 `Auth mode is unspecified, skipping fetchAvailableModels`，
左侧聊天记录空白（会话数据其实还在 `~/.gemini/antigravity/conversations/`，只是读取 RPC 一起挂了）。

**原因**（旧实现三处缺陷叠加）：
1. `captureCurrentSnapshot` 采不到钥匙串凭证时静默跳过，残缺快照照样落盘；
2. 无条件删除并覆盖目标快照目录，不留上一版；
3. `applySnapshotDirectory` 先删现场再判断快照有没有，快照缺项 = 主动清空当前登录态，
   钥匙串缺失时甚至直接 `clearCredential()`。

结果：只要在未登录状态下切一次号，可用快照就被替换成无凭证快照，此后怎么切都登不上，
而且越切越坏。

**处理（已改）**：改成「先验证，后破坏」。
- `validateSnapshotDirectory` 要求 `app_storage.json` 存在、钥匙串备份非空，否则直接中止；
- 钥匙串先写，写不进去就抛错，此时现场一个字节都还没动；
- 快照里没有的项保留现场，不主动删除；
- 覆盖前把旧快照挪成 `.prev_*` 目录，只保留最近一份；
- 当前客户端未登录、而目标快照带着可用凭证时，拒绝覆盖。

**自查**：`ls ~/Library/Application\ Support/AntigravitySwitcher/Snapshots/snap_*/keychain_gemini_antigravity.bin`，
哪个账号的快照缺这个文件，就说明它的备份已经废了。

### 5.3 已损坏快照的凭证如何找回

**备份文件格式**：`keychain_gemini_antigravity.bin` 内容是 `go-keyring-base64:<base64>`，
解码后是 `{"token":{access_token, refresh_token, expiry, token_type, expires_in}, "auth_method", "id_token_email", "writer_id"}`。
同目录的 `credential-user-scope` 是 17 字节的 `u<hex>` 用户标识，**必须与 keychain 同源**，
单独补一个没用。

**救活的前提**：`access_token` 基本都过期了，能不能救活取决于 `refresh_token`。
只要 `oauth2.googleapis.com/token` 通，刷新时能自动换新；不通则换什么都失败。
所以顺序永远是 **先修网络，再补凭证**，反过来做是白费功夫。

**写入钥匙串**：
```bash
security add-generic-password -s gemini -a antigravity \
  -w "$(cat keychain.bin)" \
  -T /Applications/Antigravity.app \
  -T <切换器.app 的绝对路径> -U
```
`-T` 列出的应用获得完整读写权限，漏了哪个，那个应用就会弹授权框或直接读写失败。
不要用 `-A`（允许所有应用），会放宽到任何进程可读。
