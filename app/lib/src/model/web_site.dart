import 'dart:convert';

import 'action.dart';

/// A site of the browser's first page (web/webview/sites/sites.json).
class WebSite {
  final String name, address;

  /// The name in Chinese, where it has one.
  final String? chinese;

  /// Whether its page for computers is shown, because the one for phones only leads to an app.
  final bool desktop;
  const WebSite(this.name, this.address, {this.chinese, this.desktop = false});

  static List<WebSite> listFrom(String text) => [
    for (final site in (jsonDecode(text) as List<Object?>).cast<Json>())
      WebSite(
        site['name']! as String,
        site['address']! as String,
        chinese: site['chinese'] as String?,
        desktop: site['desktop'] as bool? ?? false,
      ),
  ];

  String get host => hostOf(address);
  String nameIn(String language) => language == 'zh' ? chinese ?? name : name;
}

/// What people call the site of an [address]: `www.` and `m.` are the same one.
String hostOf(String address) => Uri.parse(address).host.replaceFirst(RegExp(r'^(www|m)\.'), '');

const _search = 'www.bing.com'; // the one that can be reached everywhere

/// Whether what a person types is words to search for.
bool isSearch(String text) => addressFor(text)?.startsWith('https://$_search/search?') ?? false;

/// Where to go for what a person types: an address, with https whatever was there before, or else a search for the words. Null for nothing.
String? addressFor(String text) {
  final typed = text.trim();
  if (typed.isEmpty) return null;
  final given = Uri.tryParse(typed.contains('://') ? typed : 'https://$typed');
  if (given != null && given.host.contains('.') && given.userInfo.isEmpty && !typed.contains(RegExp(r'\s'))) {
    if (given.isScheme('https')) return '$given';
    if (given.isScheme('http')) return '${given.replace(scheme: 'https', port: given.port == 80 ? 443 : given.port)}';
  }
  return '${Uri.https(_search, '/search', {'q': typed})}';
}
