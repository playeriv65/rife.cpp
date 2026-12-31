// tests/test_dart.py runs these with the stand-in for the network, which shows the nearer picture.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:rife_cpp/bindings.dart' as c;
import 'package:rife_cpp/rife_cpp.dart';
import 'package:test/test.dart';

import '../tool/ffigen.dart' show headerStamp;

const width = 64, height = 48;
final model = Platform.environment['RIFE_MODEL']!;

List<String> log(String kind) => [
  for (final line in File(Platform.environment['RIFE_STUB_LOG']!).readAsLinesSync())
    if (line.startsWith('$kind ')) line,
];

/// Rows of [samples] bytes per pixel, each followed by [gap] bytes that belong to nobody.
Uint8List pixels(int seed, {int samples = 4, int gap = 0, int height = height}) => Uint8List.fromList([
  for (var y = 0; y < height; y++) ...[
    for (var x = 0; x < width; x++)
      for (var c = 0; c < samples; c++) c == 3 ? 255 : (y * 5 + x * 3 + c) * seed % 251,
    ...List.filled(gap, 99),
  ],
]);

Picture picture(int seed) => Picture(pixels(seed), width, height);

Matcher rifeError(RifeStatus status, String message) => isA<RifeException>()
    .having((e) => e.status, 'status', status)
    .having((e) => e.message, 'message', contains(message));

/// Picture [i] of a film with 24 per second: stripes that move, or noise.
Picture still(int i, {bool noise = false, int height = height}) {
  final random = Random(0);
  return Picture(
    Uint8List.fromList([
      for (var y = 0; y < height; y++)
        for (var x = 0; x < width; x++)
          for (var c = 0; c < 3; c++) noise ? random.nextInt(256) : 128 + (80 * sin((x - 3 * i) / 9 + c)).round(),
    ]),
    width,
    height,
    order: RifeOrder.rgb,
    time: i / 24,
  );
}

/// Blocks of random brightness that move by 2 pixels a picture; another [scene] has others.
Picture blocks(int scene, int moved, double time) {
  final random = Random(scene), light = List.generate(100, (_) => 20 + random.nextInt(216));
  return Picture(
    Uint8List.fromList([
      for (var y = 0; y < height; y++)
        for (var x = 0; x < width; x++) ...List.filled(3, light[y ~/ 12 * 10 + (x + 24 - 2 * moved) ~/ 12]),
    ]),
    width,
    height,
    order: RifeOrder.rgb,
    time: time,
  );
}

/// How many frames the network holds that were given ahead.
int held() => log('prepare').length - log('release').length;

void main() {
  late Interpolator between;
  setUp(() => between = Interpolator(model));
  tearDown(() => between.close());

  test('frames: a film from 24 to 60 per second, each picture given once', () async {
    final film = [for (var i = 0; i < 5; i++) still(i)], before = log('prepare').length;
    final made = await between.frames(Stream.fromIterable(film), fps: 60).toList();
    expect([for (final p in made) p.time], [for (var n = 0; n <= 10; n++) closeTo(n / 60, 1e-9)]);
    for (final (n, p) in made.indexed) {
      expect(p.bytes, film[(n * 24 / 60 + 0.5 + 1e-9).floor()].bytes, reason: 'picture $n');
    }
    expect((log('prepare').length - before, held()), (5, 0));
    expect(await between.frames(Stream.value(film[1]), fps: 60).toList(), hasLength(1));
    expect(await between.frames(const Stream.empty(), fps: 60).toList(), isEmpty);
  });

  test('frames: the picture before a cut stays, and so does one that is repeated', () async {
    for (final (film, cuts, at) in [
      ([still(0), still(1, noise: true)], true, 0),
      ([still(0), still(1, noise: true)], false, 1),
      ([still(0), still(1)], true, 1),
    ]) {
      final made = await between.frames(Stream.fromIterable(film), fps: 96, cuts: cuts).toList();
      expect(made[3].bytes, film[at].bytes); // at 0.75
    }
    final still0 = still(0), again = Picture(still0.bytes, width, height, order: RifeOrder.rgb, time: 1 / 24);
    final before = log('frame').length;
    expect(await between.frames(Stream.fromIterable([still0, again]), fps: 96).toList(), hasLength(5));
    expect(log('frame'), hasLength(before));
  });

  for (final line in File('../tests/times.tsv').readAsLinesSync().where((line) => !line.startsWith('#'))) {
    final [name, _, fps, times, marks, out] = line.split('\t');
    test('frames: every picture has its time: $name', () async {
      var (scene, moved) = (0, 0);
      final film = <Picture>[];
      for (final (i, ms) in times.split(' ').indexed) {
        if (i > 0 && marks[i - 1] == 'm') moved++;
        if (i > 0 && marks[i - 1] == 'c') scene++;
        film.add(blocks(scene, moved, double.parse(ms) / 1e3));
      }
      final calls = log('frame').length;
      final made = await between.frames(Stream.fromIterable(film), fps: double.parse(fps)).toList();
      final shown = [
        for (final p in made)
          (((p.time - film[0].time) * 1e6).round(), film.indexWhere((given) => identical(given.bytes, p.bytes))),
      ];
      expect(shown, [
        for (final one in out.split(' '))
          (int.parse(one.split('=')[0]), one.endsWith('+') ? -1 : int.parse(one.split('=')[1])),
      ]);
      final fresh = [
        for (final one in out.split(' '))
          if (one.endsWith('+')) one.split('=')[1],
      ];
      expect([
        for (final line in log('frame').skip(calls)) int.parse(line.split(' ').last),
      ], unorderedEquals([for (final one in fresh) min(2, fresh.where((other) => other == one).length)]));
    });
  }

  test('frames: a listener that waits stops the input, and one that leaves frees everything', () async {
    var given = 0, most = 0, ended = false;
    Stream<Picture> endless() async* {
      try {
        while (true) {
          yield still(given++);
          most = max(most, held());
        }
      } finally {
        ended = true;
      }
    }

    final made = StreamIterator(between.frames(endless(), fps: 60));
    for (var i = 0; i < 30; i++) {
      await made.moveNext();
    }
    final then = given;
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(given - then, lessThan(4));
    await made.cancel();
    expect((ended, held()), (true, 0));
    expect(most, inInclusiveRange(2, 3));

    final silent = StreamController<Picture>()..add(still(0)); // such as a camera that is covered
    final waiting = between.frames(silent.stream, fps: 60).listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await waiting.cancel().timeout(const Duration(seconds: 5));
    expect((silent.hasListener, held()), (false, 0));
  });

  test('frames: an error ends the stream and frees everything', () async {
    Future<List<Picture>> made(List<Picture> film) => between.frames(Stream.fromIterable(film), fps: 60).toList();
    await expectLater(made([still(0), still(1), still(2, height: 32)]), throwsArgumentError);
    await expectLater(made([still(1), still(0)]), throwsArgumentError);
    await expectLater(between.frames(Stream.error('broken file'), fps: 60).toList(), throwsA('broken file'));
    expect(held(), 0);
    final film = Stream.periodic(const Duration(milliseconds: 1), still);
    final closed = expectLater(between.frames(film, fps: 60).drain<void>(), throwsStateError);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await between.close();
    await closed;
  });

  for (final (order, samples) in [(RifeOrder.rgb, 3), (RifeOrder.rgba, 4), (RifeOrder.bgr, 3), (RifeOrder.bgra, 4)]) {
    test('the nearer picture in $order, from rows with a gap', () async {
      final (a, b) = (
        Picture(
          pixels(3, samples: samples, gap: 5),
          width,
          height,
          order: order,
          stride: width * samples + 5,
        ),
        Picture(pixels(7, samples: samples), width, height, order: order),
      );
      final early = await between.interpolate(a, b, 0.2), late = await between.interpolate(a, b, 0.7);
      expect(early.bytes, pixels(3, samples: samples));
      expect(late.bytes, b.bytes);
      expect((late.width, late.height, late.order, late.stride), (width, height, order, width * samples));
    });
  }

  test('a picture that is used again keeps its number, and a new one takes part like any other', () async {
    final a = picture(3), b = picture(7);
    final before = log('frame').length;
    final middle = await between.interpolate(a, b);
    await between.interpolate(a, middle);
    await between.interpolate(middle, b);
    final ids = [for (final line in log('frame').skip(before)) line.split(' ').sublist(1, 3)];
    expect(ids[1][0], ids[0][0]);
    expect(ids[2], [ids[1][1], ids[0][1]]);
    expect({...ids[0], ...ids[1]}, hasLength(3));
  });

  test('the isolate of the caller goes on, and calls may overlap', () async {
    final a = picture(3), b = picture(7);
    await between.interpolate(a, b);
    var ticks = 0;
    final timer = Timer.periodic(const Duration(milliseconds: 5), (_) => ticks++);
    final made = await Future.wait([
      for (final t in [0.1, 0.4, 0.6, 0.9]) between.interpolate(a, b, t),
    ]);
    timer.cancel();
    expect(ticks, greaterThan(5)); // four times RIFE_STUB_MS, which is 50
    expect([for (final p in made) p.bytes], [a.bytes, a.bytes, b.bytes, b.bytes]);
  });

  test('the size may change while calls run', () async {
    final opened = log('open').length;
    final made = await Future.wait([
      for (final h in [height, 32, height])
        between.interpolate(Picture(pixels(3, height: h), width, h), Picture(pixels(7, height: h), width, h)),
    ]);
    expect([for (final p in made) p.height], [height, 32, height]);
    expect(log('open').length - opened, 3);
  });

  test('close waits for the calls that run, and ends the Interpolator', () async {
    final made = between.interpolate(picture(3), picture(7), 0.9);
    await between.close();
    expect((await made).bytes, picture(7).bytes);
    expect(() => between.interpolate(picture(3), picture(7)), throwsStateError);
  });

  test('a network that nobody closes is closed at the end', () async {
    await Interpolator(model).interpolate(picture(3), picture(7)); // tests/test_dart.py counts
  });

  test('errors have the message of the library', () async {
    final missing = Interpolator('no such file.gguf');
    await expectLater(
      missing.interpolate(picture(3), picture(7)),
      throwsA(rifeError(RifeStatus.badModel, 'no such file.gguf')),
    );
    await missing.close();
    expect(() => Interpolator(model, level: 'fastest'), throwsA(rifeError(RifeStatus.badArgument, 'fastest')));
    await expectLater(between.interpolate(picture(3), picture(7), 2), throwsA(isA<RifeException>()));
  });

  test('pictures that do not fit are refused', () {
    expect(() => Picture(Uint8List(10), width, height), throwsArgumentError);
    expect(() => Picture(pixels(3), width, height, stride: 10), throwsArgumentError);
    expect(() => Picture(pixels(3), width, height, order: RifeOrder.planes), throwsArgumentError);
    final small = Picture(pixels(3, height: 32), width, 32);
    expect(() => between.interpolate(picture(3), small), throwsArgumentError);
  });

  test('devices', () async {
    final all = await devices();
    expect(all.map((d) => d.index), [for (var i = 0; i < all.length - 1; i++) i, c.RIFE_PROCESSOR]);
    expect(all.every((d) => d.name.isNotEmpty), isTrue);
    expect(all.last.missing, isNull);
    final onProcessor = Interpolator(model, device: all.last);
    // lines, not text up to '\n': those of Windows end differently
    int cpus() => File(Platform.environment['RIFE_STUB_LOG']!).readAsLinesSync().where((l) => l.endsWith('cpu')).length;
    final before = cpus();
    await onProcessor.interpolate(picture(3), picture(7));
    expect(cpus(), before + 1);
    await onProcessor.close();
  });

  test('the bindings are those of the header, and the model that of the catalog', () {
    expect(
      File('lib/src/rife.g.dart').readAsStringSync(),
      contains(headerStamp(File('../include/rife.h').readAsStringSync())),
      reason: 'run: dart run tool/ffigen.dart',
    );
    final catalog = jsonDecode(File('../models/models.json').readAsStringSync()) as Map<String, Object?>;
    final entries = (catalog['models']! as List<Object?>).cast<Map<String, Object?>>();
    final recommended = entries.firstWhere((m) => (m['tags']! as List<Object?>).contains('recommended'));
    expect((modelUrl, modelSha256), (recommended['url'], recommended['sha256']));
    expect(File('README.md').readAsStringSync(), contains(modelUrl));
  });
}
