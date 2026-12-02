# AntigravitySwitcher 工作区指南

## 是什么
本仓库是 macOS 原生 Swift 应用 **AntiGravity 账号管家**（`AntigravitySwitcher`），实现多账号实时额度查看、模式 A 单实例一键切号、官方客户端直接登录。

## 目录
- `AGENTS.md`：本工作区索引与读取规则
- `Package.swift` & `Sources/`：macOS 原生 SwiftUI 应用源码
- `Resources/`：应用图标资源（`AppIcon.icns`）
- `build_app.sh`：Release 编译、签名并同步安装到 `/Applications/AntigravitySwitcher.app`（同时保留根目录副本）
- `经验文档/`：按领域沉淀的机制说明、避坑记录与架构约定
- `不推送/`：本地个人备份或敏感数据目录（已被 gitignore 忽略）

## 读取规则
- 涉及 AntiGravity 本地存储路径、切号流程、额度探测或 Swift 构建问题时，先读 `经验文档/` 对应文档再动手。
- 每次改动源码后，必须通过 `build_app.sh` 重新打包签名并同步覆盖 `/Applications/AntigravitySwitcher.app`（平时从「应用程序」启动，只更新仓库根目录不会生效）。
- 任何情况下，密码、OAuth Token、客户隐私不进文档。

## 经验索引

### `经验文档/Antigravity账号与Swift架构.md`
- 什么时候读：修改切号逻辑、官方登录流程、额度探测或打包签名时必读；遇到登录失败、`no model selected`、聊天记录空白先读第 5 节
- 包含什么：本机 AntiGravity 存储路径布局、模式 A 原子快照切换步骤、本地探测与降级策略、语言服务代理注入原理、快照防覆盖保护和凭证救援手法
- 不用读：仅调整纯 UI 颜色、间距等视觉微调时不用读
