import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/video_info.dart';
import 'package:rife_panel/src/state/frame_player.dart';

import '../support/memory_rife.dart';

VideoInfo _info({double fps = 60, int seconds = 2}) => VideoInfo(
  width: 320,
  height: 180,
  fps: fps,
  duration: Duration(seconds: seconds),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MemoryRife rife;

  /// Pictures without end, or [count] of them.
  void answer([int count = 1000]) =>
      rife.pictures = (width, height) =>
          Stream.fromIterable(Iterable.generate(count, (_) => Uint8List(width * height * 4)));

  setUp(() {
    rife = MemoryRife();
    answer();
  });

  FramePlayer player(List<Clip> clips) {
    final player = FramePlayer(rife, clips);
    addTearDown(player.dispose);
    return player;
  }

  /// Until [p] has read its pictures, of this [width] if it is given: on a busy machine that takes its time.
  Future<void> idle(FramePlayer p, {int? width}) async {
    final waited = Stopwatch()..start();
    do {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    } while ((p.images.isEmpty || (width != null && p.images.first.width != width)) &&
        waited.elapsed < const Duration(seconds: 20));
  }

  test('reads the pictures at the size they are shown', () async {
    final p = player([(path: 'a', info: _info(), slowdown: 1)])..resize(const Size(160, 90));
    await idle(p);
    expect((p.images.single.width, p.images.single.height), (160, 90));
    p.resize(const Size(3200, 1800));
    await idle(p, width: 320);
    expect(p.images.single.width, 320);
  });

  test('two videos are read at the same moments', () async {
    final p = player([
      (path: 'original', info: _info(fps: 24, seconds: 1), slowdown: 4),
      (path: 'result', info: _info(seconds: 4), slowdown: 1),
    ])..resize(const Size(320, 180));
    await idle(p);
    rife.frameRequests.clear();
    await p.seek(120);
    final [original, result] = rife.frameRequests;
    expect((original.start, original.fps), (const Duration(milliseconds: 500), 240));
    expect((result.start, result.fps), (const Duration(seconds: 2), 60));
    expect(p.images, hasLength(2));
  });

  test('single steps show pictures that were read before', () async {
    final p = player([(path: 'a', info: _info(), slowdown: 1)])..resize(const Size(320, 180));
    await idle(p);
    final first = p.images;
    p.step(1);
    expect(p.position, 1);
    p.step(-1);
    expect(p.position, 0);
    expect(p.images, same(first));
    expect(rife.frameRequests, hasLength(1));

    await p.seek(50);
    p.step(-1);
    await idle(p);
    expect(p.position, 49);
    expect(rife.frameRequests, hasLength(3));
  });

  test('of many seeks only the first and the last are read', () async {
    final p = player([(path: 'a', info: _info(), slowdown: 1)])..resize(const Size(320, 180));
    await idle(p);
    rife.frameRequests.clear();
    for (var i = 10; i <= 100; i++) {
      p.seek(i);
    }
    await idle(p);
    expect(p.position, 100);
    expect(rife.frameRequests, hasLength(2));
  });

  test('stays within the video', () async {
    final p = player([(path: 'a', info: _info(), slowdown: 1)])..resize(const Size(320, 180));
    await idle(p);
    await p.seek(500);
    expect(p.position, p.length - 1);
    p.step(-500);
    await idle(p);
    expect(p.position, 0);
  });
}
