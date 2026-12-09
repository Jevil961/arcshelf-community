# 界面包 API 1

ArcShelf 3.8.0+102 起支持界面包。当前使用标准 `.zip`，兼容原有 `.arcshelf-ui` 后缀；文件内容和协议相同，无需改名。iPhone 和 Google 是基础模板；作者在模板上调整布局和组件，用户也可以继承作者的包继续修改。导入、预览并应用后，应用会重新计算界面，无需重新编译 APK 或重启。

图书、插件、下载任务、路由和阅读进度由宿主管理。界面包描述如何呈现它们，不包含书源、脚本或可执行代码。旧主题 JSON 继续可用。

## 使用

1. 打开 **设置 → 外观 → 界面包与主题**，进入界面包管理。
2. 展开 **制作界面包**，导出 iPhone 或 Google 模板 ZIP。Android 使用系统文件保存器，无需全部文件访问权限。
3. 解压文件，编辑 `manifest.json`，填写自己的稳定 ID、作者、名称和许可，修改 `overrides`，然后将文件压缩为 ZIP 即可。`manifest.json` 必须位于压缩包根目录，不要把父文件夹一起压入。
4. 在管理页导入文件，查看预览，选择 **安装并应用**。更新同 ID 的包时递增 `version_code` 和 `version_name`，重新导入。
5. 需要恢复时使用 **撤销上次更改** 或 **恢复默认外观**。撤销记录保存在设备上，重启后仍可用。

已安装包可以导出。子包导出时保留父包引用，接收方需要先安装父包。更新一个正在使用的父包，会刷新其子包；更新未使用的包不会强制切换当前界面。

## 格式

最小 ZIP 包只有一个 `manifest.json`。同样的 JSON 可以直接保存为 `.json` 导入；原有 `.arcshelf-ui` 文件也继续支持。ZIP 使用标准压缩工具制作即可，应用根据内容识别并校验协议，不依赖自定义后缀。

```json
{
  "arcshelf_ui": 1,
  "id": "my_google",
  "name": "我的阅读空间",
  "author": "Your name",
  "description": "基于 Google 模板的紧凑图书界面",
  "license": "PolyForm Noncommercial 1.0.0",
  "version_name": "1.0.0",
  "version_code": 1,
  "min_host_build": 102,
  "template": "google",
  "template_revision": 1,
  "overrides": {
    "light": {"seed": "#695039"},
    "ui": {
      "collection_view": "grid",
      "columns": 3,
      "radius": 16,
      "control_radius": 16,
      "spacing": 12,
      "glass": false
    }
  }
}
```

`template` 可选 `iphone` 或 `google`，`template_revision` 当前为 `1`。包必须有明确作者和许可，不要求官方证书。继承 ArcShelf 第一方模板的作品须遵守其非商用许可及相关第三方许可。

## 继承与图层

子包使用 `extends` 指向已安装父包的 ID，移除 `template`、`template_revision`，可用 `parent_min_version` 指定父包最低版本。其余资料和版本字段与上例相同。

```json
{
  "extends": "my_google",
  "parent_min_version": 2,
  "overrides": {
    "ui": {"columns": 2},
    "light": {"seed": "#315F4F"}
  }
}
```

此片段须合并到完整清单中。继承按“内置模板 → 父包 → 子包”解析，最多 8 层。对象按键合并；数组和带 `type` 的布局树整体替换，不按数组位置混合。没有覆盖的字段继续继承父包，因此父包更新可传递到子包。

一个 ZIP 内也可以分文件组织覆盖项：在清单增加 `"layers": ["layers/layout.json", "layers/personal.json"]`，两个文件分别包含覆盖对象。先应用清单的 `overrides`，再按 `layers` 顺序覆盖，文件在 ZIP 中的物理顺序不影响结果。只有清单和列出的图层可以打包，不支持图片、字体和可执行附件。

## 可调整范围

| 字段 | 作用 |
| --- | --- |
| `light` / `dark` | `seed`、`background`、`surface`、`text`，使用 `#RRGGBB`；未填写的颜色继承模板 |
| `reader` | 可选 `light` / `dark` 阅读配色，每套包含 `background`、`text`、`title`、`secondary`；阅读器仍由用户决定是否使用主题纸张 |
| `ui.navigation` | `floating`、`bar` 或 `rail`；窄屏的侧栏回退到底栏 |
| `ui.navigation_order` | `local`、`shelf`、`discover`、`plugins`、`settings` 的完整排列 |
| `ui.collection_view` | `grid` 或 `list`，改变本地、书架与发现的作品展示 |
| `ui.columns` / `cover_ratio` | 2–6 列，封面宽高比 0.6–1.2；窄屏与大字体仍按可读性调整 |
| `ui.radius` / `spacing` / `text_scale` | 内容容器圆角 0–32、间距 4–28、布局文字倍率 0.9–1.2 |
| `ui.control_radius` / `glass` | 共用按钮、输入框等控件的圆角 0–48；是否启用玻璃控件，省电或高对比度仍可覆盖此选项 |
| `ui.home` / `detail` | 本地首页、作品详情的组件树，见下文 |
| `ui.page_order` | 书架、发现、插件、设置、搜索和下载的原生分区顺序，见下文 |

页面分区保留原来的点击、搜索、分页和下载逻辑。大量作品和章节仍为懒加载列表。当前协议提供原生组件的排版和外观配置；新增宿主尚无的组件、动作或任意自绘控件，需要升级宿主或贡献 Flutter 源码，不能在包中运行 Dart、JavaScript 或 HTML。

### 首页与详情布局树

节点支持 `column`、`row`、`card`、`slot`、`text`、`gap`；根节点必须是 `column`。例如：

```json
{
  "type": "column",
  "padding": 20,
  "gap": 14,
  "children": [
    {"type": "slot", "name": "import"},
    {"type": "slot", "name": "search"},
    {"type": "slot", "name": "filters"},
    {"type": "text", "text": "我的藏书", "size": 26, "weight": "bold"},
    {"type": "slot", "name": "continue"},
    {"type": "slot", "name": "books"}
  ]
}
```

将此对象放入 `overrides.ui.home`。首页槽位为 `import`、`search`、`filters`、`continue`、`books`、`summary`；前四项中的 `continue` 可省略，其余 `import`、`search`、`filters` 和 `books` 必须保留。详情槽位为 `poster`、`title`、`routes`、`description`、`chapters`，除 `poster` 外均须保留。每个槽位最多出现一次；`books` 和 `chapters` 不得放入横排或卡片中。

`row` / `column` 使用 `children`，可设置 `gap` 和 `padding`；`card` 使用 `child`，可设置 `padding`、`radius`、`tone`；`text` 使用 `text`、`size`、`weight`、`tone`；`gap` 使用 `size`。`tone` 为 `surface`、`accent`、`muted`，`weight` 为 `regular`、`medium`、`bold`。布局最多 64 个节点、8 层，大字体和窄屏时横排自动转为纵排。

### 其他页面的分区

在 `overrides.ui.page_order` 中按需填写页面，填写的页面须完整保留下表所有分区且不能重复。未填写的页面保持模板顺序。

| 页面键 | 默认分区顺序 |
| --- | --- |
| `plugins` | `header`, `controls`, `apk`, `json`, `empty`, `footer` |
| `discover` | `header`, `search`, `filters`, `status`, `books`, `more`, `footer` |
| `shelf` | `status`, `continue`, `books`, `footer` |
| `settings` | `appearance`, `reader`, `downloads`, `webdav`, `plugins`, `advanced`, `about` |
| `search` | `search`, `summary`, `filters` |
| `downloads` | `header`, `filters` |

例如 `"page_order": {"search": ["filters", "search", "summary"]}` 会把来源选择放在搜索框上方。搜索结果和下载正文始终保留可用空间，不被塞入嵌套的长列表。

## 更新与发布

界面包依旧走用户主动添加的 GitHub 插件仓库，可在市场描述中使用 `kind: "theme"`、`category: "appearance"`、`capabilities: ["app_theme", "interface_layout"]`，`download_url` 指向作者仓库 Release 中的 `.zip` 文件，旧 `.arcshelf-ui` 文件仍可使用。文件字节大小、SHA-256、作者、名称、许可、ID 和版本必须与描述一致；包含阅读配色时同时声明 `reader_theme`。参见 [APK 与市场规范](APK-PLUGINS.md)。

每次内容修改都递增版本。同一版本不能替换不同内容，旧版本不能覆盖新版；重新压缩相同清单可以重新导入。缺少父包、继承循环、配色或布局不兼容时拒绝更新，保持已应用的版本。父包有子包时不能直接移除。父包更新与所有子包重新解析在同一次注册表提交中完成，失败不会提交一半状态。

界面包压缩前后均不超过 512 KiB，最多一个清单和 16 个图层；允许压缩工具生成的空 `layers/` 目录项。禁止路径穿越、重复文件名、符号链接和未列出的文件。应用不会从界面包提取文件到任意设备路径。

## 绑定功能插件

从 build 103 起，home / detail 布局树支持 `{"type":"action","label":"文字工具","action":"作者包名/动作ID"}`。按钮打开功能表单，预览不执行；安装、信任与动作授权由用户确认。详情页可带入当前作品信息。完整协议和文件输入见 [功能扩展 API 1](FEATURE-PLUGINS.md)。使用此组件的包应声明 `min_host_build: 103`。
