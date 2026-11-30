# AntiGravity 账号机制与 Swift 原生架构

> 什么时候读：修改切号逻辑、官方登录流程、额度探测或打包构建时必读。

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
  1. 自动保存当前账号档案并退出 `Antigravity.app`。
  2. 清理当前认证文件集与 Keychain 凭证，拉起干净的官方 `Antigravity.app`。
  3. 用户在官方界面完成 Google 登录后，应用通过轮询 `GetUserStatus`（或用户点击确认）捕获新账号邮箱与快照，追加到固定顺序的账号列表末尾。

## 4. 已确认配额规律与待验证边界

### 已确认规律
- **Pro / Ultra 账号**：`GetUserStatus` 平时返回 **5 小时窗口**的实时剩余百分比与重置倒计时（即使周额度低于 5 小时窗口，依然返回 5 小时窗口）。
- **Free / Plus（Starter）账号**：无 5 小时窗口，`GetUserStatus` 对 Gemini 返回 **周额度**；对 Claude / GPT 池本地接口固定返回 `100%`，与设置页 `0%` 不同步。

### 待验证边界：Pro 周额度归 0% 时的本地接口表现
- **问题**：当 Pro 账号的周额度真正耗尽归 `0%` 时，本地 `GetUserStatus` 是否会同步把 `remainingFraction` 设为 `0`（或省略）并把 `resetTime` 切到几天后的周重置时间？
- **届时处理与自查办法**：
  1. 遇到某个号彻底归零时，直接用 `AntigravitySwitcher` 切到另一个有额度的号（例如你的备用号），就能继续正常对话排查。
  2. 打开 Switcher 看该模型池是否已自动显示为 `剩余 0% · 周额度 · X天Yh 后重置`：若已这样显示，说明现有 `LocalQuotaProbe.swift` 逻辑直接生效，无需改动；若仍显示 `5小时窗口` 或非 `0%`，则说明本地接口未同步 Pro 周归零状态，届时在有额度的号里再按需补充处理即可。
