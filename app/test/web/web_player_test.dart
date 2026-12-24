@TestOn('browser')
library;

import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:cross_file/cross_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/ports/player.dart';
import 'package:rife_panel/src/web/picture.dart';
import 'package:rife_panel/src/web/web_files.dart';
import 'package:rife_panel/src/web/web_player.dart';
import 'package:rife_panel/src/web/web_store.dart';
import 'package:web/web.dart' show document, window;

/// The player of the page, without a film that it could play: `flutter test --platform chrome test/web`. With one: web/tests/kit.mjs.
void main() {
  late WebFiles files;
  late WebPlayer player;
  late PlayerStatus now;
  final errors = <String>[];

  setUp(() async {
    files = WebFiles();
    player = WebPlayer(Picture()..place(const Rect.fromLTWH(0, 0, 640, 360)), files);
    errors.clear();
    (await player.start(
      0,
      'en',
    )).listen((status) => now = status, onError: (Object e) => errors.add((e as PlayerException).code));
  });
  tearDown(() => player.quit());

  Future<PlayerStatus> after(List<Object?> command) async {
    await player.command(command);
    await Future<void>.delayed(Duration.zero);
    return now;
  }

  XFile file(String name, List<int> bytes) => XFile.fromData(Uint8List.fromList(bytes), name: name);

  test('the commands of the controls change what is reported', () async {
    expect((await after(['add', 'volume', -30])).media.volume, 70);
    expect((await after(['add', 'volume', 300])).media.volume, 100);
    expect((await after(['cycle', 'mute'])).media.muted, isTrue);
    expect((await after(['multiply', 'speed', 1.5])).media.speed, 1.5);
    expect((await after(['set_property', 'speed', 1])).media.speed, 1);
    expect((await after(['cycle-values', 'loop-file', 'inf', 'no'])).media.repeats, isTrue);
    expect((await after(['cycle-values', 'loop-file', 'inf', 'no'])).media.repeats, isFalse);
    for (final aspect in ['16:9', '4:3', '2.35:1', null]) {
      final status = await after(['cycle-values', 'video-aspect-override', '16:9', '4:3', '2.35:1', 'no']);
      expect(status.media.aspect, aspect);
    }
    expect((await after(['cycle-values', 'panscan', '1', '0'])).media.fills, isTrue);
  });

  test('a file keeps its name, and all that were given are the list', () async {
    final one = files.take(file('电影 1.mp4', [1])), two = files.take(file('b.mp4', [1]));
    files.take(file('b.srt', [1]));
    expect(files.take(file('b.mp4', [1])), isNot(two)); // chosen again
    await player.open(one);
    await Future<void>.delayed(Duration.zero);
    expect(now.title, '电影 1.mp4');
    expect([for (final entry in now.media.entries) entry.current], [true, false]);
  });

  test('a file that the browser does not know is closed and said to be so', () async {
    await player.open(files.take(file('a.avi', [1, 2, 3])));
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(errors, ['unknown_format']);
    expect(now.address, isNull);
    expect(files.videos, isEmpty);
  });

  test('a link is asked for once as readable and once without, then it is none to a video', () async {
    await player.open('${Uri.base.resolve('/nothing.mp4')}');
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(errors, ['not_a_video']);
  });

  test('subtitles in the encodings of China are read', () async {
    final head = '1\n00:00:00,000 --> 00:00:09,000\n'.codeUnits;
    await after([
      'sub-add',
      files.take(file('gb.srt', [...head, 0xD6, 0xD0, 0xCE, 0xC4])),
      'select',
    ]);
    expect(document.body!.textContent, contains('中文'));
    expect(now.media.subtitles.single.title, 'gb.srt');
    expect((await after(['cycle', 'sub'])).media.subtitles.single.selected, isFalse);
  });

  test('settings outlive the page', () async {
    const store = WebStore('test');
    expect(await store.read(), isEmpty);
    await store.write({'a': 1});
    expect(await store.read(), {'a': 1});
    window.localStorage.setItem('test', '{');
    expect(await store.read(), isEmpty);
    window.localStorage.removeItem('test');
  });
}
