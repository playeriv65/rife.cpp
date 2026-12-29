import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../model/web_site.dart';
import '../../ports/web_pages.dart';
import '../../state/browsing.dart';
import '../player/video_view.dart';
import '../room.dart';
import 'found_pages.dart';
import 'kept_pages.dart';
import 'site_sign.dart';
import 'start_page.dart';
import 'tabs_page.dart';

/// Web sites whose videos get new frames. The page itself lies below, in a hole.
class BrowserPage extends StatefulWidget {
  final Browsing browsing;
  const BrowserPage({super.key, required this.browsing});

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> {
  final _typed = TextEditingController();
  late final _focus = FocusNode()..addListener(_focused);
  final _listening = <StreamSubscription<void>>[];

  /// How many things of ours lie above the page.
  int _above = 0;

  /// An address is being typed.
  bool _typing = false;
  Browsing get _browsing => widget.browsing;

  @override
  void initState() {
    super.initState();
    _browsing.addListener(_show);
    _listening.addAll([
      _browsing.pages.pressed.listen((link) => _over(() => _askLink(link))),
      _browsing.pages.files.listen((file) => _over(() => _askFile(file))),
    ]);
    _show();
  }

  @override
  void dispose() {
    for (final one in _listening) {
      unawaited(one.cancel());
    }
    _browsing.removeListener(_show);
    _typed.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// The site of the page, unless somebody types an address.
  void _show() {
    final address = _browsing.address;
    final text = address == null ? '' : hostOf(address);
    if (!_focus.hasFocus && _typed.text != text) _typed.text = text;
  }

  void _focused() {
    if (_focus.hasFocus == _typing) return;
    _typing = _focus.hasFocus;
    if (_typing) {
      _typed.text = _browsing.address ?? '';
      _typed.selection = TextSelection(baseOffset: 0, extentOffset: _typed.text.length);
    } else {
      _show();
    }
    _cover(_typing);
    setState(() {});
  }

  void _cover(bool on) {
    _above += on ? 1 : -1;
    unawaited(_browsing.pages.cover(_above > 0));
  }

  /// Until what [opens] is closed again the page does not get the finger.
  Future<T?> _over<T>(Future<T?> Function() opens) async {
    if (!mounted) return null;
    _cover(true);
    try {
      return await opens();
    } finally {
      _cover(false);
    }
  }

  void _go(String text) {
    _focus.unfocus();
    if (addressFor(text) case final address?) _browsing.open(address);
  }

  void _back() {
    if (_focus.hasFocus) return _focus.unfocus();
    final page = _browsing.page;
    if (page?.full ?? false) {
      unawaited(_browsing.pages.leaveFull());
    } else if (page?.back ?? false) {
      unawaited(_browsing.pages.back());
    } else {
      Navigator.of(context).pop(); // the tab stays as it is for the next time
    }
  }

  Future<void> _tabs() async {
    _focus.unfocus();
    await _over(() async {
      await _browsing.remember();
      return mounted ? _push(TabsPage(_browsing)) : null;
    });
  }

  Future<void> _push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<T?> _sheet<T>(List<Widget> Function(BuildContext context) lines) => showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 480),
    builder: (context) => SingleChildScrollView(
      padding: EdgeInsets.only(bottom: 8 + MediaQuery.paddingOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, children: lines(context)),
    ),
  );

  Future<void> _menu() async {
    _focus.unfocus();
    final l10n = L10n.of(context), language = Localizations.localeOf(context).languageCode;
    final Browsing(:address, :offersIncognito, :monitor) = _browsing;
    final chosen = await _over(
      () => _sheet<VoidCallback>((context) {
        final large = lettersOf(context) > 1.5; // the words need the room of the icons
        Widget line(IconData icon, String text, VoidCallback what, {bool? on}) => ListTile(
          leading: large ? null : Icon(icon),
          title: Text(text),
          trailing: on == null
              ? null
              : ExcludeFocus(
                  child: IgnorePointer(
                    child: Switch(value: on, onChanged: (_) {}),
                  ),
                ),
          onTap: () => Navigator.of(context).pop(what),
        );
        final bookmarked = address != null && _browsing.bookmarked;
        final desktop = address != null && _browsing.desktop;
        return [
          line(Icons.add, l10n.newTab, _browsing.add),
          if (offersIncognito)
            line(Icons.visibility_off_outlined, l10n.incognitoTab, () => _browsing.add(incognito: true)),
          const Divider(),
          if (address != null) ...[
            line(
              bookmarked ? Icons.star : Icons.star_border,
              bookmarked ? l10n.removeBookmark : l10n.addBookmark,
              () => _browsing.bookmarked = !bookmarked,
            ),
            line(Icons.add_to_home_screen, l10n.addToHomeScreen, () => _browsing.pin(language)),
            line(Icons.desktop_windows_outlined, l10n.desktopPage, () => _browsing.desktop = !desktop, on: desktop),
            const Divider(),
          ],
          line(Icons.bookmarks_outlined, l10n.bookmarks, () => _over(() => _push(BookmarksPage(_browsing)))),
          line(Icons.history, l10n.history, () => _over(() => _push(HistoryPage(_browsing)))),
          line(Icons.download_outlined, l10n.webDownloads, () => _over(() => _push(DownloadsPage(_browsing)))),
          const Divider(),
          line(Icons.speed, l10n.showMonitor, () => _browsing.monitor = !monitor, on: monitor),
        ];
      }),
    );
    chosen?.call();
  }

  Future<void> _askLink(String link) async {
    final l10n = L10n.of(context);
    final chosen = await _sheet<VoidCallback>((context) {
      Widget line(IconData icon, String text, VoidCallback what) =>
          ListTile(leading: Icon(icon), title: Text(text), onTap: () => Navigator.of(context).pop(what));
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(link, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
        ),
        line(Icons.add, l10n.openInNewTab, () => _browsing.add(address: link, incognito: _browsing.tab.incognito)),
        if (_browsing.offersIncognito && !_browsing.tab.incognito)
          line(
            Icons.visibility_off_outlined,
            l10n.openInIncognito,
            () => _browsing.add(address: link, incognito: true),
          ),
        line(Icons.copy, l10n.copyLink, () {
          unawaited(Clipboard.setData(ClipboardData(text: link)));
          _say(l10n.copied);
        }),
      ];
    });
    chosen?.call();
  }

  Future<void> _askFile(WebFile file) async {
    final l10n = L10n.of(context);
    final size = file.bytes == null ? null : '${(file.bytes! / 1e6).toStringAsFixed(1)} MB';
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.downloadQuestion),
        content: Text([file.name, ?size, Uri.parse(file.address).host].join('\n')),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(l10n.download)),
        ],
      ),
    );
    if (!(sure ?? false)) return;
    _say(await _browsing.download(file) ? l10n.downloadStarted(file.name) : l10n.downloadRefused);
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_browsing, _browsing.library, _browsing.icons]),
    builder: (context, _) {
      final l10n = L10n.of(context);
      final Browsing(:page, :address) = _browsing;
      final full = page?.full ?? false, typing = _typing;
      final problem = switch (page?.problem) {
        'old' => l10n.webViewOld,
        'no_https' => l10n.webNoHttps,
        'certificate' => l10n.webCertificate,
        _ => null,
      };
      // Held sideways a phone has no lines to give away
      final low = MediaQuery.sizeOf(context).height < 480;
      return PopScope(
        canPop: address == null && !typing,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _back();
        },
        child: Scaffold(
          // Not in the body: messages appear above it
          bottomNavigationBar: full || low || typing
              ? null
              : SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [..._ways(l10n), ..._tools(context, l10n)],
                    ),
                  ),
                ),
          body: full
              ? const _Page()
              : SafeArea(
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
                        child: Row(
                          children: [
                            if (low && !typing) ..._ways(l10n),
                            if (!typing) _home(l10n),
                            Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(left: typing ? 12 : 4, right: low && !typing ? 4 : 12),
                                child: _address(context, l10n, typing: typing),
                              ),
                            ),
                            if (low && !typing) ..._tools(context, l10n),
                          ],
                        ),
                      ),
                      SizedBox(
                        height: 2,
                        child: address != null && (page?.progress ?? 0) < 1
                            ? LinearProgressIndicator(value: page?.progress)
                            : null,
                      ),
                      if (problem != null && !typing) _problem(context, problem),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            address == null ? StartPage(_browsing) : _Page(onPlace: _browsing.pages.place),
                            if (typing) FoundPages(browsing: _browsing, typed: _typed, onGo: _go),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      );
    },
  );

  Widget _problem(BuildContext context, String text) {
    final ThemeData(:colorScheme, :textTheme) = Theme.of(context);
    return Container(
      width: double.infinity,
      color: colorScheme.surfaceContainerHigh,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        spacing: 12,
        children: [
          Icon(Icons.info_outline, size: 20, color: colorScheme.onSurfaceVariant),
          Expanded(child: Text(text, style: textTheme.bodyMedium)),
        ],
      ),
    );
  }

  /// On the first page out of the browser, elsewhere to the first page.
  Widget _home(L10n l10n) => _browsing.address == null
      ? IconButton(tooltip: l10n.close, icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).pop())
      : IconButton(tooltip: l10n.sitesPage, icon: const Icon(Icons.home_outlined), onPressed: _browsing.home);

  Widget _address(BuildContext context, L10n l10n, {required bool typing}) {
    final colorScheme = Theme.of(context).colorScheme;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(kMinInteractiveDimension / 2),
      borderSide: BorderSide.none,
    );
    return TextField(
      controller: _typed,
      focusNode: _focus,
      autocorrect: false,
      enableSuggestions: !_browsing.tab.incognito,
      enableIMEPersonalizedLearning: !_browsing.tab.incognito,
      keyboardType: TextInputType.webSearch,
      textInputAction: TextInputAction.go,
      onSubmitted: _go,
      textAlignVertical: TextAlignVertical.center,
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: colorScheme.surfaceContainerHigh,
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(borderSide: BorderSide(color: colorScheme.primary, width: 2)),
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        hintText: l10n.addressOrSearch,
        prefixIcon: Padding(
          padding: const EdgeInsets.only(left: 14, right: 10),
          child: typing || _browsing.address == null
              ? const Icon(Icons.search, size: 20)
              : _browsing.tab.incognito
              ? const Icon(Icons.visibility_off_outlined, size: 20)
              : SiteSign(_browsing.iconOf(_browsing.tab), size: 20),
        ),
        prefixIconConstraints: const BoxConstraints(),
        suffixIcon: typing
            ? IconButton(tooltip: l10n.clear, iconSize: 20, icon: const Icon(Icons.close), onPressed: _typed.clear)
            : _browsing.address == null
            ? null
            : IconButton(
                tooltip: l10n.reload,
                iconSize: 20,
                icon: const Icon(Icons.refresh),
                onPressed: _browsing.pages.reload,
              ),
      ),
    );
  }

  List<Widget> _ways(L10n l10n) {
    final Browsing(:page, :pages) = _browsing;
    return [
      IconButton(
        tooltip: l10n.back,
        icon: const Icon(Icons.arrow_back),
        onPressed: page?.back ?? false ? pages.back : null,
      ),
      IconButton(
        tooltip: l10n.forward,
        icon: const Icon(Icons.arrow_forward),
        onPressed: page?.forward ?? false ? pages.forward : null,
      ),
    ];
  }

  List<Widget> _tools(BuildContext context, L10n l10n) {
    final colorScheme = Theme.of(context).colorScheme;
    final Browsing(:page, :address, :tabs) = _browsing;
    final frames = address != null && _browsing.frames;
    return [
      IconButton(
        tooltip: l10n.addNewFrames,
        isSelected: frames,
        icon: const Icon(Icons.motion_photos_off_outlined),
        // In colour while they are made
        selectedIcon: Icon(
          Icons.animation,
          color: page?.makes ?? false ? colorScheme.primary : colorScheme.onSurfaceVariant,
        ),
        onPressed: address == null ? null : () => _browsing.frames = !frames,
      ),
      IconButton(
        tooltip: l10n.tabs,
        icon: Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: colorScheme.onSurfaceVariant, width: 2),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            '${tabs.length}',
            textScaler: TextScaler.noScaling,
            style: TextStyle(fontSize: 11, height: 1, fontWeight: FontWeight.w700, color: colorScheme.onSurfaceVariant),
          ),
        ),
        onPressed: _tabs,
      ),
      IconButton(tooltip: l10n.menu, icon: const Icon(Icons.more_vert), onPressed: _menu),
    ];
  }
}

/// The hole; without [onPlace] the page knows that it has the whole screen.
class _Page extends StatelessWidget {
  final ValueChanged<Rect>? onPlace;
  const _Page({this.onPlace});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, _) {
      if (onPlace case final place?) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!context.mounted) return;
          final box = context.findRenderObject()! as RenderBox;
          // In the browser, not on the screen: that has it aside while a route slides
          final browser = context.findAncestorStateOfType<_BrowserPageState>()!.context.findRenderObject();
          place(box.localToGlobal(Offset.zero, ancestor: browser) & box.size);
        });
      }
      return const CustomPaint(painter: Hole(), child: SizedBox.expand());
    },
  );
}
