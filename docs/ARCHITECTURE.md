# 项目架构

ArcShelf 社区版是 Android 上的 Flutter 阅读器。应用管理用户主动导入的文件与来源，通过统一作品模型衔接界面、阅读和下载；它不需要私有服务端。

本页按当前代码说明模块协作与改动入口。开发环境和命令见 [README](../README.md#开发入门)，插件格式见 [JSON 规范](JSON-PLUGINS.md) 和 [APK 插件与仓库](APK-PLUGINS.md)。

## 启动与页面

[`main.dart`](../lib/main.dart) 初始化 Flutter、许可列表、屏幕方向和 `AppSession`，启动 JSON / APK 插件管理，再通过 `MultiProvider` 注入内容、书库、下载、阅读与书架状态。离线存储初始化和下载任务恢复在首帧后触发。

[`app.dart`](../lib/app.dart) 管理主题与应用根组件。路由集中在 [`core/router.dart`](../lib/core/router.dart)，五个主页面使用 `StatefulShellRoute.indexedStack` 保留各自导航状态。

| 主入口 | 页面 | 路由 |
| --- | --- | --- |
| 本地 | `OfflineLibraryPage(home: true)` | `/` |
| 书架 | `BookshelfPage` | `/bookshelf` |
| 发现 | `ImmersiveHome` | `/library` |
| 插件 | `PluginHubPage` | `/plugins` |
| 我的 | `CommunitySpacePage` | `/account` |

作品详情、搜索、阅读、下载和仓库管理使用独立路由。`/account` 是设置与个人空间的路由标识，不包含账号登录服务。

## 模块职责

| 模块 | 关键实现 | 负责的内容 |
| --- | --- | --- |
| 界面 | `screens/`、`widgets/`、`core/theme.dart` | 页面、共享组件、封面氛围、阅读布局与动画 |
| 应用偏好 | `core/session.dart` | 主题、网络与下载偏好等本机设置 |
| 内容协调 | `ContentStore`、`models/search_result.dart` | 发现分页、来源选择、多来源搜索和作品分组 |
| 来源注册 | `CrawlerEngine`、`BaseProvider` | 只注册用户启用的 `json_rule` / `android_plugin` 来源，统一调用模型 |
| 请求运行时 | `ManagedProvider` | 合并重复请求、限制章节短期缓存、使旧插件实例的结果失效 |
| JSON 解析 | `core/rules/` | 规则适配、HTML / JSON 求值、目录与正文分页、纯脚本转换 |
| APK 接入 | `AndroidPluginProvider`、`SourcePluginChannel` | 参数与返回结构验证、Android 通信、插件身份与状态校验 |
| 阅读 | `ReaderStore`、`ReaderScreen` | 加载章节、阅读设置、预加载、跨章衔接与当前位置 |
| 离线内容 | `OfflineStore`、`OfflineDb`、`LibraryStore` | 作品 / 章节索引、本地文件、书库展示与删除 |
| 导入 | `LocalBookImporter`、`local_book_parser.dart` | Android 文件选择、后台解析、章节归组、完整导入 |
| 书架与进度 | `LocalBookshelf`、`ReadingProgressCache` | 收藏、最近阅读、按来源和作品保存章节 / 页面 |
| 下载 | `DownloadStore`、`DownloadExecutor`、`DownloadForegroundService` | 任务恢复、执行与取消、完整章节提交和前台通知 |
| 应用更新 | `AppUpdateStore`、`UpdateService`、`AppUpdatePage` | GitHub 检测合并与节流、可关闭提醒、签名校验、取消下载及系统安装 |

`stores/` 负责协调状态与操作，`services/` 封装可复用的应用能力，`core/` 存放内容、规则、存储和运行时基础实现。它们按职责组织，不是要求所有代码只能沿固定层级调用的框架。

## 在线作品与插件

```mermaid
sequenceDiagram
    participant Page as 搜索 / 发现 / 详情
    participant Store as ContentStore
    participant Engine as CrawlerEngine
    participant Runtime as ManagedProvider
    participant Adapter as JSON / APK Provider
    Page->>Store: 发起搜索、浏览或详情请求
    Store->>Engine: 获取已启用来源的 Provider
    Engine-->>Store: 当前来源实例
    Store->>Runtime: 调用统一接口
    Runtime->>Adapter: 合并重复调用后执行
    Adapter-->>Runtime: 作品、目录或章节数据
    Runtime-->>Store: 检查实例仍有效后返回
    Store-->>Page: 更新列表、分组及加载状态
```

统一入口是 [`BaseProvider`](../lib/core/crawler/base_provider.dart) 的 `search`、`discover`、`getWork` 和 `getChapter`。作品和章节携带来源 ID，搜索结果的视觉分组不会改写它们的实际身份；不同来源的下载与阅读记录不会因同名卡片而混为一份。

`ContentStore` 用请求代次区分新旧搜索与发现任务。`ManagedProvider` 在调用前后检查当前实例：停用、更新或撤销来源后，较晚返回的旧请求不能继续作为有效在线内容使用。短期缓存只服务请求复用，不替代离线保存。

### JSON 路径

`JsonPluginStore` 负责导入预览、启停、更新和持久化；启用且兼容的规则进入 `CrawlerEngine`，由 `JsonRuleProvider` 执行请求与分页，`RuleEvaluator` 处理选择器和转换。

纯 JavaScript 转换通过原生通道交给独立的 `RuleScriptService`，其 Android 声明使用 `isolatedProcess`。解释器为 Rhino 子集，没有 Java 类、网络或文件桥接；输入输出、指令和进程等待有边界。主机访问内容地址与脚本执行是两项不同能力。

目录与章节分页检查循环、空内容、缺页和容量上限。遇到已知下一章地址时停止当前正文分页；分页失败会使整章失败。这些检查能发现抓取过程中的不完整，不能证明上游站点没有主动删节。

### APK 路径

`ApkPluginStore` 管理已安装插件、作者信任与启用状态；`PluginRepositoryStore` 和 `plugin_repository.dart` 管理用户订阅的仓库、发布者公钥和签名索引。

调用由 `AndroidPluginProvider` 经 `arcshelf/source_plugins` 原生通道到 `SourcePluginChannel`，再通过 API 1 的 Android IPC 与插件通信。SDK 包含 Service / Binder 及 ContentProvider 传输实现，数据通过受限的 JSON 响应返回。主应用不把插件的 dex 或动态原生库加载进自己的进程。

APK 是单独的 Android 应用，权限由系统管理；进程分离不等于任意插件都可信。SDK 的宿主证书限制默认关闭，作者可选择自己的调用方验证策略。

三种身份校验分别承担不同职责：

| 校验 | 验证什么 |
| --- | --- |
| 插件作者证书 | 同一插件 APK 的发布者与升级连续性 |
| 仓库发布者 Ed25519 签名 | 描述与索引的发布者、序号、到期及撤销状态 |
| 应用更新签名与 APK 证书 | 阅读器更新描述的真实性和安装身份连续性 |

它们不能相互代替，也不证明作品已获版权授权。应用更新和插件仓库使用各自的信任配置。

## 本地导入与存储

```mermaid
flowchart LR
    Pick[Android 文件 / 目录选择] --> Stage[复制至本次导入暂存区]
    Stage --> Parse[工作 isolate 解析与完整性检查]
    Parse --> Commit[OfflineStore 提交图书]
    Commit --> DB[SQLite 作品和章节索引]
    Commit --> Files[正文、图片和封面文件]
    DB --> Library[LibraryStore / 本地书库]
```

导入只处理用户选择的单本书，不改写原件。解析器识别 TXT 标题、EPUB 书脊和集合的章节目录；归档路径不会直接当作输出路径解压。导入成功后通过事务登记完整作品，取消或失败时清理本次暂存文件。

[`OfflineDb`](../lib/core/storage/offline_db.dart) 当前建立 `offline_works` 与 `offline_chapters` 两张表，保存元数据、章节顺序、已下载状态与内容位置。小说正文和漫画图片主要保存在文件中；`OfflineStore` 读取时解析相对离线根目录的路径。

| 数据 | 存储方式 |
| --- | --- |
| 离线作品 / 章节索引 | 应用 SQLite 数据库 |
| 正文、图片、封面 | 离线根目录中的文件 |
| 收藏、最近阅读、当前位置、偏好与任务状态 | 本机 SharedPreferences 等持久化记录 |
| JSON 来源配置 | 应用目录中的 JSON 文件，使用暂存替换写入 |
| 插件作者与仓库信任记录 | Flutter Secure Storage 中的相关信任配置 |

数据不是全部放在同一个数据库中。只复制离线目录不能视为已经备份了收藏、进度和设置；当前没有完整的跨设备账户同步方案。

## 阅读位置与章节衔接

`ReaderStore` 负责当前作品、章节、页码、阅读设置和预加载状态。`ReadingProgressCache` 按来源与作品隔离存储记录，`LocalBookshelf` 保存最近阅读的作品信息。

位置保存通过 `_localProgressChain` 排队写入。章节切换立即激活并保存新位置；翻页可合并短时间内的写入，离开阅读器或进入后台时提交待保存位置。较早的保存操作不能晚于新记录落地并覆盖它。

跨章连续模式将下一章加入现有滚动内容；真正可见的章节与图片 / 段落位置决定继续阅读记录。请求代次、预加载结果和切章操作必须共同防止重复切章或跳章；离线模式只衔接本地已有章节。

## 下载与取消

`DownloadStore` 协调任务、条件检查、持久化与恢复；`DownloadExecutor` 获取章节、验证内容并交给 `OfflineStore` 提交。运行中的用户下载由 Android `dataSync` 前台服务维持可见通知，原生通知更新会节流，服务生命周期内持有有界唤醒锁。

章节先写入 `.partial` 暂存区，完整提交后才更新完成数量。暂停或通知取消最终使用执行器的取消路径，取消网络请求并清理当前部分内容，已经完成的章节保留。修改下载逻辑时，通知、任务状态与最终文件必须保持一致。

## 从哪里开始修改

| 想做的改动 | 建议先阅读 |
| --- | --- |
| 修改首页、导航或外观 | `screens/main_shell.dart`、`core/router.dart`、`widgets/`、`core/theme.dart` |
| 调整搜索或来源选择 | `stores/content_store.dart`、`models/search_result.dart` |
| 增加本地文件解析能力 | `services/local_book_parser.dart`、`local_book_importer.dart`、`test/` 中对应导入测试 |
| 改进通用 JSON 规则 | `core/rules/`、`stores/json_plugin_store.dart` 和 JSON 规则测试 |
| 编写独立 APK 插件 | `plugins/sdk/`、`AndroidPluginProvider` 及 [APK 文档](APK-PLUGINS.md) |
| 改动阅读进度或跨章衔接 | `stores/reader_store.dart`、`screens/reader_screen.dart`、相关回归测试 |
| 改动下载或离线删除 | `stores/download_store.dart`、`core/downloader/`、`core/storage/`、Android 下载服务 |
| 改动应用更新 | `services/update_service.dart`、`scripts/sign_update.py` 和更新验证测试 |

修改核心流程时，保留阅读位置、完整章节提交、取消清理、插件撤销与更新信任的已有约束。提交前的检查命令见 [README](../README.md#提交前检查) 和 [贡献要求](../CONTRIBUTING.md)。


### GitHub 应用更新

`AppUpdateStore` 合并启动、前台恢复和手动检查的并发请求。自动检查成功间隔六小时，失败间隔十五分钟；手动检查绕过间隔。`app_update_reminders_enabled_v1` 保存用户选择，关闭时不自动联网检测、不展示提醒，但手动检查不受限制。网络失败不生成提醒或弹窗。

`UpdateService` 优先读取原始 GitHub 更新文件，连接或解析失败时仅对符合规则的公开 GitHub 文件回退到同仓库、同引用、同路径的 Contents API。两条通道均限制响应为 128 KiB、最多三次 HTTPS 跳转，并使用相同的 Ed25519 信任锚。备用读取不会绕过验签，也不使用账号或令牌。

`AppUpdatePage` 独立管理可取消下载；关闭页面取消未完成文件，不影响图书下载。授权安装后复用已下载文件并再次验签、验哈希；原生层核对应用包名和实际证书，再交给系统安装器。`force_update` 不限制社区版使用。
