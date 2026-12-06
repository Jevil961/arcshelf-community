# ArcShelf 社区版

一个从本地书库开始的 Android 小说与漫画阅读器。免费非商用、无账号、无广告；首次安装没有任何在线来源、插件或仓库。内容由你导入，来源由你选择。

## 开始阅读

- **本地**：导入 TXT、文本 EPUB、CBZ、ZIP 或书籍文件夹。
- **书架**：收藏作品，查看最近阅读，继续上次章节和页面。
- **发现**：启用插件后搜索、浏览作品；同名多来源结果可合并。
- **插件**：添加网络 JSON、本地 JSON、独立 APK 或 APK 仓库。
- **我的**：阅读外观、省电与下载设置、使用说明、版权规范和组件许可。

安装包见 [Releases](https://github.com/Jevil961/arcshelf-community/releases)。正式包名 `com.arcshelf.community`，与原私有版并存；两个应用的本机数据独立。

## 插件支持

| 类型 | 当前能力 |
| --- | --- |
| ArcShelf APK | API 1 独立服务、系统安装/卸载、作者签名确认、启用/停用、版本与哈希验证 |
| APK 仓库 | 用户主动添加 HTTPS/GitHub 仓库、首次确认发布者指纹、Ed25519 索引、版本防回退、手动刷新与更新 |
| 网络 JSON | 阅读 3.x、异次元常见平面字段、ArcShelf JSON；链接、本地文件、粘贴、批量预览、导出、停用、更新 |
| 规则 | CSS、XPath、JSONPath、GET/POST、URL 模板、目录和正文分页、独立进程中的纯 JavaScript 转换 |

**格式兼容不等于每个书源都能运行。** 完整 Java 桥接、`java.ajax`、WebView、登录、外部 jsLib、音视频和站点专用解密尚不支持。导入前会显示已识别的不兼容项；运行时也会明确报告错误。现成 Mihon/Komikku APK 不属于 ArcShelf API，不能直接运行。

[JSON 规则规范](docs/JSON-PLUGINS.md) · [APK 开发与仓库](docs/APK-PLUGINS.md) · [使用规范与隐私](docs/USAGE.md) · [禁止商用与版权保护](COPYRIGHT.md) · [构建与签名](docs/BUILDING.md)

## 本地可靠性

阅读位置先保存到本机。章节切换、退出和进入后台均保存当前章节与页码；连续阅读以实际可见内容为准。下载仅在完整章节写入后计为完成，支持暂停、恢复和取消。卸载/停用插件不删除已导入或下载的图书。

## 开发

Flutter 3.47.2 / Dart 3.13.2，JDK 21，Android SDK 36，Android 7.0 起。

```text
flutter pub get
flutter test
flutter analyze --fatal-infos
flutter build apk --debug --target-platform android-x64
cd android
./gradlew :app:testDebugUnitTest :source-plugin-sdk:testDebugUnitTest
```

正式发行使用 `scripts/build_android_release.ps1`。证书、私钥、个人 Cookie、用户文件和私有服务端代码不进入本仓库。

本仓库当前发布的第一方代码采用 [PolyForm Noncommercial 1.0.0](LICENSE)，**禁止商用**。源码公开不等于允许商业使用；旧版本已授予的 MIT 权利和第三方原许可不被追溯撤销，详见 [COPYRIGHT.md](COPYRIGHT.md)。第三方依赖仍适用各自许可，见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。接口格式参考 [阅读规则文档](https://github.com/LegadoTeam/legado/blob/master/app/src/main/assets/web/help/md/ruleHelp.md)，实现独立编写；不附带第三方作品或来源集合。

公开范围、实际删除清单和检查边界见 [公开代码审查](docs/PUBLICATION-AUDIT.md)。

本仓库于 2026-12-06 重建，只发布当前审查后的源码与最新正式安装包。旧 Git 历史及发行附件已在维护者本机备份；重建不撤销此前已授予的 MIT 权利。
