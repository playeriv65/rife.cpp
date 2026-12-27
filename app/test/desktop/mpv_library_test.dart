// The real mpv in this process, on a computer without a screen: options, connection, end and a second start.
//   cc -shared -fPIC -I<include of mpv> native/mpv_host.c -o libmpv_host.so -L<libraries> -lmpv && KIT_MPV_HOST=libmpv_host.so flutter test test/desktop/mpv_library_test.dart

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/desktop/mpv_library.dart';
import 'package:rife_panel/src/desktop/folders.dart';
import 'package:rife_panel/src/desktop/mpv_player.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/ports/player.dart';

void main() {
  final library = Platform.environment['KIT_MPV_HOST'];
  late Directory folder;
  late Folders folders;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('kit');
    final settings = Directory(p.join(folder.path, 'player', 'settings'))..createSync(recursive: true);
    File('player/mpv.conf').copySync(p.join(settings.path, 'mpv.conf'));
    folders = Folders(program: folder.path, settings: folder.path, cache: p.join(folder.path, 'cache'));
  });
  tearDown(() => folder.deleteSync(recursive: true));

  MpvLibrary mpv(Map<String, String> settings) => MpvLibrary(
    folders,
    library: library!,
    engine: 'librife.so',
    settings: settings,
    certificates: Future.value('/no/file'),
    nameOf: (address) async => 'A film.mp4',
    screen: const Screen(width: 2772, height: 1272, rate: 120),
  );
  const silent = {'vo': 'null', 'ao': 'null', 'hwdec': 'no', 'autocreate-playlist': 'no'};

  test('plays, says what it does, ends and starts again', () async {
    final player = MpvPlayer(mpv(silent), folders);
    for (var i = 0; i < 2; i++) {
      final all = <PlayerStatus>[];
      final done = (await player.start(1, 'en')).forEach(all.add);
      await player.open(File('test/data/clip.mp4').absolute.path);
      while (!all.any((status) => status.duration > Duration.zero)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(all.last.screen.height, 1272);
      // Ours comes after that of the file, which is made for the desktop
      expect(await player.command(['get_property', 'autocreate-playlist']), false);
      expect(await player.command(['get_property', 'keep-open']), 'always');
      await player.quit();
      await done;
    }
  }, skip: library == null);

  test('a wrong option has its name in the error', () async {
    final player = MpvPlayer(mpv({'no-such-option': 'yes'}), folders);
    await expectLater(
      player.start(1, 'en'),
      throwsA(isA<PlayerException>().having((e) => e.message, 'message', contains('no-such-option'))),
    );
  }, skip: library == null);
}
