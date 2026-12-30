import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/smoothing.dart';
import 'package:rife_panel/src/state/models.dart';
import 'package:rife_panel/src/state/preferences.dart';
import 'package:rife_panel/src/state/speed_test.dart';

import '../support/contract.dart' as contract;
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

  Future<void> finish({double slowdown = 1, Map<String, double> p99 = const {}}) async {
    rife.speedTests.last.finishTest(slowdown: slowdown, p99: p99);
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
    expect(run.arguments, {'model': 'rife-4.25-lite-enhanced'});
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
    expect(computer.rows, ['ready 360/3 2.6', 'measuring 720/3', 'waiting 720/4']);
    run.finds(3);
    expect(computer.rows, ['ready 360/3 2.6', 'ready 720/3 5.2', 'ready 720/4 9.5']);
    await computer.finish();
    expect(computer.rows, ['ready 360/3 2.6', 'ready 720/3 5.2', 'ready 720/4 9.5']);
    expect((computer.test.progress, computer.test.now!.readGbS, computer.test.at), (null, 86, computer.time));
  });

  test('a later start looks briefly, and its times are the new ones', () async {
    await computer.startAgain();
    final run = computer.rife.speedTests.single;
    expect(run.arguments['extent'], 'brief');
    expect(computer.rows.first, 'waiting 360/3 2.6'); // as it was
    computer.time = computer.time.add(const Duration(days: 1));
    await computer.finish(slowdown: 1.05);
    expect(computer.rows, ['ready 360/3 2.7', 'ready 720/3 5.5', 'ready 720/4 10.0']);
    expect((computer.test.now!.readGbS!.round(), computer.test.at), (82, computer.time));
    expect((computer.rife.speedTests.length, computer.test.change), (1, null));
    expect(computer.test.sizes, hasLength(3));
  });

  test('a brief look keeps the presets, whatever it takes for one itself', () async {
    await computer.startAgain();
    final run = computer.rife.speedTests.single;
    run.finds(3, slowdown: 1.7);
    expect(computer.rows, ['ready 360/3 4.4', 'ready 720/3 8.8', 'ready 720/4 16.1']);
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
    (2.0, true, ['ready 360/3 5.2', 'ready 480/3 6.2', 'ready 720/3 10.4']),
    (1.17, false, ['ready 360/3 3.0', 'ready 720/3 6.1', 'ready 720/4 11.1']),
  ]) {
    test('a GPU that is $slowdown times as slow is tested once more, and only new presets are news', () async {
      await computer.startAgain();
      await computer.finish(slowdown: slowdown);
      expect(computer.rife.speedTests, hasLength(2));
      expect(computer.rife.speedTests.last.arguments, isNot(contains('extent')));
      await computer.finish(slowdown: slowdown);
      expect(computer.rows, rows);
      expect(computer.test.change?.slowdown, changes ? closeTo(slowdown, 0.01) : null);
      expect(computer.test.change?.at(1080, 60), changes ? {Preset.quality: '720/3', Preset.balanced: '480/3'} : null);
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
    expect(computer.rows, ['ready 360/3 2.6', 'ready 720/3 5.2', 'ready 720/4 9.5']);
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

  /// Of every level at a size: `720/4 waiting`, `720/4 done 9.5 yes yes`; a dot where nobody knows.
  List<String> levels(int lines) => [
    for (final level in computer.test.levelNames)
      if (computer.test.levelState(lines, level) case final state?)
        [
          level,
          state.timing.name,
          ?state.speed?.p99Ms.toStringAsFixed(1),
          for (final keepsUp in state.keepsUp.values) {true: 'yes', false: 'no'}[keepsUp] ?? '.',
        ].join(' '),
  ];

  test('every level of a size goes from waiting over running to its time', () async {
    await computer.start();
    final run = computer.rife.speedTests.single;
    const none = ['360/3 waiting', '480/3 waiting', '720/3 waiting', '720/4 waiting'];
    expect(levels(1080), none);
    run.times(0);
    expect(levels(1080), ['360/3 running', ...none.skip(1)]);
    run.times(2);
    expect(levels(1080), ['360/3 done 2.6 yes yes', '480/3 done 3.1 yes yes', '720/3 running', '720/4 waiting']);
    run.times(5); // 1440p begins with 1080/4
    expect(levels(1080).last, '720/4 done 9.5 yes yes');
    expect(levels(1440), ['480/3 waiting', '720/3 running', '1080/3 waiting', '1080/4 done 18.7 yes no']);
    expect(levels(2160), ['480/3 waiting', '720/3 waiting', '1080/3 waiting', '1080/4 waiting']);
    await computer.finish();
    expect(levels(2160).last, '1080/4 done 24.5 no no');
  });

  test('before any test nothing is known, and an ended first one leaves it so', () async {
    await computer.start();
    computer.rife.speedTests.single.times(3);
    computer.test.end();
    await pumpEventQueue();
    expect(levels(1080), ['360/3 none', '480/3 none', '720/3 none', '720/4 none']);
  });

  test('measured again, each level has its old time until the new one is there', () async {
    await computer.start();
    await computer.finish();
    computer.test.again(rates: false);
    await pumpEventQueue();
    computer.rife.speedTests.last.times(1, slowdown: 2);
    expect(levels(1080), ['360/3 done 5.2 yes yes', '480/3 running 3.1', '720/3 waiting 5.2', '720/4 waiting 9.5']);
    computer.rife.speedTests.last.fail('device_failed');
    await pumpEventQueue();
    expect(levels(1080).first, '360/3 done 2.6 yes yes');
  });

  test('a brief look is about one size, and the others stay', () async {
    await computer.startAgain();
    computer.rife.speedTests.single.times(1);
    expect(levels(1080)[1], '480/3 running 3.1');
    expect(levels(2160).last, '1080/4 done 24.5 no no');
  });

  test('what was not timed follows from the others where that is certain', () async {
    await computer.start();
    computer.rife.speedTests.last.finishTest(leftOut: {'1080 360/3', '1080 720/4', '2160 480/3', '2160 1080/3'});
    await pumpEventQueue();
    expect(levels(1080), ['360/3 done yes yes', '480/3 done 3.1 yes yes', '720/3 done 5.2 yes yes', '720/4 done . .']);
    // at 4K 720/3 keeps up with 60 and 120, 1080/4 with neither
    expect(levels(2160), ['480/3 done yes yes', '720/3 done 7.9 yes yes', '1080/3 done . .', '1080/4 done 24.5 no no']);
  });

  test('all levels of a size agree only when each of them is done', () async {
    await computer.start();
    final run = computer.rife.speedTests.single;
    run.times(3);
    expect(computer.test.agreedAt(1080, 60), null);
    run.times(4);
    expect(computer.test.agreedAt(1080, 60), isTrue);
    await computer.finish();
    expect(
      [
        for (final fps in const [60, 120]) computer.test.agreedAt(1440, fps),
      ],
      [true, null],
    );
    computer.test.again(rates: false);
    await pumpEventQueue();
    expect(computer.test.agreedAt(1080, 60), null);
    await computer.finish(slowdown: 9);
    expect(computer.test.agreedAt(1080, 60), isFalse);
  });

  test('two that ask at once do not test twice', () async {
    await computer.start();
    computer.test.run(rates: true);
    computer.test.run(rates: true);
    await pumpEventQueue();
    expect(computer.rife.speedTests, hasLength(1));
    await computer.finish();
    expect((computer.rife.speedTests.length, computer.test.rates!.writeGbS), (1, 64.3));
  });

  test('presets that another rule made are worked out again from the times, without a new test', () async {
    // As a program with 0.3 instead of 0.45 for balanced has kept them
    final old = contract.presets();
    for (final size in (old['sizes']! as List).cast<Map<String, Object>>().skip(1)) {
      (size['presets']! as List).cast<Map<String, Object>>().first['balanced'] = '480/3';
    }
    computer.store.values = {
      'speed': {
        'a AMD 26.10.1 rife-4.25-lite-enhanced 2026-12-22 0.1.0': {...old, 'at': '2026-12-25T12:00:00.000'},
      },
    };
    await computer.start();
    expect(computer.rife.speedTests.single.arguments['extent'], 'brief');
    expect(computer.test.presetsAt(1440, '720/3', fps: 60), [Preset.balanced]);
    expect(computer.test.presetsAt(2160, '720/3', fps: 60), [Preset.balanced, Preset.quality]);
    expect(computer.test.presetsAt(2160, '720/3', fps: 120), isEmpty);
    expect(computer.test.presetsAt(2160, '480/3', fps: 120), Preset.values);
    expect(computer.test.at, DateTime(2026, 12, 25, 12));
    final kept = ((computer.store.values['speed']! as Map).values.single as Map)['sizes'] as List;
    expect(
      ((kept[1] as Map)['presets'] as List).first,
      containsPair('balanced', '720/3'),
    ); // the extension reads them there
  });

  test('kept times in which a better level is clearly faster are measured again as a whole, once', () async {
    Future<void> with4K(double ms) async {
      computer = _Computer();
      await computer.start();
      await computer.finish(p99: {'2160 480/3': ms});
      await computer.start();
    }

    await with4K(8.2); // 720/3 took 7.9
    expect(computer.rife.speedTests.single.arguments['extent'], 'brief');
    await with4K(9);
    final again = computer.rife.speedTests.single;
    expect(again.arguments, isNot(contains('extent')));
    await computer.finish();
    expect(computer.test.sizes.last.levels['480/3']!.p99Ms, 6.7);
    await computer.start();
    expect(computer.rife.speedTests.single.arguments['extent'], 'brief');

    // One that finds the same again is believed
    await with4K(9);
    await computer.finish(p99: {'2160 480/3': 9});
    expect(computer.test.sizes.last.levels['480/3']!.p99Ms, 9);
    await computer.start();
    expect(computer.rife.speedTests.single.arguments['extent'], 'brief');
  });

  test('a preset whose level takes too long is ready and does not keep up', () async {
    await computer.start();
    await computer.finish(slowdown: 9);
    expect([for (final preset in Preset.values) computer.test.stateOf(preset).keepsUp], [false, false, false]);
    expect(computer.test.stateOf(Preset.smooth).readiness, Readiness.ready);
  });

  test('what waits for the test does not begin while nobody sees the program', () async {
    await computer.start();
    computer.test.run(rates: true);
    computer.test.rest();
    await pumpEventQueue();
    expect((computer.rife.speedTests.single.aborted, computer.rife.rated), (true, 0));
    computer.test.goOn();
    await pumpEventQueue();
    await computer.finish();
    expect((computer.rife.speedTests.length, computer.rife.rated), (2, 1));
  });
}
