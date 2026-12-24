// Subtitles beside a film: SubRip, WebVTT, and the texts of SubStation Alpha without their looks.

/// A text and when it is shown; [top]: at the upper edge.
typedef Cue = ({Duration from, Duration to, String text, bool top});

/// The cues of a file, in the order of their time; none if it is something else.
List<Cue> readSubtitles(String file) {
  final lines = file.replaceFirst('\uFEFF', '').split(RegExp(r'\r\n|\r|\n'));
  final cues = lines.any((line) => line.trim().toLowerCase() == '[events]') ? _alpha(lines) : _blocks(lines);
  return cues.toList()..sort((a, b) => a.from.compareTo(b.from));
}

final _time = RegExp(r'^(?:(\d+):)?(\d{1,2}):(\d{1,2})(?:[.,](\d{1,3}))?$');
Duration? _parse(String text) => switch (_time.firstMatch(text.trim())) {
  null => null,
  final match => Duration(
    hours: int.parse(match[1] ?? '0'),
    minutes: int.parse(match[2]!),
    seconds: int.parse(match[3]!),
    milliseconds: int.parse((match[4] ?? '').padRight(3, '0')),
  ),
};

final _markup = RegExp(r'<[^>]*>|\{\\[^}]*\}');
const _signs = {'&lt;': '<', '&gt;': '>', '&nbsp;': '\u00A0', '&lrm;': '', '&rlm;': '', '&amp;': '&'};

/// SubRip and WebVTT: a line with two times, then text until an empty line.
Iterable<Cue> _blocks(List<String> lines) sync* {
  for (var i = 0; i < lines.length; i++) {
    final [from, ...rest] = lines[i].split('-->');
    if (rest.isEmpty) continue;
    final [end, ...settings] = rest.first.trim().split(RegExp(r'\s+'));
    final (start, stop) = (_parse(from), _parse(end));
    if (start == null || stop == null) continue;
    final text = <String>[];
    while (++i < lines.length && lines[i].trim().isNotEmpty) {
      text.add(lines[i]);
    }
    final all = text.join('\n');
    var plain = all.replaceAll(_markup, '');
    for (final MapEntry(:key, :value) in _signs.entries) {
      plain = plain.replaceAll(key, value);
    }
    // From the upper edge, in percent or in lines; the usual place is `line:-1`
    final line = settings.map(RegExp(r'^line:([\d.]+)(%?)').firstMatch).nonNulls.firstOrNull;
    final top = all.contains(r'{\an8}') || line != null && double.parse(line[1]!) < (line[2] == '%' ? 40 : 6);
    if (plain.trim().isNotEmpty) yield (from: start, to: stop, text: plain.trim(), top: top);
  }
}

Iterable<Cue> _alpha(List<String> lines) sync* {
  var fields = const ['layer', 'start', 'end', 'style', 'name', 'marginl', 'marginr', 'marginv', 'effect', 'text'];
  var events = false;
  final upper = <String>{}; // styles
  var style = const <String>[];
  for (final line in lines) {
    if (line.startsWith('[')) events = line.trim().toLowerCase() == '[events]';
    final at = line.indexOf(':');
    if (at < 0) continue;
    final kind = line.substring(0, at).trim().toLowerCase(), value = line.substring(at + 1);
    List<String> names() => [for (final name in value.split(',')) name.trim().toLowerCase()];
    switch (kind) {
      case 'format':
        events ? fields = names() : style = names();
      case 'style':
        final values = value.split(',');
        final (name, place) = (style.indexOf('name'), style.indexOf('alignment'));
        if (name < 0 || place < 0 || values.length != style.length) continue;
        if (const {'7', '8', '9'}.contains(values[place].trim())) upper.add(values[name].trim());
      case 'dialogue':
        // The text is the last field, and may have commas
        final values = value.split(',');
        if (values.length < fields.length) continue;
        String of(String name) => fields.contains(name) ? values[fields.indexOf(name)].trim() : '';
        final (start, stop) = (_parse(of('start')), _parse(of('end')));
        if (start == null || stop == null) continue;
        final raw = values.skip(fields.length - 1).join(',');
        if (RegExp(r'\\p[1-9]').hasMatch(raw)) continue; // a drawing
        final text = raw
            .replaceAll(RegExp(r'\{[^}]*\}'), '')
            .replaceAll(RegExp(r'\\[Nn]'), '\n')
            .replaceAll(r'\h', ' ');
        final own = RegExp(r'\\an(\d)').firstMatch(raw)?[1];
        final top = own == null ? upper.contains(of('style')) : const {'7', '8', '9'}.contains(own);
        if (text.trim().isNotEmpty) yield (from: start, to: stop, text: text.trim(), top: top);
    }
  }
}
