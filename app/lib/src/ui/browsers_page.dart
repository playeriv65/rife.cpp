import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/generated/app_localizations.dart';
import '../model/found_browser.dart';
import '../state/browser_extension.dart';
import 'found_row.dart';

/// The browsers that the user has, and our extension in them: one button, and the steps that the browser leaves to the person.
class BrowsersPage extends StatefulWidget {
  final BrowserExtension extension;
  const BrowsersPage(this.extension, {super.key});

  @override
  State<BrowsersPage> createState() => _BrowsersPageState();
}

class _BrowsersPageState extends State<BrowsersPage> {
  BrowserExtension get _extension => widget.extension;

  @override
  void initState() {
    super.initState();
    unawaited(_extension.look());
  }

  Future<void> _install(FoundBrowser browser) async {
    await _copy(browser.kind.page);
    await _extension.install(browser);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _extension,
    builder: (context, _) {
      final l10n = L10n.of(context);
      final all = _extension.all;
      if (all == null) return const SizedBox.shrink();
      return ListView(
        children: [
          if (_extension.failure != null)
            _Line(l10n.errorOutputUnwritable, color: Theme.of(context).colorScheme.error)
          else if (_extension.renewed)
            _Line(l10n.extensionRenewed)
          else if (_extension.old)
            _Line(
              l10n.extensionOld,
              button: FilledButton(onPressed: _extension.renew, child: Text(l10n.renew)),
            ),
          if (all.isEmpty) _Line(l10n.noBrowsers),
          for (final browser in all) Padding(padding: const EdgeInsets.only(bottom: 12), child: _row(l10n, browser)),
        ],
      );
    },
  );

  Widget _row(L10n l10n, FoundBrowser browser) {
    final ThemeData(:colorScheme) = Theme.of(context);
    final FoundBrowser(:kind, :program) = browser;
    final waiting = _extension.waiting == kind;
    final store = _extension.stores.containsKey(kind);
    final has = !store && _extension.has(kind);
    return FoundRow(
      title: kind.label,
      place: program,
      lines: [
        if (waiting)
          Text(l10n.waitingForBrowser(kind.label), style: TextStyle(color: colorScheme.onSurfaceVariant))
        else if (has)
          Row(
            spacing: 6,
            children: [
              Icon(Icons.check_circle, size: 18, color: colorScheme.primary),
              Expanded(child: Text(l10n.extensionInstalled)),
            ],
          )
        else
          Text(l10n.browserReady, style: TextStyle(color: colorScheme.onSurfaceVariant)),
      ],
      buttons: [
        if (waiting)
          TextButton(onPressed: _extension.cancel, child: Text(l10n.cancel))
        else if (store)
          FilledButton(onPressed: () => _extension.openStore(browser), child: Text(l10n.openStore))
        else if (has)
          TextButton(onPressed: () => _install(browser), child: Text(l10n.installAgain))
        else
          FilledButton(onPressed: () => _install(browser), child: Text(l10n.install)),
      ],
      below: waiting ? _Steps(kind, folder: _extension.folder) : null,
    );
  }
}

Future<void> _copy(String text) => Clipboard.setData(ClipboardData(text: text));

class _Line extends StatelessWidget {
  final String text;
  final Color? color;
  final Widget? button;
  const _Line(this.text, {this.color, this.button});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Wrap(
      spacing: 16,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(text, style: TextStyle(color: color)),
        ?button,
      ],
    ),
  );
}

/// What a person does in the browser. The numbers are those in the picture of its page (assets/browsers).
class _Steps extends StatelessWidget {
  final BrowserKind kind;
  final String folder;
  const _Steps(this.kind, {required this.folder});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final ThemeData(:colorScheme) = Theme.of(context);
    Widget step(int number, String text, [Widget? button]) => Row(
      spacing: 12,
      children: [
        CircleAvatar(
          radius: 12,
          backgroundColor: colorScheme.primary,
          child: Text('$number', style: TextStyle(fontSize: 14, color: colorScheme.onPrimary)),
        ),
        Expanded(
          child: Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [Text(text), ?button],
          ),
        ),
      ],
    );
    Widget copies(String label, String text) =>
        OutlinedButton.icon(icon: const Icon(Icons.copy, size: 18), label: Text(label), onPressed: () => _copy(text));
    final picture = 'assets/browsers/${kind.name}_${l10n.localeName == 'zh' ? 'zh' : 'en'}.png';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        step(1, l10n.stepAddress(kind.label), copies(l10n.copyAddress, kind.page)),
        step(2, l10n.stepDeveloper(kind.name)),
        step(3, l10n.stepLoad(kind.name)),
        Padding(
          padding: const EdgeInsets.only(left: 36),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 720),
            foregroundDecoration: BoxDecoration(
              border: Border.all(color: colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(8),
            ),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(8)),
            child: ExcludeSemantics(child: Image.asset(picture, filterQuality: FilterQuality.medium)),
          ),
        ),
        step(4, l10n.stepFolder, copies(l10n.copyFolder, folder)),
      ],
    );
  }
}
