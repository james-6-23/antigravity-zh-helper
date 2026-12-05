# Antigravity 汉化助手 (macOS)

专为 **Google Antigravity 2.x** 与 **Zed** 桌面端打造的原生 macOS SwiftUI 中文汉化注入工具，支持一键汉化、实时同步 GitHub 社区最新词典、按版本自动备份与无损还原官方签名原版。

## 主要特性

- **原生 macOS 体验**：纯 Swift + SwiftUI 编写，支持 Apple Silicon (`arm64`) 与 Intel (`x86_64`) 通用二进制，无需安装额外桌面框架。
- **深度全量汉化**：
  - 内置 **7,800+ 条**合并精选简体中文词条（覆盖侧边栏、设置项、权限策略、模型选择与配额倒计时、自动化、插件市场、MCP、终端、文件变更、内置浏览器、快捷键等）。
  - 支持原生右键菜单 IPC 汉化、Sidecar / Swarm 伴生面板注入、Shadow DOM 监听及多段动态句式翻译。
  - 覆盖 27 个 Electron 主进程原生模块（顶部菜单栏、托盘、Dock、更新弹窗、SSH 提示与断连页等），并在顶部菜单栏 **视图 → 界面汉化（简体中文）** 提供实时开关。
- **严格防误翻隔离**：自动跳过聊天正文、助手 Markdown 回复、思考过程正文、代码块、终端、编辑器、文件树目录名及 Google/Material Symbols 图标字体。
- **安全可逆与跨版本备份**：
  - 首次注入自动按版本号备份 `app.asar`、`Info.plist`、可执行文件及 `_CodeSignature` 至 `~/.gemini/antigravity/localization-backup/<version>/`。
  - 注入前强制对全部修改模块执行 `node --check` 语法校验与 ASAR SHA-256 块完整性校验，并自动更新 `Info.plist` 哈希与保留原有 entitlements 完成本地重签名。
  - 一键即可无损还原回官方 Google 签名原版（通过 `codesign --verify --deep --strict`）。
- **Zed 原生 CoreText 汉化注入**（新增 **Zed** 页签）：
  - 针对 Rust + GPUI 原生架构的 Zed，通过写入弱引用加载命令 `LC_LOAD_WEAK_DYLIB` 加载 `libzedzh.dylib`，在 CoreText 排版层拦截非等宽界面文字并实时替换为简体中文，菜单栏 / 弹窗 / 打开面板由 AppKit swizzle 同步汉化。
  - 天然跳过等宽字体（编辑器代码正文、终端均保持原样不误翻），并支持 `{}` / `{name}` 动态占位句式匹配。
  - 完整共用按版本自动备份（`~/.gemini/antigravity/localization-backup/zed/<version>/`）、无损还原官方签名、权限引导与社区词典同步流程；支持拖入 `Zed.app` 自动识别切换页签。
  - 临时关闭 Zed 汉化：`defaults write dev.zed.Zed ZedZhDisabled -bool YES`（重新开启删掉该项即可）。
- **一键同步最新社区词典**：内置 GitHub 同步脚本，可随时拉取 Antigravity 与 Zed 社区最新词典并通过安全过滤后自动合并，快速适配后续新版本。

## 下载与安装

### 方式一：直接下载发布包（推荐）
前往本仓库右侧 **[Releases](https://github.com/james-6-23/antigravity-zh-helper/releases)** 页面下载最新的 `.dmg` 或 `.zip`：
1. 打开 `.dmg`，将 **Antigravity 汉化助手.app** 拖入 **Applications（应用程序）** 文件夹。
2. 由于应用为开源自编译本地签名，首次打开如遇 macOS 安全提示，请前往 **系统设置 → 隐私与安全性** 点击 **仍要打开**。

### 方式二：本地从源码编译
环境要求：macOS 14.0+、Xcode Command Line Tools (`swiftc`)、Python 3。

```bash
git clone https://github.com/james-6-23/antigravity-zh-helper.git
cd antigravity-zh-helper

# 编译当前架构并直接安装到 /Applications/Antigravity 汉化助手.app
./build.sh

# 或仅打包通用二进制（arm64 + x86_64）生成 dist/*.dmg 和 dist/*.zip
./build.sh --universal --package --no-install
```

## Antigravity 官方更新流程

由于 macOS 上汉化后采用本地 ad-hoc 重签名，应用内自动更新会因团队签名不一致而被系统拦截。官方发布新版本时推荐按以下 3 步操作：

1. 打开 **Antigravity 汉化助手**，点击 **「还原官方原版」**。
2. 正常更新 Antigravity（应用内更新或下载官方新版 DMG 覆盖安装）。
3. 回到助手，点击 **「同步 GitHub 词典」** → **「一键注入简体中文汉化」**。

## 自动打包发布工作流（GitHub Actions）

本仓库内置 [.github/workflows/release.yml](.github/workflows/release.yml)：
- **推送到 `main`（自动迭代发版）**：在 `macos-latest` Runner 上编译 Universal `.app`、打包 `.dmg` 与 `.zip`、生成 `SHA256SUMS.txt`，并自动计算下一个语义化版本号（若 `build.sh` 基础版本高于最新 tag 则采用该版本，否则自动递增 patch 位如 `v2.2.0 → v2.2.1`），自动打 tag 并发布 GitHub Release。
- **推送 `v*` 标签 / 手动触发 (`workflow_dispatch`)**：可指定自定义发布标签（留空则同样自动递增），并支持勾选是否在打包前先同步最新社区词典。
- **Pull Request**：自动执行语法检查与完整构建校验，上传可下载的 Build Artifact（不发布 Release）。

## 致谢

本项目的汉化词典与部分 DOM / Electron 注入思路借鉴并整合了以下优秀的 MIT 开源社区项目，特此致谢：

- [antigravity-cn-community/Antigravity-Chinese-Localization](https://github.com/antigravity-cn-community/Antigravity-Chinese-Localization)
- [qqxpee/antigravity2-cn](https://github.com/qqxpee/antigravity2-cn)
- [Silas-02/antigravity-desktop-cn](https://github.com/Silas-02/antigravity-desktop-cn)
- [TC999/zed-loc](https://github.com/TC999/zed-loc)

## License

[MIT](LICENSE)
