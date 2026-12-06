<div align="center">
  <img src="docs/assets/arcshelf-icon.svg" width="88" height="88" alt="ArcShelf 图标" />
  <h1>ArcShelf 社区版</h1>
  <p>从本地书库开始，阅读由你选择</p>
  <p>Android 小说与漫画阅读器 · 本地优先 · APK / JSON 插件 · 免费非商用</p>
  <p>
    <a href="https://github.com/Jevil961/arcshelf-community/releases/latest">下载安装</a> ·
    <a href="docs/GETTING-STARTED.md">使用入门</a> ·
    <a href="#项目架构">项目架构</a> ·
    <a href="#开发入门">开发入门</a> ·
    <a href="https://github.com/Jevil961/arcshelf-community/issues">反馈问题</a>
  </p>
</div>

ArcShelf 将小说、漫画、本地图书和用户自选来源放在同一套阅读体验中。你可以直接导入文件离线阅读，也可以按需添加插件，搜索和浏览有权访问的内容。

应用无需注册，没有会员、广告或私有后台依赖。首次安装不附带书源、插件或插件仓库。

## 功能一览

| 功能 | 可以做什么 |
| --- | --- |
| 本地图书 | 导入 TXT、文本 EPUB、CBZ、ZIP 或单本书的文件夹，整理封面与章节 |
| 小说与漫画阅读 | 调整字号、主题、图片宽度和翻页方式，选择手动换章、自动换章或跨章连续阅读 |
| 收藏与继续阅读 | 在书架收藏作品、查看最近阅读，从保存的章节和页面继续 |
| 搜索与发现 | 通过已启用的插件浏览作品、加载下一页，汇总多来源搜索结果，在详情中切换来源 |
| 插件市场 | 自动发现作者发布的 APK 与 JSON，浏览介绍、截图和更新记录，按需安装 |
| 插件管理 | 添加、启用、停用、更新或卸载 ArcShelf APK 插件，导入与管理 JSON 规则 |
| 离线下载 | 下载选定章节，查看进度，暂停、恢复或取消；完整写入的章节才计为完成 |
| 应用更新 | 检查 GitHub 正式版本，自选下载安装，支持永久关闭自动提醒并保留手动检查 |
| 阅读外观 | 封面氛围背景、亮色与暗色主题、跟随系统外观，以及阅读页独立设置 |

同名搜索结果按作品类型、规范化标题和作者信息分组；续作、不同书名或作者冲突的小说不会简单合并。插件是否支持发现、分类与搜索，取决于它实际提供的能力。

发现页的自动模式使用率先返回有效内容的来源，也可以手动选择来源。

## 下载安装

前往 [最新发行版](https://github.com/Jevil961/arcshelf-community/releases/latest)，下载名称以 `arm64-v8a-release.apk` 结尾的安装包。

| 项目 | 当前支持 |
| --- | --- |
| 系统 | Android 7.0 / API 24 及以上 |
| 正式安装包 | ARM64 / `arm64-v8a` |
| 应用 ID | `com.arcshelf.community` |
| 网络 | 本地图书可离线阅读；获取在线内容、插件和应用更新需要网络 |

在 **我的 → 应用更新** 或 **阅读与外观 → 检查更新** 中查看新版本与更新说明。自动检查连接失败时保持安静，发现新版也由你选择是否安装。提醒菜单选择 **不再提醒**，或关闭更新页的 **新版本提醒**，即可长期停止自动检查和提示；手动检查始终可用。

当前发行目标为 Android。Flutter 框架本身支持其他平台，不代表本项目已适配 iOS、桌面或 Web；APK 插件、本地文件选择与脚本隔离使用 Android 原生能力。

## 第一次使用

### 直接阅读本地图书

1. 打开 **本地 → 导入图书**，选择文件或一本书的文件夹。
2. 等待章节与封面整理完成，在书库中打开图书。
3. 选择章节开始阅读，之后可从 **继续阅读** 或 **书架 → 最近阅读** 返回。

单个 TXT 会尝试按章节标题拆分；文本 EPUB 按书脊顺序读取。漫画可使用图片压缩包或按章整理的文件夹。章节和图片按自然顺序排列，例如 `1、2、10`。

```text
我的漫画/
├── cover.jpg
├── 第01话/
│   ├── 001.jpg
│   └── 002.jpg
└── 第02话/
    └── 001.jpg
```

导入时选择 `我的漫画` 这个单本书目录。小说的独立 TXT 章节、章节内分段文件、支持的编码与大小限制，见 [使用入门](docs/GETTING-STARTED.md)。

### 按需添加在线来源

在 **插件 → 添加来源** 中选择：

| 方式 | 适合的情况 | 操作 |
| --- | --- | --- |
| 插件市场 | 想直接寻找可安装的插件 | 进入插件市场，浏览介绍并选择下载安装 |
| 网络 JSON / 本地 JSON / 粘贴规则 | 已有兼容的小说或漫画规则 | 解析后预览名称、类型与兼容提示，再选择导入 |
| APK 插件 | 已有 ArcShelf API 1 插件文件 | 进入插件管理，核对作者证书，完成系统安装后返回应用管理与启用 |
| APK 仓库 | 希望按需选择插件并检查更新 | 添加 HTTPS 描述地址或 GitHub 仓库，核对发布者指纹，再选择插件安装 |

启用来源后，在 **发现** 中选择小说或漫画，也可以直接搜索。没有发现接口的插件仍可用于搜索；首次安装时发现页为空是正常情况。

**连接 ArcShelf 插件仓库：** 进入 **插件 → 插件仓库**，点击 **添加 ArcShelf 仓库**，核对发布者后确认。客户端关联 [Jevil961/arcshelf-extensions](https://github.com/Jevil961/arcshelf-extensions)，按需安装小说或漫画插件；首次打开不会自动订阅或安装。也可手动添加自己的仓库。

停用或卸载插件会保留本地图书与阅读记录；尚未下载的在线章节仍需要可用来源。应用不会自动添加其他仓库或安装推荐插件。

## 插件能力与兼容范围

ArcShelf 提供两种扩展路径，统一接入作品、目录和章节模型。

| 扩展类型 | 运行方式 | 支持范围 |
| --- | --- | --- |
| ArcShelf APK | 独立 Android 应用，通过 API 1 与主应用通信 | 搜索、发现、详情、目录、小说正文或漫画图片；独立安装、更新与卸载 |
| JSON 规则 | 主应用中的通用解析器；纯 JavaScript 转换在 Android 隔离进程执行 | ArcShelf JSON、阅读 3.x 与异次元常见平面字段；CSS、XPath、JSONPath、GET/POST、目录及正文分页 |

**格式兼容有明确边界。** 现成 Mihon / Komikku APK 使用不同接口，不能直接运行。JSON 规则目前不支持完整 Java 桥接、`java.ajax`、WebView、网页登录、外部 jsLib、跨请求存储及音视频来源；请求内容仅支持 UTF-8。导入预览与运行错误会提示已识别的不兼容项。

编写规则见 [JSON 插件规范](docs/JSON-PLUGINS.md)；开发独立 APK、配置仓库签名及更新索引见 [APK 插件与仓库](docs/APK-PLUGINS.md)。SDK 位于 [plugins/sdk](plugins/sdk)，默认不强制绑定官方宿主证书。

插件作者可使用自己的证书或 MT 等工具签名，无需官方签名。客户端不要求同时具备 v1、v2、v3；APK 必须能通过目标 Android 系统验证，并实现 ArcShelf API 1。升级同一个插件需保留作者证书，仓库安装还会核对已发布的散列与证书。


## 自动发现插件市场

ArcShelf 3.0.7+81 起可在插件市场直接浏览 GitHub 作者发布的 APK 与 JSON 插件，查看介绍、图标、截图和更新记录，再选择安装。作者在自己的仓库发布，无需向 ArcShelf 投稿或等待上架审核；[作者指南与模板](https://github.com/Jevil961/arcshelf-extensions/blob/main/docs/marketplace.md) 说明完整格式。

首次安装仍没有书源，浏览不会订阅仓库或启用来源。APK 安装前验证作者签名仓库，再由 Android 确认；JSON 下载核对大小和 SHA-256，逐项预览兼容性与来源冲突。停用或卸载保留离线图书和阅读进度。发现依赖 GitHub 网络与搜索收录，可手动添加作者仓库或本地导入。

## 项目架构

项目以 Flutter 页面、状态管理、内容适配、本地存储和 Android 原生能力分工。在线来源统一接入 `BaseProvider`，本地图书直接进入离线存储与阅读流程。

```mermaid
flowchart TD
    UI[Flutter 页面与阅读界面] --> Stores[Provider / ChangeNotifier 状态管理]
    Stores --> Local[本地导入、书架、阅读进度与离线存储]
    Stores --> Engine[CrawlerEngine / ManagedProvider]
    Engine --> JSON[JsonRuleProvider / 规则解析]
    Engine --> APK[AndroidPluginProvider / 原生通道]
    JSON --> Sandbox[隔离进程中的纯脚本转换]
    APK --> Plugin[独立 APK 插件进程]
    Local --> Disk[SQLite、文件与本机偏好]
```

| 目录 | 职责 |
| --- | --- |
| [`lib/main.dart`](lib/main.dart)、[`lib/app.dart`](lib/app.dart) | 应用初始化、状态注入、主题和根路由 |
| [`lib/screens/`](lib/screens) | 本地、书架、发现、插件、详情、阅读与设置页面 |
| [`lib/stores/`](lib/stores) | 内容搜索、阅读、下载、书架与插件状态协调 |
| [`lib/core/crawler/`](lib/core/crawler) | 用户来源注册、统一 Provider 接口、请求合并与短期缓存 |
| [`lib/core/rules/`](lib/core/rules) | JSON 来源模型、规则求值、正文及目录分页、脚本桥接 |
| [`lib/core/storage/`](lib/core/storage)、[`lib/core/downloader/`](lib/core/downloader) | 离线元数据、内容文件、章节完整提交与取消清理 |
| [`lib/services/`](lib/services) | 本地导入、阅读位置、书架持久化、插件仓库和应用更新 |
| [`lib/models/`](lib/models)、[`lib/widgets/`](lib/widgets) | 作品与章节模型、搜索分组、通用界面和动效 |
| [`android/app/src/main/`](android/app/src/main) | 文件选择、插件通信、脚本隔离、安装校验与下载前台服务 |
| [`plugins/sdk/`](plugins/sdk) | ArcShelf API 1 的 Android 插件 SDK |
| [`test/`](test)、[`integration_test/`](integration_test) | Flutter 回归测试与 Android 设备集成测试 |
| [`scripts/`](scripts)、[`.github/workflows/`](.github/workflows) | 公开边界检查、签名构建、仓库工具和 CI |

阅读位置先保存到本机，章节切换与离开阅读页会提交当前位置。导入和下载使用暂存与完整性检查，避免把半章当作完成内容。插件停用、规则更新或撤销会使旧在线请求失效，已保存的离线内容独立保留。

更详细的启动顺序、模块协作、存储分工及改动入口见 [架构说明](docs/ARCHITECTURE.md)。

## 开发入门

### 环境准备

以下版本与仓库配置及 CI 对齐：

| 工具 | 版本 / 要求 |
| --- | --- |
| Flutter / Dart | Flutter 3.47.2，随附 Dart 3.13.2 |
| Java | JDK 21 |
| Android SDK | Platform 36、Build Tools 36.0.0、Platform Tools |
| Python | 3.13，用于仓库检查与签名工具 |
| 调试设备 | Android 真机或模拟器；先确认 `flutter doctor -v` 检查通过 |

仓库根目录就是 Flutter 工程，无需启动服务器、Docker 或手工建立数据库。

### 获取源码并运行

```sh
git clone https://github.com/Jevil961/arcshelf-community.git
cd arcshelf-community
flutter doctor -v
flutter doctor --android-licenses
flutter pub get
flutter devices
flutter run
```

连接多个设备时，用 `flutter run -d <设备ID>` 选择目标。调试包使用 `com.arcshelf.community.debug`，可与正式版并存，数据各自独立。

### 提交前检查

在工程根目录执行：

```sh
python -m pip install -r requirements-tools.txt
python -m compileall -q scripts
python scripts/check_community_boundaries.py
python scripts/check_public_repository.py --history
python -m unittest discover -s scripts/tests -q
flutter test
flutter analyze --fatal-infos
flutter build apk --debug --target-platform android-x64
```

最后一项与 CI 的 x86_64 模拟器构建一致。Android 原生与 SDK 单元测试在 `android` 目录执行：

```powershell
cd android
.\gradlew.bat :app:testDebugUnitTest :source-plugin-sdk:testDebugUnitTest
cd ..
```

Linux / macOS 使用 `./gradlew`。设备集成测试和正式签名构建见 [构建、签名与发布](docs/BUILDING.md)。正式发行使用 `scripts/build_android_release.ps1`；自行发行应配置独立的应用身份、签名和更新通道。

## 文档导航

| 文档 | 内容 |
| --- | --- |
| [使用入门](docs/GETTING-STARTED.md) | 安装后如何导入、继续阅读、添加来源、下载与排查常见问题 |
| [架构说明](docs/ARCHITECTURE.md) | 启动流程、模块关系、数据存储、插件通信与阅读/下载流程 |
| [JSON 插件规范](docs/JSON-PLUGINS.md) | 格式示例、规则语法、分页与兼容限制 |
| [APK 插件与仓库](docs/APK-PLUGINS.md) | API 1、作者证书、仓库索引、发布与撤销 |
| [构建、签名与发布](docs/BUILDING.md) | 本机构建、设备测试、正式签名与应用更新验证 |
| [使用规范与隐私](docs/USAGE.md) | 本地数据、网络访问和内容使用规范 |
| [贡献要求](CONTRIBUTING.md) / [安全反馈](SECURITY.md) | 提交范围、质量检查和漏洞反馈方式 |

## 常见问题

**为什么装好以后没有在线内容？** 首次安装没有内置来源。可以直接导入本地图书，或主动添加兼容的插件与仓库。

**导入规则成功，为什么还是无法阅读？** 格式识别不代表来源可用。请检查来源是否启用、网络与站点状态、规则兼容提示，以及是否使用了尚未支持的登录或脚本能力。

**所有 EPUB 和压缩包都能导入吗？** 当前支持文本 EPUB 和约定的 TXT / 图片集合。PDF、CBR / RAR、DRM 加密正文、音视频书及嵌套压缩包不在支持范围内。具体格式与限制见 [使用入门](docs/GETTING-STARTED.md)。

**换设备后能同步阅读记录吗？** 当前没有账户和跨设备云同步。图书副本、收藏、进度与设置保存在本机；清除应用数据或卸载会删除本机数据，请保留原始文件。

## 参与项目

欢迎改进阅读体验、本地格式解析、通用插件接口、测试和文档。先阅读 [贡献要求](CONTRIBUTING.md)，通过 [Issues](https://github.com/Jevil961/arcshelf-community/issues) 提供复现步骤、应用版本和脱敏的最小示例，再提交相关 PR。

请勿提交实际书源合集、作品正文、账户凭据、个人数据库或构建产物。涉及隐私泄露、脚本越权或更新验证的问题，请使用 [安全反馈渠道](SECURITY.md)。

## 许可与版权

本项目第一方代码采用 [PolyForm Noncommercial 1.0.0](LICENSE)，**仅限非商业使用**。商业使用须取得权利人另行授权，具体条款见许可证。

第三方组件适用各自许可证，见 [第三方许可声明](THIRD_PARTY_NOTICES.md)。JSON 接口格式参考 [阅读规则文档](https://github.com/LegadoTeam/legado/blob/master/app/src/main/assets/web/help/md/ruleHelp.md)，实现独立编写。

ArcShelf 不提供小说、漫画正文或书源合集。请支持正版，仅导入原创、已获授权或依法可使用的内容。详细规范见 [版权说明](COPYRIGHT.md)。


## 阅读足迹与缓存管理

在 **书架 → 最近阅读** 中，最新阅读卡片可直接删除足迹；其余记录可长按，或点击 **管理** 后逐条删除。右上角提供 **清空阅读足迹**。清理会同步更新首页继续阅读，保留收藏、离线图书和书内阅读位置，再次阅读时重新记录。

在 **我的 → 缓存管理** 或 **阅读与外观 → 记录与缓存** 可查看缓存占用，选择清理图片、浏览页面、临时正文和插件市场资料，并单独清空搜索记录。插件、仓库信任与反回退信息、正在下载的文件和本地图书不属于浏览缓存，不会一起删除。正在显示的图片可能重新产生少量缓存。
