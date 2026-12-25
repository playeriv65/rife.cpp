/// Takes out of a text what says who uses this computer and what they watch: names of files, paths, links, hosts, the user. It would rather take a
/// reason along than leave a name: a line about a film may lose most of its words.
class Cleaner {
  /// Longer lines are left out as a whole.
  static const longest = 8000;

  final Set<String> _hidden = {};
  RegExp? _names;

  /// Also takes out [name] wherever it turns up: the address of a film with its parts, a title, the name of the user.
  void hide(String name) {
    final before = _hidden.length;
    for (final part in [name.trim(), ..._parts(name.trim())]) {
      if (!_tells(part)) continue;
      _hidden.addAll([part, Uri.encodeComponent(part), Uri.encodeFull(part), part.replaceAll(r'\', r'\\')]);
    }
    if (_hidden.length != before) _names = null;
  }

  static Iterable<String> _parts(String name) sync* {
    if (name.contains('://') && Uri.tryParse(name) != null) {
      final link = Uri.parse(name);
      yield link.host;
      for (final part in [link.path, link.query, link.fragment]) {
        for (final piece in part.split(RegExp('[/&=;,:]'))) {
          yield piece;
          yield _decoded(piece);
        }
      }
      return;
    }
    final pieces = name.split(RegExp(r'[\\/]')).where((piece) => piece.isNotEmpty).toList();
    if (pieces.length < 2) return;
    yield pieces.last;
    yield pieces.last.replaceFirst(RegExp(r'\.[^.]*$'), '');
    yield pieces[pieces.length - 2];
  }

  static String _decoded(String text) {
    try {
      return Uri.decodeComponent(text);
    } on ArgumentError {
      return text; // a lone percent sign
    }
  }

  /// Not a number or a single letter, which would be found everywhere.
  static bool _tells(String part) =>
      part.contains(RegExp(r'[^\x00-\x7f]')) || part.length > 1 && !RegExp(r'^[\d\W]*$').hasMatch(part);

  /// Of two letters only as written: `It` is a film, `it` is not.
  RegExp get _all {
    final names = _hidden.toList()..sort((a, b) => b.length - a.length);
    return RegExp(
      '(?<![A-Za-z0-9])(?:${names.map((name) => name.length > 2 ? '(?i:${RegExp.escape(name)})' : RegExp.escape(name)).join('|')})(?![A-Za-z0-9])',
    );
  }

  static const _endings =
      'mkv|mp4|m4v|mov|webm|avi|m?ts|m2ts|wmv|asf|flv|f4v|mpe?g|m2v|vob|ogv|ogm|3gp|3g2|rm|rmvb|divx|mxf|y4m|iso|ifo|'
      'mka|m4a|m4b|aac|mp3|flac|opus|ogg|oga|e?ac3|dts|wav|wma|srt|ass|ssa|vtt|sub|sup|idx|lrc|m3u8?|pls|cue|nfo|torrent|part|'
      'png|jpe?g|webp|gif|bmp|tiff?|heic|avif|txt|pdf|docx?|zip|rar|7z';

  /// Where a path begins: `C:\`, `\\server`, `~/`, `/home`, also behind `=` or a quotation mark.
  static const _begins =
      r'(?:(?<![A-Za-z])[A-Za-z]:[\\/]|(?<![\w\\])\\\\[\w?.]|(?<!\w)~[\\/]|(?<![\w.<>/\\~])/(?=[^\s/]))';
  static const _scheme = r'[A-Za-z][A-Za-z0-9+.-]{1,60}://';

  /// Files of programs and drivers keep their name, not their folder.
  static final _program = RegExp(r'[\\/]([A-Za-z0-9_.+-]+\.(?:dll|exe|so[.\d]*)(?![A-Za-z0-9]).*)$');

  static final _path = RegExp('$_begins(?:.*[\\\\/])?(?:(?![:"\'])[^:]|[\'"](?=\\w))*');
  static final _rules = [
    (RegExp('(?:$_scheme|$_begins).*\\.(?:$_endings)(?![a-z0-9])', caseSensitive: false), '<path>'),
    (RegExp('$_scheme\\S*'), '<link>'),
    (_path, null),
    (RegExp('(?:(?<=: )|^)(?:(?!: ).)*[^\\s.]\\.(?:$_endings)(?![a-z0-9])', caseSensitive: false), '<file>'),
    (RegExp(r'[^\s<>"]{1,64}@[^\s<>"]+\.\w+'), '<mail>'),
    (
      RegExp(r'(?<=(?:host:? |host name |connect to |connected to |connection to ))[^\s<]+', caseSensitive: false),
      '<host>',
    ),
    (RegExp(r'(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?=:\d{2,5}\b| port )'), '<host>'),
    (
      RegExp(r'(?:GPU-)?\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b|\b[0-9a-f]{32}\b', caseSensitive: false),
      '<id>',
    ),
  ];

  String call(String text) => names(text).split('\n').map(_line).join('\n');

  /// Only what was hidden by name, for a long text that was cleaned before and may have names that were not known yet.
  String names(String text) => _hidden.isEmpty ? text : text.replaceAll(_names ??= _all, '<name>');

  String _line(String line) {
    if (line.length > longest) return '<a line of ${line.length} letters>';
    for (final (rule, instead) in _rules) {
      line = line.replaceAllMapped(rule, (match) => instead ?? '<path>${_program.firstMatch(match[0]!)?[1] ?? ''}');
    }
    return line;
  }

  /// The same for all texts in a value of JSON.
  Object? all(Object? value) => switch (value) {
    final String text => call(text),
    final List<Object?> list => [for (final item in list) all(item)],
    final Map<String, Object?> map => {for (final MapEntry(:key, :value) in map.entries) call(key): all(value)},
    _ => value,
  };
}
