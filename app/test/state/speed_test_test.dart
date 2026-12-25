import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/smoothing.dart';
import 'package:rife_panel/src/state/models.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/state/speed_test.dart';

import '../support/memory_player.dart';
import '../support/memory_rife.dart';

/// Starts of the program on one computer, of which nothing but the settings stays.
class _Computer {
  final store = MemoryStore();
  late MemoryRife rife;
  late SpeedTest test;
  DateTime time = DateTime(2026, 12, 25, 12);

  Future<void> start() async {
    rife = MemoryRife();
    final preferences = await Preferences.load(store);
    test = SpeedTest(rife, preferences, Models(rife, preferences, () {}), clock: () => time);
    test.run();
    await pumpEventQueue();
  }

  Future<void> finish({double slowdown = 1}) async {
    rife.speedTests.last.finishTest(slowdown: slowdown);
    await pumpEventQueue();
  }

  /// A start after the first one.
  Future<void> startAgain() async {
    await start();
    if (rife.speedTests.single.arguments.containsKey('extent')) return;
    await finish();
    await start();
  }

  List<String> get rows => [for (final preset in Preset.values) _text(test.stateOf(preset))];
  static String _text(PresetState state) => [
    state.readiness.name,
    if (state.kernels case (final done, final needed)?) '$done/$needed',
    state.level,
    ?state.p99Ms?.toStringAsFixed(1),
  ].join(' ');
}

void main() {
  late _Computer computer;
  setUp(() => computer = _Computer());

  test('the first start compiles, measures, and the presets become ready one after the other', () async {
    await computer.start();
    final run = computer.rife.speedTests.single;
    expect(run.arguments, {'model': '4.25.lite-exits', 'device': '0'});
    expect(computer.rows, ['waiting 360/3', 'waiting 720/3', 'waiting 720/4']);

    run.compiles({
      'test_picture': [12, 41],
    });
    expect(computer.rows, ['compiling 12/41 360/3', 'compiling 12/41 720/3', 'compiling 12/41 720/4']);
    run.compiles({
      '360/3': [34, 34],
      '720/3': [20, 35],
      '720/4': [0, 0],
    });
    expect(computer.rows, ['measuring 360/3', 'compiling 20/35 720/3', 'waiting 720/4']);
    run.finds(1);
    expect(computer.rows, ['ready 360/3 2.6', 'measuring 720/3', 'measuring 720/4']);
    run.finds(3);
    expect(computer.rows, ['ready 360/3 2.6', 'ready 720/3 5.2', 'ready 720/4 7.9']);
    await computer.finish();
    expect(computer.rows, ['ready 360/3 2.6', 'ready 720/3 5.2', 'ready 720/4 7.9']);
    expect((computer.test.progress, computer.test.now!.readGbS, computer.test.at), (null, 86, computer.time));
  });

  test('a later start looks briefly, and its times are the new ones', () async {
    await computer.startAgain();
    final run = computer.rife.speedTests.single;
    expect(run.arguments['extent'], 'brief');
    expect(computer.rows.first, 'waiting 360/3 2.6'); // as it was
    computer.time = computer.time.add(const Duration(days: 1));
    await computer.finish(slowdown: 1.05);
    expect(computer.rows, ['ready 360/3 2.7', 'ready 720/3 5.5', 'ready 720/4 8.3']);
    expect((computer.test.now!.readGbS!.round(), computer.test.at), (82, computer.time));
    expect((computer.rife.speedTests.length, computer.test.change), (1, null));
    expect(computer.test.sizes, hasLength(3));
  });

  test('a brief look keeps the presets, whatever it takes for one itself', () async {
    await computer.startAgain();
    final run = computer.rife.speedTests.single;
    run.finds(3, slowdown: 1.7);
    expect(computer.rows, ['ready 360/3 4.4', 'ready 720/3 8.8', 'ready 720/4 13.4']);
  });

  test('why a test found nothing is said until the next one', () async {
    await computer.start();
    computer.rife.speedTests.single.fail('device_failed');
    await pumpEventQueue();
    expect((computer.test.failure!.code, computer.test.wrong), ('device_failed', null));
    computer.test.again(rates: false);
    await pumpEventQueue();
    expect(computer.test.failure, null);
    computer.test.end();
    await pumpEventQueue();
    expect(computer.test.failure, null);
  });

  test('small changes add up', () async {
    await computer.startAgain();
    await computer.finish(slowdown: 1.1);
    await computer.start();
    await computer.finish(slowdown: 1.2);
    expect(computer.rife.speedTests, hasLength(2));
  });

  for (final (slowdown, changes, rows) in [
    (2.0, true, ['ready 360/3 5.2', 'ready 360/3 5.2', 'ready 720/3 10.4']),
    (1.3, false, ['ready 360/3 3.4', 'ready 720/3 6.8', 'ready 720/4 10.3']),
  ]) {
    test('a GPU that is $slowdown times as slow is tested once more, and only new presets are news', () async {
      await computer.startAgain();
      await computer.finish(slowdown: slowdown);
      expect(computer.rife.speedTests, hasLength(2));
      expect(computer.rife.speedTests.last.arguments, isNot(contains('extent')));
      await computer.finish(slowdown: slowdown);
      expect(computer.rows, rows);
      expect(computer.test.change, changes ? closeTo(slowdown, 0.01) : null);
      expect(computer.rife.speedTests, hasLength(2));

      await computer.start(); // the new speed is the usual one now
      await computer.finish(slowdown: slowdown);
      expect((computer.rife.speedTests.length, computer.test.change), (1, null));
    });
  }

  test('a video that comes first leaves what was known', () async {
    await computer.startAgain();
    computer.test.end();
    await pumpEventQueue();
    expect(computer.rife.speedTests.single.aborted, isTrue);
    expect(computer.rows, ['ready 360/3 2.6', 'ready 720/3 5.2', 'ready 720/4 7.9']);
    await computer.test.run();
    expect(computer.rife.speedTests, hasLength(1));
  });

  test('a first test that was ended leaves the presets not ready', () async {
    await computer.start();
    computer.rife.speedTests.single.finds(1);
    computer.test.end();
    await pumpEventQueue();
    expect(computer.rows, ['waiting 360/3', 'waiting 720/3', 'waiting 720/4']);
  });

  test('a preset whose level takes too long is ready and does not keep up', () async {
    await computer.start();
    await computer.finish(slowdown: 9);
    expect([for (final preset in Preset.values) computer.test.stateOf(preset).keepsUp], [false, false, false]);
    expect(computer.test.stateOf(Preset.smooth).readiness, Readiness.ready);
  });
}
