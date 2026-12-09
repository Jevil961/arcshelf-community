# 功能扩展 API 1

从 ArcShelf 3.9.1（build 104）起，来源、界面和工具可以分别更新。

| 扩展 | 用途 | 执行位置 |
| --- | --- | --- |
| 来源 APK / JSON | 搜索、发现、目录、正文与图片 | 现有来源 API 1，保持兼容 |
| 界面包 ZIP（兼容 `.arcshelf-ui`） | 模板、配色、布局、原生组件与功能按钮 | 宿主声明式渲染，不执行代码 |
| 功能 APK | 笔记、文字处理、朗读、转换及作者实现的其他工具 | 独立 Android UID / 进程 |

首次安装不预装以上扩展。功能 APK 不是 Mihon APK，也不向宿主注入 Flutter、JavaScript、DEX 或 native 库。作者需要复杂交互时可修改开源客户端；本版工具表单支持原生参数输入和统一结果组件，没有任意 Flutter Widget 热更新接口。

## 用户如何使用

1. 在 **插件 → 功能扩展** 点击右上角加号，选择功能 APK；市场中的“功能”分类也支持下载。
2. 核对介绍、作者证书与 Android 权限，通过系统安装器安装。返回后刷新即可看到工具。
3. 点击工具，确认当前版本的作者，完成首次激活。每个动作首次运行时分别确认其数据授权。
4. 从小说阅读器的工具栏进入，可以编辑本次交给工具的当前章节文字；从插件页面进入可以粘贴文字。
5. 文件类动作先选择一个不超过 1 MB 的文件。任务结束后撤销这个文件的临时访问权，不提供目录权限。
6. 在“任务”查看进度、取消和结果；导出通过系统文件保存器选择位置。笔记由宿主保存，停用或卸载插件后仍可查看、复制、导出和删除。

插件更新后重新确认作者与动作授权。信任绑定 APK 的作者证书、版本与完整文件哈希；不要求 ArcShelf 官方证书，作者可以长期自签名。证书变更与版本回退需要先撤销旧信任并重新核实，Android 自身的升级签名要求仍然适用。

## 最小工程

SDK 位于本仓库 `plugins/sdk/src/main/java/com/arcshelf/plugin/sdk`；可安装样板和独立构建工程位于 [arcshelf-extensions](https://github.com/Jevil961/arcshelf-extensions)。功能插件将以下描述保存为 `src/main/assets/arcshelf-feature.json`：

```json
{
  "api_version": 1,
  "kind": "feature",
  "package_name": "org.example.readingtools",
  "service": "org.example.readingtools.ToolsService",
  "name": "我的阅读工具",
  "author": "你的名称",
  "license": "MIT",
  "description": "只处理用户本次提供的文字",
  "min_host_build": 103,
  "actions": [{
    "id": "text.clean",
    "title": "清理文字",
    "description": "生成副本，不修改原书",
    "category": "text",
    "contexts": ["global", "reader", "selection"],
    "permissions": ["selection.read"],
    "timeout_seconds": 60,
    "fields": [{"id": "mode", "label": "处理方式", "type": "enum", "options": ["轻度", "完整"]}]
  }]
}
```

类继承 `FeaturePluginService`，实现：

```java
protected JSONObject executeAction(String action, JSONObject parameters,
        JSONObject context, Progress progress) throws Exception {
    progress.checkCancelled();
    String text = context.optString("text", "");
    progress.update(.5, "正在处理");
    return new JSONObject().put("title", "处理结果").put("text", text.trim());
}
```

Manifest 注册：

```xml
<provider android:name="com.arcshelf.plugin.sdk.FeaturePluginProvider"
    android:authorities="${applicationId}.arcshelf.feature" android:exported="true" />
<service android:name=".ToolsService" android:exported="true">
    <intent-filter><action android:name="com.arcshelf.plugin.FEATURE_V1" /></intent-filter>
</service>
<activity android:name="com.arcshelf.plugin.sdk.PluginEntryActivity"
    android:exported="true" android:theme="@android:style/Theme.NoDisplay">
    <intent-filter><action android:name="com.arcshelf.plugin.ACTIVATE_V1" />
        <category android:name="android.intent.category.DEFAULT" /></intent-filter>
</activity>
```

动作 ID 为 `[a-z][a-z0-9_.-]{0,79}`，每个插件最多 64 个动作；分类是作者自己的短名称，不把功能类型写死成固定的几个插件。每个动作最多 16 个参数，支持 `text`、`multiline`、`number`、`boolean`、`enum`，可声明 `required`。

## 数据和结果

| 动作授权 | 可收到的数据 / 效果 |
| --- | --- |
| `selection.read` | `context.text`，本页文字，最多 120000 UTF-16 单元，整个请求最多 180000 UTF-8 字节；超限明确报错，不截成半章 |
| `work.read` | 当前作品的 source、work_id、title、chapter_id、chapter_title |
| `files.read` | 用户本次选择的单文件 `context.file`：uri、name、mime、size；使用 ContentResolver 读取 content URI，最多 1 MB，只读临时授权 |
| `notes.write` | 返回 `note: {"text":"摘录"}`，由宿主校验、去重并写入独立本机笔记库 |
| `network` | 向用户说明动作需要联网。真正的网络权限由插件的 Android Manifest 和系统控制，宿主无法保证一个独立 APK 不自行联网 |

不会提供 Cookie、账号、令牌、整库数据库、阅读进度写权限或文件夹授权。没有全量书库扫描接口。需要远程翻译、OCR 或模型时，由作者实现其引擎并如实声明权限、网络和费用，不得暗中上传用户文字。

结果为 JSON，可组合：`title`、`text`、`items`（字符串列表）、`note`、`attachment`。附件格式为 `{"name":"excerpt.epub","mime":"application/epub+zip","base64":"…"}`，最多 1 MB，只接受 txt、md、json、epub、csv，用户点击保存才写出。结果总量最多 2 MB，文字最多 200000 单元，列表最多 1000 项。正文转换不修改原作或阅读位置，不绕过版权、付费或 DRM。

## 运行协议与故障

底层仍使用流式 ContentProvider JSON，避免大响应进入 Binder 事务。source 固定为 `feature`，method 为 `start`、`poll`、`cancel`。`start` 返回 `job_id`，后续轮询获得 queued、running、completed、failed 或 cancelled 状态。只有发起任务的 Android UID 可以查询或取消。

宿主同时执行 2 个任务、最多等待 16 个；SDK 同样限制工作线程和队列。任务时限为 10–300 秒，SDK 独立计时，宿主退出后也不会无限运行。实现需要在循环和网络等待中响应中断与 `checkCancelled()`，不要把请求上下文保存在全局“当前书籍”变量中。

取消、停用、撤销信任、更新或卸载后丢弃迟到结果。笔记通过唯一任务 ID 去重；完成结果进入短暂本机提交阶段后不再取消。任务结果仅本次运行期间保留，笔记持久保存。本版不是后台常驻任务平台，Android 终止进程后需重试；系统朗读需要设备已有可用语音引擎和语言数据。

临时文件由宿主私有缓存生成，每个任务单独 URI，只向目标插件授予读取权限；完成、失败与取消均撤销授权。若进程异常退出，下次宿主启动清理遗留授权和文件。临时 URI 不进入笔记或同步数据。

## 界面包绑定动作

在界面包 ZIP 的 `manifest.json` 中，向 home / detail 原生布局树加入（旧 `.arcshelf-ui` 格式相同）：

```json
{"type":"action","label":"文字工具","action":"org.example.readingtools/text.clean"}
```

界面包最低宿主声明为 build 103。点击后打开对应工具表单；不会自动执行、安装 APK 或批准权限。预览中按钮不可执行。插件缺失时说明缺失并保留原有阅读入口。作品详情页会传入当前作品标识；阅读器工具栏会先保存阅读进度再进入工具。

## 作者独立发布

功能 APK 使用市场 v2 描述：`kind: "feature"`、`category: "tools"`、`capabilities: ["feature_actions"]`、`platforms: ["android"]`。content_types 省略或为空；额外声明 package_name、download_url、file_size、file_sha256、certificate_sha256，文件地址必须属于作者自己的 GitHub 仓库或 Releases，最多 96 MB。其余介绍、截图、版本和 topic 发现规则与已有市场相同。

这不是来源仓库的 Ed25519 索引协议：功能 APK 首次信任由用户核对作者证书，下载检查文件哈希，更新检查作者签名连续性。不要混用宿主更新密钥、来源仓库签名和 Android 作者证书。作者无需中央审核，可以在独立公开仓库声明 `arcshelf-plugin` topic；市场发现不等于安全背书。GitHub 无法连接时仍可本地安装。
