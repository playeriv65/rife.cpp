import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../desktop/folders.dart';
import '../ports/web_pages.dart';

const _longest = Duration(seconds: 10);
const _most = 1 << 20; // bytes of an answer

/// The answer to a question without cookies; null: there is none.
Future<Uint8List?> _ask(Uri address, {String? agent}) async {
  final client = HttpClient()
    ..connectionTimeout = _longest
    ..userAgent = agent;
  Future<Uint8List?> ask() async {
    final answer = await (await client.getUrl(address)).close();
    if (answer.statusCode != HttpStatus.ok) return null;
    final bytes = BytesBuilder(copy: false);
    await for (final part in answer) {
      bytes.add(part);
      if (bytes.length > _most) return null;
    }
    return bytes.takeBytes();
  }

  try {
    return await ask().timeout(_longest);
  } on Exception {
    return null; // without a connection there are simply no suggestions and no signs
  } finally {
    client.close(force: true);
  }
}

/// From Bing, where the words are searched for too.
class BingSuggestions implements Suggestions {
  @override
  Future<List<String>> of(String text) async {
    final answer = await _ask(Uri.https('api.bing.com', '/qsonhs.aspx', {'q': text}));
    return answer == null ? const [] : suggestionsIn(utf8.decode(answer, allowMalformed: true));
  }
}

List<String> suggestionsIn(String answer) {
  final Object? all;
  try {
    all = jsonDecode(answer);
  } on FormatException {
    return const [];
  }
  return [
    if (all case {'AS': {'Results': final List<Object?> groups}})
      for (final group in groups)
        if (group case {'Suggests': final List<Object?> suggests})
          for (final one in suggests)
            if (one case {'Txt': final String text}) text,
  ];
}

/// In the cache, a file for each host.
class IconFiles implements IconStore {
  final Folders _folders;
  IconFiles(this._folders);

  File _file(String host) => File(p.join(_folders.cache, 'site_icons', Uri.encodeComponent(host)));

  @override
  Future<Uint8List?> read(String host) async {
    try {
      final icon = await _file(host).readAsBytes();
      return isPicture(icon) ? icon : null;
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<void> write(String host, Uint8List icon) async {
    await _file(host).parent.create(recursive: true);
    await _file(host).writeAsBytes(icon);
  }

  @override
  Future<Uint8List?> fetch(String address) async {
    final site = Uri.parse(address);
    // Some sites have no page for programs
    final page = await _ask(
      site,
      agent: 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/159.0.0.0 Safari/537.36',
    );
    for (final icon in iconsOf(site, page == null ? '' : utf8.decode(page, allowMalformed: true))) {
      final bytes = await _ask(icon);
      if (bytes != null && isPicture(bytes)) return bytes;
    }
    return null;
  }
}

/// Whether [bytes] begin as PNG, JPEG, GIF, WebP or ICO do. Some sites answer with a page that says that there is nothing.
bool isPicture(Uint8List bytes) {
  bool begins(List<int> start, [int at = 0]) =>
      bytes.length >= at + start.length && start.indexed.every((one) => bytes[at + one.$1] == one.$2);
  return begins(const [0x89, 0x50, 0x4E, 0x47]) ||
      begins(const [0xFF, 0xD8, 0xFF]) ||
      begins('GIF8'.codeUnits) ||
      begins('WEBP'.codeUnits, 8) ||
      begins(const [0, 0, 1, 0]);
}

/// Where the sign of [site] may be: what [page] names in its head, the largest first, but no drawing (SVG), which Flutter does not show; then the usual
/// places, where a page for phones (`m.`) may have none of its own.
List<Uri> iconsOf(Uri site, String page) {
  final named = <(int, String)>[];
  for (final found in RegExp('<link\\b[^>]*>', caseSensitive: false).allMatches(page)) {
    final link = found[0]!;
    String? value(String name) {
      final found = RegExp('\\b$name\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')', caseSensitive: false).firstMatch(link);
      return found?[1] ?? found?[2];
    }

    final kinds = value('rel')?.toLowerCase().split(' ') ?? const [];
    final href = value('href');
    final signs = kinds.contains('icon') || kinds.contains('apple-touch-icon');
    if (href == null || !signs || href.contains('.svg')) continue;
    final given = int.tryParse(value('sizes')?.toLowerCase().split('x').first ?? '');
    named.add((given ?? (kinds.contains('apple-touch-icon') ? 180 : 0), href.replaceAll('&amp;', '&')));
  }
  named.sort((a, b) => b.$1.compareTo(a.$1));
  return {
    for (final (_, href) in named) site.resolve(href),
    site.resolve('/favicon.ico'),
    if (site.host.startsWith('m.')) site.replace(host: 'www.${site.host.substring(2)}').resolve('/favicon.ico'),
  }.where((icon) => icon.isScheme('https')).toList();
}
