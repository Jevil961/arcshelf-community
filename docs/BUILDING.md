# 构建、签名与发布

工具链：Flutter 3.47.2、Dart 3.13.2、JDK 21、Android SDK / build-tools 36。仓库是标准 Flutter 根目录。先执行 README 的测试、静态检查、Android 单元测试及调试构建；设备集成测试运行 `flutter test integration_test/community_device_test.dart -d <device>`。

Windows 上设置 `JAVA_HOME`、`ANDROID_HOME`，安装 Flutter、Python 3.11+ 并加入 PATH。首次建立自己的发行身份可运行 `scripts/initialize_signing.ps1`。证书生成于 `%USERPROFILE%\.arcshelf\signing`，密码由 Windows DPAPI 保护。已有证书不覆盖，私钥不进入仓库。请在迁移/重装电脑前单独离线备份签名材料，否则无法延续同一应用的更新身份。

`config/update-public-key.txt` 只有官方开源版的 Ed25519 更新公钥。自己发行时请建立自己的更新密钥、使用自己的公钥文件与 HTTPS 更新地址，并在修改应用 ID 后调整打包检查；不能把自己的包发布到官方通道。

```powershell
./scripts/build_android_release.ps1 -Architecture arm64-v8a
```

脚本默认构建 ARM64，开启 Dart 符号混淆，符号保存在仓库外；校验包名、版本、三组 Android API 证书、最终 AOT 公钥/证书锚点、实际 ABI、字节大小、SHA-256 和无内置 Python/插件资产。只分发根目录 `ArcShelf-Community-...-release.apk` 与其 `.release.json`；`build/.../app-release.apk` 是中间文件。

每次发行同时增加 `pubspec.yaml` 的版本名称与构建号。发布新 GitHub Release，上传不可变 APK 和校验记录，完整下载公网 HTTPS 资源并比对哈希/证书。`app-update.json` 使用 `ARCSHELF-UPDATE-V2\0` 长度前缀规范的 Ed25519 签名（实现见 `AppUpdateInfo.canonicalPayload`）；每项包括版本、URL、大小、哈希和更新说明。无签名、错误密钥或被篡改的元数据不提供自动更新。已验证更新仍可稍后安装，不阻断本地阅读或插件使用。

更新私钥与 APK 证书分开保管。更新公钥轮换须先用旧密钥发行携带新公钥的桥接版本。GitHub Actions 只运行检查和调试构建，不接收正式签名私钥，不自动安装或发布 APK。

官方客户端自动更新仅跟随已签名的 `app-update.json`，不根据未签名的 Release 标题推断安装包。发布正式 Release 并完成公网整包回读后，再推进主分支的更新文件；测试版和源码附件不会被当成应用更新。用户可长期关闭自动检查，手动检查和本地阅读保持可用。
