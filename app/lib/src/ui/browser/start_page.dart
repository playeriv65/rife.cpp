import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../model/web_site.dart';
import '../../state/browsing.dart';
import '../room.dart';
import 'site_sign.dart';

/// The first page of a tab: the sites of web/webview/sites, and the bookmarks.
class StartPage extends StatelessWidget {
  final Browsing browsing;
  const StartPage(this.browsing, {super.key});

  static const _most = 12; // bookmarks; the others are on their own page

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final l10n = L10n.of(context);
      final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
      final language = Localizations.localeOf(context).languageCode;
      final Browsing(:sites, :library, :icons) = browsing;
      final margin = pageMargin(context, constraints.maxWidth);
      final style = textTheme.bodyMedium!;
      final names = [for (final site in sites) site.nameIn(language)];
      final needed = (widthOf(context, names, style) + 16).clamp(80.0, double.infinity);
      final width = (constraints.maxWidth - 2 * margin).clamp(0.0, 720.0);
      final columns = (width / needed).floor().clamp(1, 8);
      Widget heading(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
        child: Text(text, style: textTheme.titleSmall?.copyWith(color: colorScheme.onSurfaceVariant)),
      );
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(margin, 0, margin, 24),
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: width,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (browsing.tab.incognito)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 24, 4, 0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 16,
                      children: [
                        Icon(Icons.visibility_off_outlined, color: colorScheme.primary),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 4,
                            children: [
                              Text(l10n.incognito, style: textTheme.titleMedium),
                              Text(l10n.incognitoAbout, style: style.copyWith(color: colorScheme.onSurfaceVariant)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                heading(l10n.sitesPage),
                Wrap(
                  runSpacing: 4,
                  children: [
                    for (final (i, name) in names.indexed)
                      SizedBox(
                        width: (width / columns).floorToDouble(),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => browsing.open(sites[i].address),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                            child: Column(
                              spacing: 8,
                              children: [
                                Container(
                                  width: 56,
                                  height: 56,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: colorScheme.surfaceContainer,
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: SiteSign(icons.of(sites[i].host), size: 32),
                                ),
                                Text(name, style: style, textAlign: TextAlign.center),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                if (library.bookmarks.isNotEmpty) ...[
                  heading(l10n.bookmarks),
                  for (final page in library.bookmarks.take(_most))
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      leading: SiteSign(icons.of(hostOf(page.address))),
                      title: Text(page.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(hostOf(page.address), maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () => browsing.open(page.address),
                    ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}
