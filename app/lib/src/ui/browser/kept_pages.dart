import 'dart:async';

import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../model/web_page.dart';
import '../../model/web_site.dart';
import '../../state/browsing.dart';
import '../room.dart';
import 'site_sign.dart';

/// A page with what the browser has kept, or a sign and a line where there is nothing yet.
class _Kept extends StatelessWidget {
  final String title, nothing;
  final IconData sign;
  final int count;
  final Widget Function(BuildContext context, int i) line;
  final List<Widget> actions;
  const _Kept({
    required this.title,
    required this.nothing,
    required this.sign,
    required this.count,
    required this.line,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: [...actions, const SizedBox(width: 4)]),
      body: SafeArea(
        child: count == 0
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 12,
                  children: [
                    Icon(sign, size: 40, color: colorScheme.outline),
                    Text(nothing, style: textTheme.bodyLarge?.copyWith(color: colorScheme.onSurfaceVariant)),
                  ],
                ),
              )
            : LayoutBuilder(
                builder: (context, constraints) => ListView.builder(
                  padding: EdgeInsets.only(bottom: pageMargin(context, constraints.maxWidth)),
                  itemCount: count,
                  itemBuilder: line,
                ),
              ),
      ),
    );
  }
}

Widget _line(BuildContext context, Browsing browsing, WebPage page, VoidCallback onRemove, {String? time}) => ListTile(
  leading: SiteSign(browsing.icons.of(hostOf(page.address))),
  title: Text(page.name, maxLines: 1, overflow: TextOverflow.ellipsis),
  subtitle: Text([?time, hostOf(page.address)].join('  '), maxLines: 1, overflow: TextOverflow.ellipsis),
  trailing: IconButton(
    tooltip: L10n.of(context).remove,
    iconSize: 20,
    icon: const Icon(Icons.close),
    onPressed: onRemove,
  ),
  onTap: () {
    browsing.open(page.address);
    Navigator.of(context).pop();
  },
);

class BookmarksPage extends StatelessWidget {
  final Browsing browsing;
  const BookmarksPage(this.browsing, {super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([browsing.library, browsing.icons]),
    builder: (context, _) {
      final l10n = L10n.of(context), pages = browsing.library.bookmarks;
      return _Kept(
        title: l10n.bookmarks,
        nothing: l10n.noBookmarks,
        sign: Icons.star_border,
        count: pages.length,
        line: (context, i) =>
            _line(context, browsing, pages[i], () => browsing.library.setBookmark(pages[i].address, '', on: false)),
      );
    },
  );
}

class HistoryPage extends StatelessWidget {
  final Browsing browsing;
  const HistoryPage(this.browsing, {super.key});

  Future<void> _clear(BuildContext context, L10n l10n) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(l10n.clearHistoryQuestion),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(l10n.clear)),
        ],
      ),
    );
    if (sure ?? false) browsing.library.forgetAll();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([browsing.library, browsing.icons]),
    builder: (context, _) {
      final l10n = L10n.of(context), texts = MaterialLocalizations.of(context);
      final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
      final now = DateTime.now(), yesterday = DateTime(now.year, now.month, now.day - 1);
      // A day stands above its first page
      final lines = <Object>[];
      for (final page in browsing.library.history) {
        if (lines.lastOrNull case final WebPage before when before.sameDay(page.at)) {
        } else {
          lines.add(
            page.sameDay(now)
                ? l10n.today
                : page.sameDay(yesterday)
                ? l10n.yesterday
                : texts.formatFullDate(page.at),
          );
        }
        lines.add(page);
      }
      return _Kept(
        title: l10n.history,
        nothing: l10n.noHistory,
        sign: Icons.history,
        count: lines.length,
        actions: [
          if (lines.isNotEmpty)
            IconButton(
              tooltip: l10n.clearHistory,
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _clear(context, l10n),
            ),
        ],
        line: (context, i) => switch (lines[i]) {
          final WebPage page => _line(
            context,
            browsing,
            page,
            () => browsing.library.forget(page),
            time: texts.formatTimeOfDay(
              TimeOfDay.fromDateTime(page.at),
              alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
            ),
          ),
          final day => Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
            child: Text('$day', style: textTheme.titleSmall?.copyWith(color: colorScheme.primary)),
          ),
        },
      );
    },
  );
}

class DownloadsPage extends StatefulWidget {
  final Browsing browsing;
  const DownloadsPage(this.browsing, {super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  late final Timer _timer;
  var _states = const <int, DownloadState>{};
  Browsing get _browsing => widget.browsing;

  @override
  void initState() {
    super.initState();
    _look();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _look());
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<void> _look() async {
    final ids = [for (final download in _browsing.library.downloads) download.id];
    final states = await _browsing.pages.downloads(ids);
    if (mounted) setState(() => _states = Map.fromIterables(ids, states));
  }

  static String _megabytes(int bytes) => '${(bytes / 1e6).toStringAsFixed(bytes < 1e7 ? 1 : 0)} MB';

  Future<void> _open(WebDownload download) async {
    final l10n = L10n.of(context), messages = ScaffoldMessenger.of(context);
    if (await _browsing.pages.openDownload(download.id)) return;
    messages.showSnackBar(SnackBar(content: Text(l10n.noAppForFile)));
  }

  void _remove(WebDownload download, DownloadPhase? phase) {
    // One that is not finished is of no use
    if (phase == DownloadPhase.running || phase == DownloadPhase.waiting) {
      unawaited(_browsing.pages.cancelDownload(download.id));
    }
    _browsing.library.forgetDownload(download);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _browsing.library,
    builder: (context, _) {
      final l10n = L10n.of(context), downloads = _browsing.library.downloads;
      return _Kept(
        title: l10n.webDownloads,
        nothing: l10n.noDownloads,
        sign: Icons.download_outlined,
        count: downloads.length,
        line: (context, i) {
          final download = downloads[i], state = _states[download.id];
          final phase = state?.phase;
          final runs = phase == DownloadPhase.running || phase == DownloadPhase.waiting;
          final whole = state?.whole;
          return ListTile(
            leading: const Icon(Icons.insert_drive_file_outlined),
            title: Text(download.name, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(switch (phase) {
                  null => '',
                  DownloadPhase.waiting => l10n.waiting,
                  DownloadPhase.running =>
                    whole == null ? _megabytes(state!.bytes) : '${_megabytes(state!.bytes)} / ${_megabytes(whole)}',
                  DownloadPhase.done => '${_megabytes(state!.bytes)}  ${hostOf(download.address)}',
                  DownloadPhase.failed => l10n.downloadFailed,
                  DownloadPhase.gone => l10n.downloadGone,
                }),
                if (runs) LinearProgressIndicator(value: whole == null ? null : state!.bytes / whole),
              ],
            ),
            trailing: IconButton(
              tooltip: runs ? l10n.cancel : l10n.remove,
              iconSize: 20,
              icon: const Icon(Icons.close),
              onPressed: () => _remove(download, phase),
            ),
            onTap: phase == DownloadPhase.done ? () => _open(download) : null,
          );
        },
      );
    },
  );
}
