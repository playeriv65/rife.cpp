import 'dart:async';

import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../model/web_site.dart';
import '../../state/browsing.dart';
import 'site_sign.dart';

/// While somebody types: pages that were there before, and what others search for.
class FoundPages extends StatefulWidget {
  final Browsing browsing;
  final TextEditingController typed;
  final ValueChanged<String> onGo;
  const FoundPages({super.key, required this.browsing, required this.typed, required this.onGo});

  @override
  State<FoundPages> createState() => _FoundPagesState();
}

class _FoundPagesState extends State<FoundPages> {
  static const _pause = Duration(milliseconds: 200), _most = 6;
  Timer? _timer;
  var _words = const <String>[];
  late String _asked;

  @override
  void initState() {
    super.initState();
    _asked = widget.typed.text;
    widget.typed.addListener(_changed);
  }

  @override
  void dispose() {
    widget.typed.removeListener(_changed);
    _timer?.cancel();
    super.dispose();
  }

  void _changed() {
    final text = widget.typed.text;
    if (text == _asked) return;
    _asked = text;
    _timer?.cancel();
    // Nothing that is typed in an incognito tab goes anywhere before it is sent off, and no address does
    final asks = !widget.browsing.tab.incognito && text.trim().isNotEmpty && isSearch(text);
    setState(() => asks ? null : _words = const []);
    if (!asks) return;
    _timer = Timer(_pause, () async {
      final words = await widget.browsing.suggestions.of(text.trim());
      if (mounted && _asked == text) setState(() => _words = words);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final Browsing(:library, :icons, :address) = widget.browsing;
    final text = widget.typed.text;
    // The address of the page itself, which stands there at first, is no question
    final pages = text == address ? const <Never>[] : library.like(text);
    Widget line(Widget sign, String title, String? below, String goes) => ListTile(
      leading: sign,
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: below == null ? null : Text(below, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: IconButton(
        tooltip: l10n.insertText,
        icon: const Icon(Icons.north_west, size: 20),
        onPressed: () => widget.typed.value = TextEditingValue(
          text: goes,
          selection: TextSelection.collapsed(offset: goes.length),
        ),
      ),
      onTap: () => widget.onGo(goes),
    );
    return Material(
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          for (final page in pages)
            line(
              SiteSign(icons.of(hostOf(page.address))),
              page.name,
              page.address.replaceFirst('https://', ''),
              page.address,
            ),
          for (final words in _words.take(_most)) line(const Icon(Icons.search), words, null, words),
        ],
      ),
    );
  }
}
