import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/act.dart';
import 'package:rife_panel/src/model/media.dart';

void main() {
  test('what mpv says about a file is read', () {
    final media = Media.of(const {
      'volume': 70.0,
      'volume-max': 150.0,
      'speed': 1.25,
      'track-list': [
        {'id': 1, 'type': 'video', 'selected': true},
        {'id': 1, 'type': 'audio', 'lang': 'eng', 'codec': 'aac', 'selected': true},
        {'id': 1, 'type': 'sub', 'title': 'Signs', 'selected': false},
        {'id': 2, 'type': 'sub', 'lang': 'chi', 'selected': true},
      ],
      'chapter-list': [
        {'title': 'Prologue', 'time': 0.0},
        {'time': 12.5},
      ],
      'playlist': [
        {'filename': '/v/a.mkv'},
        {'filename': '/v/b.mkv', 'current': true},
      ],
      'loop-file': 'inf',
      'ab-loop-a': 3.5,
      'ab-loop-b': 'no',
      'video-aspect-override': 2.35,
      'panscan': 1.0,
      'hwdec-current': 'd3d11va-copy',
    });
    expect(media.sound.single.language, 'eng');
    expect(media.subtitles.map((track) => (track.id, track.title, track.selected)), [
      (1, 'Signs', false),
      (2, null, true),
    ]);
    expect(media.chapters.last.start, const Duration(milliseconds: 12500));
    expect(media.entries.map((entry) => entry.current), [false, true]);
    expect((media.repeats, media.sectionStart, media.sectionEnd), (true, const Duration(milliseconds: 3500), null));
    expect((media.aspect, media.fills, media.decoder), ('2.35:1', true, 'd3d11va-copy'));
  });

  test('without a file there are the values of a new player', () {
    final media = Media.of(const {'loop-file': false, 'hwdec-current': 'no', 'video-aspect-override': -1.0});
    expect((media.volume, media.speed, media.repeats, media.aspect, media.decoder), (100, 1, false, null, null));
  });

  for (final (ratio, width, height, crop) in [
    (2.35, 1920, 1080, '1920x816+0+132'), // black bars above and below
    (4 / 3, 1920, 1080, '1440x1080+240+0'), // at the sides
    (16 / 9, 1920, 1080, '1920x1080+0+0'),
  ]) {
    test('a picture of $width x $height is cut to ${ratio.toStringAsFixed(2)}', () {
      expect(cropTo(ratio, width, height), crop);
    });
  }

  test('no key does two things', () {
    final keys = [for (final act in Act.values) ...act.keys];
    expect(keys.toSet(), hasLength(keys.length));
  });
}
