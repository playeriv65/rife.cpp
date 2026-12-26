import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/ports/player.dart';
import 'package:rife_panel/src/ports/rife.dart';
import 'package:rife_panel/src/state/log.dart';
import 'package:rife_panel/src/state/logged_rife.dart';

import '../support/memory_log.dart';
import '../support/memory_rife.dart';
import '../support/playback_bench.dart';

void main() {
  late MemoryLog store;
  late DateTime now;
  setUp(() {
    store = MemoryLog();
    now = DateTime.utc(2026, 12, 25, 10);
  });
  Log log({bool endsHidden = false}) => Log(store, endsHidden: endsHidden, clock: () => now);
  List<String> said() => [
    for (final line in store.text.trim().split('\n')) line.replaceFirst(RegExp(r'^\S+ \S+ '), ''),
  ];

  test('a line has a time, a part and no names', () {
    log().add('mpv', 'cannot open /home/wang/活着.mkv\nand more');
    expect(store.text, '2026-12-25 10:00:00.000Z mpv: cannot open <path>\n  and more\n');
  });

  group('whether the last start ended as it should', () {
    for (final (name, act, crashed, hidden) in <(String, void Function(Log), bool, bool)>[
      ('closed', (log) => log.end(), false, false),
      ('lines while it closes', (log) => (log..end()).add('mpv', 'bye'), false, false),
      ('no end', (log) {}, true, false),
      ('goes on after the system wanted to end', (log) => (log..end()).show(), true, false),
      ('a phone ends a hidden app', (log) => log.hidden(), false, true),
      ('a phone in use', (log) => (log..hidden()).show(), true, true),
      ('a covered window of a computer', (log) => log.hidden(), true, false),
    ]) {
      test(name, () {
        act(log(endsHidden: hidden)..start('x'));
        expect(log(endsHidden: hidden).crashed, crashed);
      });
    }
    test('the first start', () => expect(log().crashed, isFalse));
    test('another window is still open', () {
      log().start('x');
      store.shared = true;
      expect(log().crashed, isFalse);
    });
  });

  test('the same line again is counted, and a flood is stopped', () {
    final log_ = log();
    for (var i = 0; i < 50; i++) {
      log_.add('mpv', 'late');
    }
    log_.add('mpv', 'other');
    expect(said(), ['mpv: late', 'mpv: (the same 49 times more)', 'mpv: other']);
    for (var i = 0; i < 1000; i++) {
      log_.add('mpv', 'line $i');
    }
    expect(said(), hasLength(lessThan(130)));
    now = now.add(const Duration(minutes: 1));
    log_.add('mpv', 'later');
    expect(said().last, 'mpv: later');
  });

  test('actions leave what was asked, how long it took and why it failed, and no file', () async {
    final rife = MemoryRife(), logged = LoggedRife(rife, log());
    final run = logged.run('video.interpolate', {'input': '/films/婚礼.mkv', 'fps': '60'});
    await null;
    now = now.add(const Duration(seconds: 3));
    rife.runs.single.finish('/films/婚礼_60fps.mkv');
    await run;
    final failed = logged.run('video.interpolate', {'input': r'C:\Films\Rome.mkv', 'fps': '60'});
    rife.runs.last.fail('device_failed');
    await expectLater(failed, throwsA(isA<RifeException>()));
    rife.failing.add('video.probe');
    rife.failure = 'input_missing';
    expect(said(), [
      'rife: video.interpolate fps=60',
      'rife: video.interpolate done after 3.0 s: {"duration_s":6,"size_mb":12.5}',
      'rife: video.interpolate fps=60',
      'rife: video.interpolate failed after 0.0 s: device_failed: message of device_failed',
    ]);
  });

  test('pictures that fail', () async {
    final rife = MemoryRife()..pictures = (_, _) => Stream.error(const RifeException('input_unreadable', '婚礼'));
    final frames = LoggedRife(rife, log()).frames('/films/婚礼.mkv', start: Duration.zero, fps: 24, width: 2, height: 2);
    await expectLater(frames, emitsError(isA<RifeException>()));
    expect(said(), ['rife: video.frames failed at 0.0 s: input_unreadable']);
  });

  test('what a failure says about a file is left out', () async {
    final rife = MemoryRife(), logged = LoggedRife(rife, log());
    final failed = logged.run('images.between', {'first': 'x', 'output': 'y'});
    rife.runs.last.fail('output_exists');
    await expectLater(failed, throwsA(isA<RifeException>()));
    expect(said().last, 'rife: images.between failed after 0.0 s: output_exists');
  });

  test('a film leaves its format and how the new frames do, not its name', () {
    fakeAsync((time) {
      final bench = PlaybackBench(time, log: log());
      bench.playback.open('/films/活着.mkv');
      time.flushMicrotasks();
      ['open', 'found', 'made'].forEach(bench.happens);
      bench.player.status!.addError(const PlayerException('ended', 'exit status 1: 活着 v1'));
      time.flushMicrotasks();
      bench.playback.dispose();
      expect(said(), contains('player: 1920x1080, 24.000 fps, decoder processor, screen 2560x1440 60 Hz'));
      expect(said(), contains('player: smooth, 720/3, mean 5.0 ms, P95 6.0 ms, shown 60 of 60 fps'));
      expect(said(), contains(startsWith('player: error ended: exit status 1')));
      expect(store.text, isNot(contains('活着')));
    });
  });

  test('a playback that goes up and down fills nothing', () {
    fakeAsync((time) {
      final bench = PlaybackBench(time, log: log());
      ['open', 'found'].forEach(bench.happens);
      for (var i = 0; i < 300; i++) {
        bench.happens(i.isEven ? 'made' : 'late');
      }
      bench.playback.dispose();
      expect(said(), hasLength(lessThan(10)));
    });
  });
}
