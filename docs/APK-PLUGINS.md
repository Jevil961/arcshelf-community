# APK 插件与仓库

ArcShelf API 1 通过 Android Service/Binder 调用独立插件。插件作为 Android APK 安装，主应用不加载外部 dex 或动态原生库。接口涵盖描述、搜索、发现、详情、目录与章节；作品和章节 ID 在插件命名空间内保存。

本仓库的 [plugins/sdk](../plugins/sdk) 是主应用编译所用的 API；插件开发与仓库发布工具见 [ArcShelf Extensions](https://github.com/Jevil961/arcshelf-extensions)。这里不附带任何实际站点插件或来源合集。默认 SDK 不强制要求官方 ArcShelf 证书；开发者可以选择自己信任的宿主策略。

用户在插件页导入 APK 后确认作者证书，再调用系统安装器。更新必须保持作者证书并增加版本号；仓库下载同时检查大小、整包哈希、APK 内描述及作者证书。系统取消卸载时，主应用会保留插件状态。

作者可以使用自己的证书，也可以用 MT 等工具签名，不需要官方 ArcShelf 证书。客户端不强制 APK 同时包含 v1/v2/v3，能否安装取决于目标 Android 系统的验证要求；未签名 APK 无法由系统正常安装。插件仍需实现 API 1，普通 APK 不会因为签名而自动变成插件。对已发布插件重新签名会改变作者身份与文件散列，不能直接冒充原作者的升级包。

仓库从「插件 → 插件仓库」手动添加。输入 `用户名/仓库名`、GitHub 仓库 URL 或 HTTPS `repository.json`；确认发布者指纹后订阅。仓库必须为当前宿主提供签名索引（`com.arcshelf.community`），其他宿主版本不会混用。首次安装无默认仓库或自动插件安装。

仓库管理页提供 [ArcShelf Extensions](https://github.com/Jevil961/arcshelf-extensions) 的可选添加入口。它不会自动订阅、信任或安装来源；用户确认发布者后才获取插件列表。小说和漫画插件在独立仓库维护，主应用不附带来源索引。作者应确认代码、内容来源与授权情况，私钥必须放在仓库外。

社区版使用独立的 `repository.community.json`，其中正式版索引为 `index.community.json`，调试版索引为 `index.community-debug.json`。新客户端输入该仓库的 GitHub 地址时会自动选择社区版描述；旧版社区客户端也可以直接填写 `https://raw.githubusercontent.com/Jevil961/arcshelf-extensions/main/repository.community.json`。原 `repository.json` 保留旧宿主索引，避免影响已有客户端。

索引使用独立发布者 Ed25519 密钥、单调序号、到期时间和 ETag；作者证书与仓库签名分别校验。仓库撤销插件会关闭在线访问，下载文件和阅读进度保留。自行导入 APK 仍须谨慎：独立 APK 的系统权限由 Android 管理，主应用不能保证恶意插件无害。

Mihon / Komikku 插件使用不同的宿主 API，本版借鉴其独立安装和仓库管理方式，不声称直接兼容其 APK。

## 分类书库

API 1 来源可在 `sources` 项声明可选 `filter_options`，宿主保留这些选项，在书库中直接组合筛选、显示封面并分页加载。例如：

```json
"discover_views": ["all"],
"filter_options": {
  "genre": ["科幻", "冒险"],
  "status": ["连载中", "已完结"],
  "region": ["国漫", "日本"]
}
```

宿主将所选文字通过 `discover` 的 `genre`、`status`、`region`、`sort` 参数传入；“全部”传空值，`page` 从 1 开始。作者须映射到源站真实参数，保留翻页时的筛选，不能静默丢弃。只声明源站实际支持的视图和筛选，不把同一列表冒充热门与更新榜。无分类的旧插件继续支持浏览与搜索。

支持的筛选键为 `genre`、`status`、`region`、`sort`；每项最多 256 个不重复、非空且不超过 64 字的选项，总描述仍受 64 KiB 限制。无需改变 API 版本、包名或来源 ID。使用该声明的作者应把 `min_host_build` 设为 106 或更新版本。

发布前请阅读 [版权与许可规范](../COPYRIGHT.md) 和 [贡献要求](../CONTRIBUTING.md)。主应用接口不会向插件作者授予站点或作品权利。


## 自动发现插件市场

ArcShelf 3.0.7+81 起可在插件市场直接浏览 GitHub 作者发布的 APK 与 JSON 插件，查看介绍、图标、截图和更新记录，再选择安装。作者在自己的仓库发布，无需向 ArcShelf 投稿或等待上架审核；[作者指南与模板](https://github.com/Jevil961/arcshelf-extensions/blob/main/docs/marketplace.md) 说明完整格式。

首次安装仍没有书源，浏览不会订阅仓库或启用来源。APK 安装前验证作者签名仓库，再由 Android 确认；JSON 下载核对大小和 SHA-256，逐项预览兼容性与来源冲突。停用或卸载保留离线图书和阅读进度。发现依赖 GitHub 网络与搜索收录，可手动添加作者仓库或本地导入。

## 界面主题与其他扩展

APK Source API 1 继续负责内容来源。ArcShelf 3.2.0+85 另提供界面主题 API 1，支持原生布局、导航、列表／网格、配色与阅读纸张。它是用户主动安装的 JSON 数据包，不是可以执行 Flutter 的 APK，也不要求官方证书。

主题使用市场 `arcshelf-plugin.v2.json` 的 `appearance` 类别。旧来源文件保留 v1 格式，新客户端优先 v2、缺失时回退 v1；两个文件的发布者仍由作者自行维护。五类扩展的实现状态、模板、组件和自主发布流程见 [界面与扩展开发](https://github.com/Jevil961/arcshelf-extensions/blob/main/docs/appearance.md)。
