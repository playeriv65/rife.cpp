// The mpv and FFmpeg of the APK open links: a server with https on this computer, and the libraries for arm64 in QEMU with the system's libraries out of an
// image of Android (docs/android.md).
//   KIT_MPV_PROGRAM=<starts test/android/native/mpv_main.c> KIT_CERTIFICATES=<folder of the image> flutter test test/android/links_test.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/android/phone_mpv.dart';
import 'package:rife_panel/src/desktop/folders.dart';
import 'package:rife_panel/src/desktop/mpv_library.dart';
import 'package:rife_panel/src/desktop/mpv_player.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/ports/player.dart';

/// The mpv of the app with everything that the app sets, in a process of its own.
class _Program extends MpvLibrary {
  final String program;
  _Program(this.program, super.folders, {required super.settings, required super.certificates})
    : super(library: '', engine: 'librife.so', nameOf: (_) async => null);

  @override
  Future<({Future<String> ended})> start(Map<String, String> options, int picture) async {
    final process = await Process.start(program, [
      for (final MapEntry(:key, :value) in (await all(options)).entries) ...[key, value],
    ]);
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    return (ended: process.exitCode.then((code) => '$code'));
  }
}

/// Gives out the files of a folder, in parts where it is asked for them.
class _Server {
  final HttpServer _server;
  final String folder;

  /// The ranges that were asked for, in order.
  final ranges = <String>[];

  /// How many bytes it sends before it hangs up, one for every answer; then whole answers.
  final cuts = <int>[];

  /// Bytes in a second.
  int speed = 1 << 30;
  _Server._(this._server, this.folder) {
    _server.listen((request) => _answer(request).catchError((_) {})); // the player hangs up when it jumps
  }

  static Future<_Server> start(String folder, String certificate) async => _Server._(
    await HttpServer.bindSecure(
      'localhost',
      0,
      SecurityContext()
        ..useCertificateChain('$certificate.pem')
        ..usePrivateKey('$certificate.key'),
    ),
    folder,
  );

  String link(String file) => 'https://localhost:${_server.port}/$file';
  Future<void> close() => _server.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    final file = File(p.join(folder, request.uri.pathSegments.last));
    final response = request.response;
    final size = file.lengthSync();
    final range = request.headers.value('range');
    if (range != null) ranges.add(range);
    final from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range ?? '')?[1] ?? '0');
    response
      ..statusCode = range == null ? 200 : 206
      ..contentLength = size - from
      ..headers.set('accept-ranges', 'bytes');
    if (range != null) response.headers.set('content-range', 'bytes $from-${size - 1}/$size');
    final cut = cuts.isEmpty ? null : cuts.removeAt(0);
    final socket = await response.detachSocket();
    final open = file.openSync()..setPositionSync(from);
    try {
      for (var left = math.min(size - from, cut ?? size); left > 0;) {
        final part = open.readSync(math.min(left, 1 << 16));
        socket.add(part);
        await socket.flush();
        await Future<void>.delayed(Duration(microseconds: part.length * 1000000 ~/ speed));
        left -= part.length;
      }
    } finally {
      open.closeSync();
      cut == null ? await socket.close() : socket.destroy();
    }
  }
}

Future<void> _run(String program, List<String> arguments, String folder) async {
  final result = await Process.run(program, arguments, workingDirectory: folder);
  if (result.exitCode != 0) throw StateError('$program ${arguments.join(' ')}\n${result.stderr}');
}

void main() {
  final program = Platform.environment['KIT_MPV_PROGRAM'];
  final skip = program == null ? 'needs KIT_MPV_PROGRAM' : null;
  late Directory folder;
  late MpvPlayer player;
  late List<PlayerStatus> all;
  late List<Object> errors;

  setUpAll(() async {
    if (skip != null) return;
    folder = Directory.systemTemp.createTempSync('links');
    Future<void> openssl(String arguments) => _run('openssl', arguments.split(' '), folder.path);
    const key = 'ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes';
    await openssl('req -x509 -newkey $key -keyout ca.key -out ca.pem -days 30 -subj /CN=Test');
    // right; of another site; too old; signed by nobody
    for (final (name, site, days) in [
      ('right', 'localhost', '-days 9'),
      ('other', 'b.example', '-days 9'),
      ('old', 'localhost', '-not_before 20200101000000Z -not_after 20210101000000Z'),
    ]) {
      await openssl(
        'req -x509 -newkey $key -keyout $name.key -out $name.pem $days -subj /CN=$name -CA ca.pem -CAkey ca.key '
        '-addext subjectAltName=DNS:$site',
      );
    }
    await openssl(
      'req -x509 -newkey $key -keyout nobody.key -out nobody.pem -days 9 -subj /CN=localhost -addext subjectAltName=DNS:localhost',
    );
    // As Phone.kt writes it: those of the phone, one behind the other
    final phone = Directory(Platform.environment['KIT_CERTIFICATES']!).listSync().whereType<File>().toList();
    expect(phone.length, greaterThan(100));
    File(p.join(folder.path, 'certificates.pem')).writeAsStringSync(
      [
        for (final file in [...phone, File(p.join(folder.path, 'ca.pem'))])
          RegExp(
            '-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----\n',
            dotAll: true,
          ).firstMatch(file.readAsStringSync())![0],
      ].join(),
    );
    // A minute, its index at the end as cameras write it, and the same as a list of parts
    const film = '-v error -f lavfi -i testsrc2=size=320x180:rate=24:duration=60 -c:v mpeg4 -b:v 1500k -g 48';
    await _run(Platform.environment['RIFE_FFMPEG'] ?? 'ffmpeg', [...film.split(' '), 'film.mp4'], folder.path);
    await _run(Platform.environment['RIFE_FFMPEG'] ?? 'ffmpeg', [
      ...film.split(' '),
      ...'-f hls -hls_time 4 -hls_playlist_type vod film.m3u8'.split(' '),
    ], folder.path);
    final settings = Directory(p.join(folder.path, 'player', 'settings'))..createSync(recursive: true);
    File('player/mpv.conf').copySync(p.join(settings.path, 'mpv.conf'));
  });
  tearDownAll(() {
    if (skip == null) folder.deleteSync(recursive: true);
  });

  setUp(() async {
    if (skip != null) return;
    final folders = Folders(program: folder.path, settings: folder.path, cache: p.join(folder.path, 'cache'));
    player = MpvPlayer(
      _Program(
        program!,
        folders,
        settings: {...PhoneMpv.settingsFor(folders), 'hwdec': 'no', 'ao': 'null'},
        certificates: Future.value(p.join(folder.path, 'certificates.pem')),
      ),
      folders,
    );
    all = [];
    errors = [];
    (await player.start(0, 'en')).listen(all.add, onError: errors.add);
  });
  tearDown(() async {
    if (skip == null) await player.quit();
  });

  Future<_Server> serve(String certificate) async {
    final server = await _Server.start(folder.path, p.join(folder.path, certificate));
    addTearDown(server.close);
    return server;
  }

  Future<void> until(bool Function() done, String what) async {
    for (var i = 0; i < 600; i++) {
      if (done()) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    fail('$what did not come: $errors');
  }

  Future<void> jump(int to) async {
    await player.command(['set_property', 'pause', true]);
    await player.command(['seek', to, 'absolute+exact']);
    await until(() => player.position.value.inSeconds == to, 'second $to');
  }

  for (final file in ['film.mp4', 'film.m3u8']) {
    test('$file plays and jumps', () async {
      final server = await serve('right');
      server.speed = 500000; // a fifth of the film when it jumps
      await player.open(server.link(file));
      await until(() => all.isNotEmpty && all.last.duration.inSeconds == 60, 'the film');
      final asked = server.ranges.length;
      await jump(50);
      await jump(5);
      expect(errors, isEmpty);
      if (file == 'film.mp4') expect(server.ranges.length, greaterThan(asked));
    }, skip: skip);
  }

  for (final certificate in ['other', 'old', 'nobody']) {
    test('the certificate "$certificate" is refused, and it is said', () async {
      final server = await serve(certificate);
      await player.open(server.link('film.mp4'));
      await until(() => errors.isNotEmpty, 'the error');
      expect(errors.single, isA<PlayerException>().having((e) => e.code, 'code', 'untrusted'));
      expect(server.ranges, isEmpty);
      // What is wrong with the next link is its own
      final right = await serve('right');
      await player.open(right.link('ca.pem'));
      await until(() => errors.length > 1, 'the second error');
      expect(errors.last, isA<PlayerException>().having((e) => e.code, 'code', 'unplayable'));
    }, skip: skip);
  }

  test('parts of a list come from a site with a wrong certificate', () async {
    final right = await serve('right'), wrong = await serve('nobody');
    final list = File(p.join(folder.path, 'film.m3u8')).readAsStringSync();
    File(p.join(folder.path, 'elsewhere.m3u8')).writeAsStringSync(
      const LineSplitter().convert(list).map((l) => l.endsWith('.ts') ? wrong.link(l) : l).join('\n'),
    );
    await player.open(right.link('elsewhere.m3u8'));
    await until(() => errors.isNotEmpty, 'the error');
    expect(errors.first, isA<PlayerException>().having((e) => e.code, 'code', 'untrusted'));
  }, skip: skip);

  test(
    'the film goes on after breaks',
    () async {
      final server = await serve('right');
      await player.open(server.link('film.mp4'));
      await until(() => all.isNotEmpty && all.last.duration.inSeconds == 60, 'the film');
      await player.command(['stop']);
      server
        ..ranges.clear()
        // the beginning, the index at the end, and then three times the film
        ..cuts.addAll([1 << 20, 1 << 20, 300000, 0, 0])
        ..speed = 4000000;
      await player.open(server.link('film.mp4'));
      await until(() => server.cuts.isEmpty, 'the breaks');
      await jump(58);
      expect(errors, isEmpty);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
