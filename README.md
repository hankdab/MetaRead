# 元阅 MetaRead

<p align="center">
  <img src="Sources/NovelReaderApp/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-128.png" alt="元阅" width="80" />
</p>

<p align="center">
  <b>一款管理和阅读个人藏书的开源阅读器</b><br/>
  iPhone · iPhone Duo · iPad · macOS · tvOS · Android · HarmonyOS
</p>

<p align="center">
  <a href="#功能特性">功能特性</a> •
  <a href="#截图">截图</a> •
  <a href="./PRIVACY.md">隐私政策</a> •
  <a href="#安装与运行">安装与运行</a> •
  <a href="#致谢">致谢</a> •
  <a href="#许可证">许可证</a>
</p>

<p align="center">
  <a href="./README_EN.md">English</a>
</p>

---

## 简介

**元阅（MetaRead）** 可以把本地藏书放上书架，点封面或书形图标继续阅读。书脊取色自封面，图标里的白色面积表示已读比例。未读时全黑，读到一半时黑白各半，读完后全白。

| 平台 | 功能与构建入口 |
| --- | --- |
| iPhone、iPhone Duo、iPad、Mac | 原生 SwiftUI，支持 TXT、EPUB、PDF、本地书库、[阅读服务器](https://github.com/hectorqin/reader)、[go-novel-dl](https://github.com/guohuiyuan/go-novel-dl)、WebDAV 和书源搜索。[编译说明](#安装与运行) |
| Apple TV | [tvOS 阅读服务器客户端](./Sources/NovelReaderTVApp) |
| Android 手机 | [Android 工程](./Android/YuanYueAndroid/README.md)，支持本地 TXT、EPUB 和独立的阅读服务器页面 |
| HarmonyOS 手机 | [鸿蒙工程](./HarmonyOS/YuanYueHarmony/README.md)，与 Android 共用[离线书架与阅读器](./MobileReader/README.md) |

中国大陆通过本仓库提供源码。iOS 版也可在已开放的 [App Store](https://apps.apple.com/app/id6766032127) 地区获取。各端本地书库与进度独立保存。

本项目的服务端接口协议借鉴了 **[hectorqin/reader](https://github.com/hectorqin/reader)**（阅读3 服务器版），在此特别感谢该项目及其社区的贡献。

## 功能特性

以下介绍 iOS、iPadOS 和 macOS 的主要功能。Android 与 HarmonyOS 的导入格式、存储和离线限制见[普通手机版说明](./MobileReader/README.md)。

### Mac 书架和并排阅读

<p align="center">
  <img src="docs/screenshots/v0.2.2/mac/01-Shelf.png" width="49%" alt="Mac 书架和封面取色书脊" />
  <img src="docs/screenshots/v0.2.2/mac/02-Reader.png" width="49%" alt="Mac 上并排查看书架和阅读正文" />
</p>

当前主分支为 iPhone、iPad、Mac、Android 和鸿蒙统一了红日与翻页图标。书架里的黑白进度图标保持不变。Mac 版可在同一窗口中并排查看书架和正文。[查看 Mac 设置截图](./docs/screenshots/v0.2.2/mac/03-Settings.png)

普通 Mac 版沿用旧书库。Mac App Store 版有独立沙盒，首次迁入时请先退出旧版，再进入「设置 → 备份 → 从旧版 Mac 迁入图书」。选择 `~/Library/Application Support/NovelReaderApp` 文件夹。迁入只追加未重复的本地 TXT、EPUB、PDF 和阅读进度。缺少原件的 PDF 会跳过。网络书、服务连接、密钥和自定义字体需另行添加。旧库不会被改写。

### v0.2.2 · 划词翻译与联网搜索

<p align="center">
  <img src="docs/screenshots/v0.2.2/txt-menu.png" width="31%" alt="选区菜单显示服务商" />
  <img src="docs/screenshots/v0.2.2/txt-result.png" width="31%" alt="翻译与原文对照" />
  <img src="docs/screenshots/v0.2.2/epub-result.png" width="31%" alt="夜间阅读中的联网搜索来源" />
</p>

<p align="center"><em>iPhone 模拟器实拍。示例书籍和两家服务的返回内容均为测试样本。</em></p>

1. 打开「设置 → 书源与检索 → 翻译与联网搜索」，选择 OpenAI 或 DeepSeek，输入该服务的 API Key 并点「保存密钥」。两把密钥分别保存在本机钥匙串，可单独替换或清除。无需配置即可继续本地阅读。
2. 翻译默认使用简体中文。可以切换目标语言、编辑模型名称并点「应用模型」。默认模型为 `gpt-5.4-mini` 和 `deepseek-flash`。请确认账号权限和用量，ChatGPT 订阅不包含 OpenAI API 费用。
3. 在 TXT、EPUB 等文字章节中长按并拖选，滚动模式和有文本层的 PDF 可用系统选区。Mac 选中文字后右键。在菜单点带服务商名称的「翻译」或「搜索」。译文可复制，搜索结果可点来源。点关闭返回原位置。iPhone 可向上拉开长结果，Duo 检测到足够大的另一侧分区时优先使用该区域。

选中文字本身不会发出请求。点击功能或重试才会将所选片段（最多 4,000 字符）及必要的模型、语言或检索参数发给菜单所示的服务。请避免发送敏感内容。服务商可能使用搜索合作方处理查询，打开来源时浏览器会访问相应网站。取消可以停止客户端等待，已经提交的请求可能仍产生费用。

[OpenAI 搜索](https://developers.openai.com/api/docs/guides/tools-web-search/)从 Responses API 获取带引用的回答，需要支持 Web Search 的模型。[DeepSeek 搜索](https://api-docs.deepseek.com/guides/search/)直接返回带链接的检索条目和摘要，不额外调用对话模型。无有效来源时会提示重试，应用不会自动换用另一家服务。扫描版 PDF 无可用文本时不提供划词。

### v0.2.0 亮点
- **iPhone Duo 折叠屏与沉浸式阅读**：外屏上下分区书架、展开双页对开阅读、右侧竖向悬浮工具栏（4 秒自动隐藏）与横屏滚动双指滑动收起目录。
- **高帧率双引擎渲染**：CoreText `CTFramesetter` 横向分页 + 单 `UITextView` 原生纵向滚动，搭配多级字体/排版缓存与 UTF-16 字符级进度恢复。
- **PDF 原生支持（PDFKit）**：支持本地与 NAS 导入 PDF，提取目录大纲与首页封面，横屏展开自动双页对开并适配中性背景画布。
- **EPUB 与存储升级**：保留段落换行、支持内嵌插图图文混排；SQLite 元数据与章节正文分层存储并兼容旧版库无损迁移，沙盒容器重定位路径自动修复。
- **go-novel-dl 与字体扩展**：支持 go-novel-dl 搜索/目录/按需章节/导出，内置霞鹜文楷、朱雀仿宋与中文标点占位收紧。

### 阅读体验
- 沉浸式阅读界面，支持字号、行距、段距、加粗调节
- 多种主题配色（浅色 / 深色 / 护眼暖色）
- 章节目录快速跳转
- iPad/macOS 宽屏双页阅读模式
- macOS 可自由调整窗口大小

### 书架管理
- 连接 [阅读（Legado）服务器](https://github.com/hectorqin/reader) 自动同步书架
- 通过设置配置服务器地址，启动不强制等待网络连接
- 本地 TXT / EPUB / PDF 文件导入与目录解析
- 书籍格式/状态标签、阅读进度追踪

### 书源与发现
- 可配置书源规则，支持 CSS 选择器、XPath、JSONPath
- 兼容 Legado 书源 JSON 格式导入
- JavaScriptCore 脚本引擎支持
- 在线搜索与加入书架

### NAS 与下载
- WebDAV 协议浏览 NAS 文件
- Bonjour/mDNS 局域网自动发现
- 后台下载队列，支持 App 重启恢复
- 章节级缓存管理，支持离线阅读

### 数据与同步
- SQLite 分层本地持久化 + FTS 全文搜索
- 书库备份与恢复
- NAS 密码 Keychain 安全存储
- CloudKit 阅读状态同步（骨架）

## 截图

<p align="center">
  <img src="docs/screenshots/v0.2.1/binding.png" width="100%" alt="《边城》《城南旧事》《瓦尔登湖》的书脊与封面配色" />
</p>

<p align="center">
  <img src="docs/screenshots/v0.2.1/duo-0.png" width="39%" alt="iPhone Duo 外屏，未读，书形图标全黑" />
  <img src="docs/screenshots/v0.2.1/phone-50.png" width="28%" alt="普通手机，已读 50%，书形图标一半白一半黑" />
  <img src="docs/screenshots/v0.2.1/phone-100.png" width="28%" alt="普通手机，已读 100%，书形图标全白" />
</p>

<p align="center"><em>从左到右依次为 iPhone Duo 外屏未读、普通手机已读一半和读完后的书架。</em></p>

[服务器设置](./docs/screenshots/service.png) · [字体设置](./docs/screenshots/font.png)

## 安装与运行

### Android 与 HarmonyOS

克隆本仓库后，在根目录执行 `python3 MobileReader/prepare.py`。脚本会同步离线资源，在首次运行时生成未签名的鸿蒙配置，并保留已有配置。构建、测试与签名步骤见[手机版指南](./MobileReader/README.md)。连接阅读服务器时，请填写自己的服务地址。

### Apple 平台环境

- Swift Package 使用 Swift 6.2 或更高版本。真机运行请在 Xcode 中选择自己的开发团队并设置对应的签名。
- iOS 17+ / macOS 14+ / tvOS 17+

### 编译 Apple 版本

```bash
# 克隆仓库
git clone https://github.com/hankdab/MetaRead.git
cd MetaRead

# 命令行编译
swift build
swift test

# 或打开 Xcode 工程
open NovelReader.xcodeproj
```

修改 `project.yml` 或添加 Swift 文件后，用 `bash scripts/generate-xcode.sh` 重新生成工程。普通 Mac 构建沿用原有应用标识。只有构建 Mac App Store 版时，才给 `NovelReader-macOS` 传入 `-xcconfig Config/MacAppStore.xcconfig`。该配置启用沙盒、旧书库迁入和按服务商分别授权的划词请求。自行分发时需要使用自己团队的签名与包名。可以用以下命令单独验证这个配置的 Swift 逻辑。

```bash
swift test -Xswiftc -DMAC_APP_STORE
```

### 连接阅读服务器

1. 部署 [阅读服务器（reader）](https://github.com/hectorqin/reader)
2. 打开元阅 App，按引导填写服务器 IP 和端口
3. 书架将自动同步

## 项目结构

```
Sources/NovelReaderApp
├── App/          # 应用入口、根视图
├── Core/         # 数据模型、AppStore、服务引擎
├── Views/        # UI 视图
│   ├── Discover/   # 发现页
│   ├── Downloads/  # 下载管理
│   ├── NAS/        # NAS 文件浏览
│   ├── Reader/     # 阅读器
│   ├── Settings/   # 设置
│   ├── Shared/     # 共享组件
│   └── Shelf/      # 书架
└── Resources/    # 资源文件

Sources/NovelReaderTVApp   # tvOS 阅读服务器客户端
```

## 致谢

- **[hectorqin/reader](https://github.com/hectorqin/reader)** — 阅读3 服务器版，本项目的服务端接口协议借鉴于此
- **[gedoor/legado](https://github.com/gedoor/legado)** — 阅读3 Android 客户端，书源规则格式的原始来源

## 许可证

项目代码使用 [MIT License](./LICENSE)。内置字体遵循 [SIL Open Font License 1.1](./Sources/NovelReaderApp/Resources/Fonts/README.md)，手机版使用的 fflate 保留[原项目 MIT 声明](./MobileReader/web/vendor/fflate.LICENSE)。
