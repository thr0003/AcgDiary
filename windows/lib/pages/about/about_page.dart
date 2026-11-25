import 'package:flutter/material.dart';

import 'package:acg_diary/bean/settings/settings_detail_scaffold.dart';
import 'package:acg_diary/bean/widget/content_section.dart';
import 'package:acg_diary/pages/about/about_widgets.dart';
import 'package:acg_diary/request/config/api_endpoints.dart';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) => SettingsDetailScaffold(
        title: const Text('关于'),
        body: AboutContent(
          children: [
            const _ProjectHeader(),
            const SizedBox(height: 24),
            LayoutBuilder(builder: (context, constraints) {
              final sections = [
                ContentSection.group(
                  title: '项目',
                  children: const [
                    AboutLinkTile(
                      icon: Icons.code_rounded,
                      title: '源代码',
                      url: ApiEndpoints.sourceUrl,
                      enabled: false,
                    ),
                    AboutLinkTile(
                      icon: Icons.language_rounded,
                      title: '项目主页',
                      url: ApiEndpoints.projectUrl,
                      enabled: false,
                    ),
                    AboutLinkTile(
                      icon: Icons.bug_report_rounded,
                      title: '问题反馈',
                      url: '${ApiEndpoints.sourceUrl}/issues',
                      enabled: false,
                    ),
                    AboutLinkTile(
                      icon: Icons.forum_rounded,
                      title: 'Telegram',
                      url: ApiEndpoints.telegramGroup,
                      enabled: false,
                    ),
                  ],
                ),
                ContentSection.group(
                  title: '开源',
                  children: [
                    const AboutLinkTile(
                      icon: Icons.handshake_outlined,
                      title: '贡献指南',
                      url:
                          '${ApiEndpoints.sourceUrl}/blob/main/static/doc/CONTRIBUTING.md',
                      enabled: false,
                    ),
                    const AboutLinkTile.route(
                      icon: Icons.favorite_outline_rounded,
                      title: '致谢',
                      route: '/tab/settings/about/credits',
                      enabled: false,
                    ),
                    const AboutLinkTile(
                      icon: Icons.balance_rounded,
                      title: 'GPL-3.0 许可证',
                      url: '${ApiEndpoints.sourceUrl}/blob/main/LICENSE',
                      enabled: false,
                    ),
                    const AboutLinkTile.route(
                      icon: Icons.description_outlined,
                      title: '第三方许可证',
                      route: '/tab/settings/about/license',
                      enabled: false,
                    ),
                  ],
                ),
              ];
              if (constraints.maxWidth >= 640 &&
                  MediaQuery.textScalerOf(context).scale(14) < 21) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: sections[0]),
                    const SizedBox(width: 16),
                    Expanded(child: sections[1]),
                  ],
                );
              }
              return Column(
                children: [
                  sections[0],
                  const SizedBox(height: 24),
                  sections[1]
                ],
              );
            }),
          ],
        ),
      );
}

class _ProjectHeader extends StatelessWidget {
  const _ProjectHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              '看番日记',
              style: theme.textTheme.displayMedium?.copyWith(
                color: colors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            ApiEndpoints.version,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '个人番剧资料库与独立日记本',
            style: theme.textTheme.bodyLarge,
          ),
          const SizedBox(height: 12),
          Text(
            '本应用基于 Kazumi（GPL-3.0）修改，保留原作者版权与致谢。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
