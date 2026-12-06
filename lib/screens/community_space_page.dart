import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/build_profile.dart';
import '../widgets/studio_ui.dart';

class CommunitySpacePage extends StatelessWidget {
  const CommunitySpacePage({super.key});
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
          children: [
            Text(
              '我的',
              style: Theme.of(context).textTheme.headlineLarge
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Text(
              '阅读的节奏，交给自己',
              style: TextStyle(fontSize: 15, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 28),
            StudioPanel(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.auto_stories_rounded, size: 38, color: cs.primary),
                  const SizedBox(height: 20),
                  const Text(
                    'ArcShelf',
                    style: TextStyle(fontSize: 29, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '免费非商用 · 数据留在本机',
                    style: TextStyle(fontSize: 15, height: 1.5),
                  ),
                  const SizedBox(height: 12),
                  FutureBuilder<PackageInfo>(
                    future: PackageInfo.fromPlatform(),
                    builder: (c, s) => Text(
                      s.hasData
                          ? '${s.data!.version} · ${s.data!.buildNumber}'
                          : '社区版',
                      style: TextStyle(
                        fontSize: 13,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            StudioPanel(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  _row(
                    context,
                    Icons.tune_rounded,
                    '阅读与外观',
                    '主题、加载与下载偏好',
                    () => context.push('/settings'),
                  ),
                  _row(
                    context,
                    Icons.history_rounded,
                    '阅读足迹',
                    '查看与删除最近阅读记录',
                    () => context.go('/bookshelf'),
                  ),
                  _row(
                    context,
                    Icons.cleaning_services_outlined,
                    '缓存管理',
                    '清理图片与浏览缓存',
                    () => context.push('/storage'),
                  ),
                  _row(
                    context,
                    Icons.download_outlined,
                    '下载管理',
                    '本机任务与离线作品',
                    () => context.push('/downloads'),
                  ),
                  _row(
                    context,
                    Icons.extension_outlined,
                    '来源与插件',
                    '管理 APK 与 JSON 扩展',
                    () => context.go('/plugins'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            StudioPanel(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  _row(
                    context,
                    Icons.system_update_rounded,
                    '应用更新',
                    '检查 GitHub 新版本与提醒设置',
                    () => context.push('/updates'),
                  ),
                  _row(
                    context,
                    Icons.help_outline_rounded,
                    '使用说明',
                    '本地导入、插件兼容与使用规范',
                    () => context.push('/help'),
                  ),
                  _row(
                    context,
                    Icons.code_rounded,
                    '项目源码',
                    '查看源码、提交问题与参与改进',
                    () => launchUrl(
                      Uri.parse(BuildProfile.repository),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                  _row(
                    context,
                    Icons.description_outlined,
                    '许可与版权',
                    '禁止商用与第三方组件许可',
                    () => showLicensePage(
                      context: context,
                      applicationName: BuildProfile.appName,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 26),
            Text(
              '阅读自由，来源自选\n你的书库，由你自己建立',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                height: 1.7,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(
    BuildContext context,
    IconData icon,
    String title,
    String subtitle,
    VoidCallback tap,
  ) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
    leading: Icon(icon),
    title: Text(
      title,
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
    ),
    subtitle: Text(subtitle, style: const TextStyle(fontSize: 13, height: 1.5)),
    trailing: const Icon(Icons.chevron_right_rounded, size: 20),
    onTap: tap,
  );
}

class CommunityHelpPage extends StatelessWidget {
  const CommunityHelpPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('使用说明')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(22, 16, 22, 36),
      children: [
        const Text(
          '从自己的书库开始',
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w700,
            height: 1.3,
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'ArcShelf 是阅读工具。首次安装没有书源或插件，不需要账号。收藏、阅读进度与下载均在本机完成。',
          style: TextStyle(fontSize: 16, height: 1.7),
        ),
        const SizedBox(height: 24),
        for (final section in <(String, String)>[
          (
            '导入本地图书',
            '在书库中添加 TXT、文本 EPUB、CBZ、图片 ZIP 或文件夹。支持“书名 / 章节 / 内容”结构，各章节独立读取。退出、切到后台或离线后，继续阅读仍会定位到最近章节和位置。',
          ),
          (
            '安装 APK 插件',
            '插件 → APK 扩展，可以导入 ArcShelf API 1 插件，或先添加 GitHub / HTTPS 仓库。确认作者和指纹后由 Android 安装。插件可独立更新、停用、卸载。Mihon 和 Komikku APK 使用其他接口，不能直接运行。',
          ),
          (
            '导入网络 JSON',
            '插件 → 添加来源，支持 HTTPS 链接、本地 JSON 与粘贴。可识别阅读 3.x、异次元 / 旧版阅读与 ArcShelf JSON。合集会先显示兼容结果，用户选择后才启用；不会自动安装网站上的全部来源。',
          ),
          (
            '兼容范围',
            '支持 CSS、XPath、JSONPath、常见 URL 模板、GET / POST、目录与正文分页，以及独立进程中的纯 JavaScript 转换。java.getString、getStringList 与 Base64 转换可用。完整 Java 桥接、网页登录、WebView、外部 jsLib、音视频和站点专用解密暂不支持，导入时会显示原因。',
          ),
          (
            '来源失效时',
            '在来源详情中测试或检查更新，也可停用、移除或重新导入。移除来源不会删除下载图书、收藏或进度。源站限制、验证码或收费内容需要遵守原站规则，不能通过本应用绕过。',
          ),
          (
            '网络与数据',
            '版本检查访问项目 GitHub；内容网络由你添加的来源和仓库使用。JSON 可访问源站及返回的公开内容地址；仅支持标准 HTTP / HTTPS 端口，拒绝本机与私有网络地址。HTTP 内容不提供链路加密。脚本进程没有网络或文件权限，不接收账户数据。应用没有广告、付费与统计上传。',
          ),
          (
            '许可与版权',
            '本社区版新增代码采用 PolyForm Noncommercial 1.0.0，禁止商用。软件许可不授予小说、漫画、封面或站点内容的权利；免费和个人使用也不当然获得作品授权。只导入已获授权的作品或公版内容，遵守授权范围和站点条款。不得绕过付费、登录或 DRM，不得上传未经授权的正文、扫描页或来源合集。侵权反馈入口见项目 COPYRIGHT.md。',
          ),
          (
            '反馈问题',
            '请附上应用版本、插件格式、来源版本及复现步骤。不要公开个人图书、阅读记录、Cookie 或账号凭据。发现分页缺失时，请同时说明预期和实际章节情况。',
          ),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: StudioPanel(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    section.$1,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    section.$2,
                    style: const TextStyle(fontSize: 15, height: 1.75),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}
