import 'package:flutter/material.dart';

import '../widgets/studio_ui.dart';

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
          'ArcShelf 是阅读工具。首次安装没有书源或插件，不需要账号。收藏、阅读进度与下载优先保存在本机，可自选 WebDAV 同步与完整备份。',
          style: TextStyle(fontSize: 16, height: 1.7),
        ),
        const SizedBox(height: 24),
        for (final section in <(String, String)>[
          ('外观与设置', '设置 → 外观，可分别选择沉浸、简洁、柔和与浅深色模式。阅读默认值支持预览，单本书也可独立设置。'),
          (
            'WebDAV 与备份',
            '设置 → WebDAV 与同步，添加 HTTPS 连接后浏览网盘书库。选择备份目的地后，收藏、进度与全部本地图书可自动备份；新设备先恢复书目，正文按需读取。密码与插件信任不会同步。',
          ),
          (
            '导入本地图书',
            '在书库中添加 TXT、文本 EPUB、CBZ、图片 ZIP 或文件夹。支持“书名 / 章节 / 内容”结构，各章节独立读取。退出、切到后台或离线后，继续阅读仍会定位到最近章节和位置。',
          ),
          (
            '安装 APK 插件',
            '插件 → 插件市场，选择喜欢的插件并完成 Android 系统安装。返回 ArcShelf，点击「启用并打开漫画／小说」，之后直接在发现页浏览，或搜索作品。无需在桌面另外打开插件。已安装插件也会出现在「我的内容来源」和市场的「已安装」页，可独立更新、停用和卸载。支持本地导入 ArcShelf API 1 APK；Mihon 和 Komikku APK 使用其他接口，不能直接运行。',
          ),
          (
            '安装与更新没有完成',
            '连接超时可稍后重试；更新失败不会移除已安装版本。只有 Android 安装完成后才能启用。首次使用本地安装的插件，请确认作者后点击信任并启用。少数早期插件不支持社区版宿主，需要更新兼容版本。',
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
