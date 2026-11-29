# AntiGravity Switcher

原生 macOS SwiftUI 应用，用于管理多个 AntiGravity 账号的本地实时配额查看、模式 A 单实例一键切号与官方客户端直接登录。

## 特性
- **纯本地零维护**：通过本机 `~/.gemini/antigravity/daemon/hub_*.json` 探测正在运行的语言服务状态，不硬编码远程私有接口。
- **模式 A 无损切号**：原子保存与恢复认证会话及钥匙串凭证，保留同一套插件与工作区习惯，列表顺序固定。
- **官方客户端直接登录**：直接拉起干净的官方 `Antigravity.app` 完成 Google 登录，不受登录网页改版影响。

## 构建与运行
```bash
./build_app.sh
open AntigravitySwitcher.app
```
要求：macOS 14+，Swift 6.0+。
