import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../state/browsing.dart';
import '../room.dart';
import 'site_sign.dart';

/// All tabs, as they looked when they were left.
class TabsPage extends StatefulWidget {
  final Browsing browsing;
  const TabsPage(this.browsing, {super.key});

  @override
  State<TabsPage> createState() => _TabsPageState();
}

class _TabsPageState extends State<TabsPage> {
  Browsing get browsing => widget.browsing;

  /// Begins where the open tab is.
  ScrollController? _scroll;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    void add({bool incognito = false}) {
      browsing.add(incognito: incognito);
      Navigator.of(context).pop();
    }

    return ListenableBuilder(
      listenable: Listenable.merge([browsing, browsing.icons]),
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: Text(l10n.tabs),
          actions: [
            if (browsing.offersIncognito)
              IconButton(
                tooltip: l10n.incognitoTab,
                icon: const Icon(Icons.visibility_off_outlined),
                onPressed: () => add(incognito: true),
              ),
            IconButton(tooltip: l10n.newTab, icon: const Icon(Icons.add), onPressed: add),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final margin = pageMargin(context, constraints.maxWidth);
              const gap = 12.0, above = 8.0, below = 24.0;
              final width = constraints.maxWidth - 2 * margin;
              final columns = ((width + gap) / (150 * lettersOf(context).clamp(1, 1.5) + gap)).floor().clamp(1, 6);
              final side = (width - gap * (columns - 1)) / columns;
              final height = (side * 1.2).clamp(160.0, 260.0), line = height + gap;
              final lines = (browsing.tabs.length / columns).ceil();
              final most = math.max(0.0, above + lines * line - gap + below - constraints.maxHeight);
              _scroll ??= ScrollController(
                initialScrollOffset: math.min(most, browsing.tabs.indexOf(browsing.tab) ~/ columns * line),
              );
              return GridView.builder(
                controller: _scroll,
                padding: EdgeInsets.fromLTRB(margin, above, margin, below),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisSpacing: gap,
                  crossAxisSpacing: gap,
                  mainAxisExtent: height,
                ),
                itemCount: browsing.tabs.length,
                itemBuilder: (context, i) => _card(context, l10n, browsing.tabs[i]),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _card(BuildContext context, L10n l10n, BrowserTab tab) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    final here = tab == browsing.tab;
    final title = switch (tab) {
      BrowserTab(address: null, incognito: true) => l10n.incognito,
      BrowserTab(address: null) => l10n.newTab,
      BrowserTab(:final title, :final address?) => title.isEmpty ? address.replaceFirst('https://', '') : title,
    };
    return Card.outlined(
      key: ValueKey(tab.id),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: here ? BorderSide(color: colorScheme.primary, width: 2) : BorderSide(color: colorScheme.outlineVariant),
      ),
      child: InkWell(
        onTap: () {
          browsing.select(tab);
          Navigator.of(context).pop();
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const SizedBox(width: 12),
                tab.incognito
                    ? const Icon(Icons.visibility_off_outlined, size: 18)
                    : SiteSign(browsing.iconOf(tab), size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: textTheme.labelLarge),
                ),
                IconButton(
                  tooltip: l10n.closeTab,
                  iconSize: 18,
                  icon: const Icon(Icons.close),
                  onPressed: () => browsing.remove(tab),
                ),
              ],
            ),
            Expanded(
              child: ColoredBox(
                color: colorScheme.surfaceContainer,
                child: tab.picture == null
                    ? Center(
                        child: tab.address == null
                            ? Icon(
                                tab.incognito ? Icons.visibility_off_outlined : Icons.grid_view,
                                size: 32,
                                color: colorScheme.onSurfaceVariant,
                              )
                            : SiteSign(browsing.iconOf(tab), size: 40),
                      )
                    : Image.memory(
                        tab.picture!,
                        fit: BoxFit.cover,
                        alignment: Alignment.topCenter,
                        gaplessPlayback: true,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
