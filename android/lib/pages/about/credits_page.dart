import 'package:flutter/material.dart';

import 'package:acg_diary/bean/settings/settings_detail_scaffold.dart';
import 'package:acg_diary/bean/widget/content_section.dart';
import 'package:acg_diary/pages/about/about_widgets.dart';
import 'package:acg_diary/request/config/api_endpoints.dart';

class CreditsPage extends StatelessWidget {
  const CreditsPage({super.key});

  @override
  Widget build(BuildContext context) => SettingsDetailScaffold(
        title: const Text('致谢'),
        body: AboutContent(
          children: [
            ContentSection.group(
              title: '贡献',
              children: const [
                AboutLinkTile(
                  icon: Icons.people_outline_rounded,
                  title: '贡献者',
                  url: '${ApiEndpoints.sourceUrl}/graphs/contributors',
                ),
                AboutLinkTile(
                  icon: Icons.brush_rounded,
                  title: '图标作者',
                  subtitle: 'Pixiv',
                  url: ApiEndpoints.iconUrl,
                ),
              ],
            ),
            const SizedBox(height: 24),
            ContentSection.group(
              title: '服务',
              children: const [
                AboutLinkTile(
                  icon: Icons.menu_book_rounded,
                  title: 'Bangumi',
                  subtitle: '番剧信息',
                  url: ApiEndpoints.bangumiIndex,
                ),
              ],
            ),
            const SizedBox(height: 24),
            ContentSection.group(
              title: '开源项目',
              children: const [
                AboutLinkTile(
                  icon: Icons.flutter_dash_rounded,
                  title: 'Flutter',
                  subtitle: '应用框架',
                  url: 'https://flutter.dev',
                ),
                AboutLinkTile(
                  icon: Icons.storage_rounded,
                  title: 'Hive CE',
                  subtitle: '本地存储',
                  url: 'https://github.com/IO-Design-Team/hive_ce',
                ),
              ],
            ),
          ],
        ),
      );
}
