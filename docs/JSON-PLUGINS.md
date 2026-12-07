# JSON 来源规范与兼容范围

在「插件 → 添加来源」中选择网络地址、本地 JSON 或粘贴。先预览名称、类型与兼容情况，再选择需要的来源。网络地址须为公开 HTTPS 标准端口，支持 GitHub raw、blob 链接及包含 JSON 的详情页 `<pre>`。不设置来源数量上限，支持千级小说书源和漫画图源；单次导入文件上限 8 MiB，较大的合集可拆分导入。已安装来源的本地注册表不受单次导入文件大小限制。

导入操作不会自动订阅其他地址。更新由用户点击「检查更新」触发，并再次预览；停用状态保留。相同来源的稳定 ID 在更名后不变，更新规则会撤销旧请求的访问权。

## ArcShelf 原生格式

以下为结构示意，`reader.example.com` 不提供资源，需要换成你自己有权使用的网站。

```json
{
  "arcshelf_source": 1,
  "name": "我的来源",
  "base_url": "https://reader.example.com",
  "content_type": "novel",
  "search_url": "/search?q={{key}}&page={{page}}",
  "search": {"bookList": ".book", "name": ".title@text", "bookUrl": "a@href", "coverUrl": "img@src"},
  "info": {"name": "h1@text", "author": ".author@text", "tocUrl": "#toc@href"},
  "toc": {"chapterList": ".chapter", "chapterName": "text", "chapterUrl": "href", "nextTocUrl": "#next@href"},
  "content": {"content": "#content@html", "nextContentUrl": "#next@href"}
}
```

漫画使用 `content_type: "comic"`，正文规则通常为 `.pages img@src`。可增加 `explore_url` 和 `explore` 作品列表规则以支持发现页；没有发现能力的插件仍可用于搜索。

## 阅读与异次元字段

- 阅读 3.x：`bookSourceName`、`bookSourceUrl`、`bookSourceType`（0 小说、2 图片）、`searchUrl`、`ruleSearch`、`ruleExplore`、`ruleBookInfo`、`ruleToc`、`ruleContent`。
- 异次元常见平面字段：`ruleSearchList/Name/NoteUrl/CoverUrl`、`ruleChapterList/Name/Url`、`ruleBookName`、`ruleBookCoverUrl`、`ruleBookContent`、`ruleContentUrlNext` 等。
- 支持 CSS / `@@`、`class.` / `id.` / `tag.` 简写、数字位置、`@text` / `@html` / 属性、`||` 回退、`&&` 合并、XPath 和 JSONPath。JSONPath 数组自动展开。
- 支持 `{{key}}` / `{{page}}` 模板，关键词按查询参数编码；支持 `url,{"method":"POST","body":"q={{key}}"}`。当前仅 UTF-8 内容和 GET/POST；未支持的请求选项明确拒绝。
- 支持 `@js:` / `<js>` 转换及模板表达式。可用 `result`（字符串）、`baseUrl`、`key`、`page`；`java.getString`、`getStringList`、Base64 转换和空日志接口。JavaScript 为 Rhino ES6 子集，不是浏览器环境。Java 列表样式的 `.get(i)` / `.size()` 可用。

## 完整性与边界

目录最多 100 页 / 20000 章，单章最多 50 页、4 MiB 小说或 3000 张图片。分页循环、缺页、空正文、无图片或网络错误会使整章失败，不把已经抓到的前半章保存成完整章节。已知目录中的下一章地址会停止当前正文分页。不能保证站点未在内容中主动删节。

纯脚本运行于 Android 独立隔离进程，没有 Java 类、网络、账户或本机文件接口。脚本执行有指令时限及进程超时回收。JSON 的公开图片/CDN 可跨域访问；阻止本机/私有地址和非标准端口。HTTP 来源仅在用户主动导入后使用；HTTPS 来源返回的 HTTP 地址会先升级为 HTTPS。

不兼容项目包括完整 Java 类、`java.ajax`、网页登录、WebView、跨请求存储、外部脚本库及音视频来源。不会为了兼容而执行下载的原生代码或绕过验证、付费和 DRM。

## 大量来源的管理与搜索

来源列表和线路选择按需渲染，支持按名称、作者或域名筛选。解析、恢复和保存大型规则集合在后台执行；来源网络对象按实际使用创建。

多源搜索以有限并发分批访问所有已启用且支持搜索的来源，优先尝试最近响应较快的来源，不会只截取前若干个来源。结果持续合并，较大结果集在后台分组。可以选全部来源或指定来源，也可以停止剩余来源的排队；已经发出的请求可能持续到返回或超时，迟到结果不会覆盖后续搜索。

数量开放不等于任意接口都兼容。仍保留文件大小、公开网络地址、脚本权限、内容完整性和插件签名校验；不支持的规则会在导入预览中列出原因，不会按站点名称屏蔽小说或漫画来源。
