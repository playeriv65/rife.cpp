import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/web/frame_rate.dart';
import 'package:rife_panel/src/web/subtitles.dart';

const _second = Duration(seconds: 1);

void main() {
  test('SubRip, with marks and Windows line ends', () {
    final cues = readSubtitles(
      '\uFEFF1\r\n00:00:01,000 --> 00:00:02,500\r\n<i>One</i>\r\ntwo &amp; three\r\n\r\n'
      '2\r\n01:00:00,000 --> 01:00:01,000\r\n{\\an8}Up\r\n',
    );
    expect(cues, [
      (from: _second, to: const Duration(milliseconds: 2500), text: 'One\ntwo & three', top: false),
      (from: const Duration(hours: 1), to: const Duration(hours: 1, seconds: 1), text: 'Up', top: true),
    ]);
  });

  test('WebVTT, without hours, with notes and places', () {
    final cues = readSubtitles(
      'WEBVTT\n\nNOTE not shown\n\nname\n00:01.000 --> 00:02.000 line:5% align:start\n<v Ann>Hi\n\n'
      '00:02.000 --> 00:03.000 line:90%\nBye\n',
    );
    expect([for (final cue in cues) (cue.text, cue.top)], [('Hi', true), ('Bye', false)]);
  });

  test('SubStation Alpha: texts with commas, places by style and line, no drawings', () {
    final cues = readSubtitles('''
[Script Info]
Title: x
[V4+ Styles]
Format: Name, Fontname, Alignment
Style: Default,Arial,2
Style: Sign,Arial,8
[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:03.50,0:00:04.00,Sign,,0,0,0,,Shop
Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,{\\i1}Yes,{\\i0} he said\\NNo
Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,{\\p1}m 0 0 l 10 10
Comment: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,hidden
''');
    expect([for (final cue in cues) (cue.text, cue.top)], [('Yes, he said\nNo', false), ('Shop', true)]);
    expect(cues.first.from, _second);
  });

  test('something else has no subtitles', () => expect(readSubtitles('a --> b\n\x00\x01'), isEmpty));

  test('the frame rate comes from rounded times, also where frames were left out', () {
    List<double> times(double rate, [Set<int> without = const {}]) => [
      for (var i = 0; i < 25; i++)
        if (!without.contains(i)) (1000 * i / rate).round() / 1000,
    ];
    expect(frameRate(times(24)), 24);
    expect(frameRate(times(30, {3, 9})), 30);
    expect(frameRate(times(18)), closeTo(18, 0.1));
    expect(frameRate(times(24).take(5).toList()), 0);
  });
}
