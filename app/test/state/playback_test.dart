import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/ports/app_window.dart';

import '../support/memory_handheld.dart';
import '../support/playback_bench.dart';

/// What the line about the frame rate says after an event (column) in a state (row); - where it cannot come.
///
/// open: another video is opened. found: its pictures are known. made, late: new frames are made, and all or too few of them
/// reach the screen. enough: it has enough frames. sound: it has no pictures. lost: the plugin says nothing for a moment. wait:
/// four minutes pass. fails: the filter stops. ended: mpv is gone.
const _transitions = '''
state     | open    found     made   late   enough sound     lost      jump      pause     end       switch    wait      fails  ended
nothing   | opening -         -      -      -      -         -         -         -         -         nothing   nothing   -      -
opening   | opening preparing smooth slow   enough noPicture -         -         opening   -         opening   nothing   -      nothing
noPicture | opening -         -      -      -      noPicture -         noPicture noPicture noPicture noPicture noPicture -      nothing
preparing | opening preparing smooth slow   enough -         preparing preparing preparing off       off       failed    failed nothing
smooth    | opening -         smooth slow   enough -         smooth    smooth    smooth    smooth    off       smooth    failed nothing
slow      | opening -         smooth slow   enough -         smooth    smooth    smooth    smooth    off       slow      failed nothing
enough    | opening -         smooth slow   enough -         -         enough    enough    enough    off       enough    failed nothing
off       | opening off       off    off    off    -         off       off       off       off       preparing off       -      nothing
failed    | opening failed    -      -      -      -         failed    failed    failed    failed    off       failed    failed nothing
''';

/// The events that lead to a state.
const _ways = {
  'nothing': <String>[],
  'opening': ['open'],
  'noPicture': ['open', 'sound'],
  'preparing': ['open', 'found'],
  'smooth': ['open', 'found', 'made'],
  'slow': ['open', 'found', 'late'],
  'enough': ['open', 'enough'],
  'off': ['open', 'found', 'switch'],
  'failed': ['open', 'found', 'fails'],
};

void main() {
  final [head, ...rows] = [
    for (final line in _transitions.trim().split('\n')) line.replaceAll('|', ' ').trim().split(RegExp(r'\s+')),
  ];
  for (final [state, ...results] in rows) {
    test('what can happen when the state is $state', () {
      final wrong = <String>[];
      for (final (i, expected) in results.indexed) {
        if (expected == '-') continue;
        fakeAsync((time) {
          final bench = PlaybackBench(time);
          [..._ways[state]!, head[i + 1]].forEach(bench.happens);
          final now = bench.playback.motion.name;
          if (now != expected) wrong.add('${head[i + 1]}: $now instead of $expected');
          bench.playback.dispose();
        });
      }
      expect(wrong, isEmpty);
    });
  }

  void bench(String name, void Function(PlaybackBench bench) run) => test(name, () {
    fakeAsync((time) {
      final bench = PlaybackBench(time);
      run(bench);
      bench.playback.dispose();
    });
  });

  bench('a state that waits ends also when it began with a pause', (bench) {
    ['open', 'found', 'pause', 'wait'].forEach(bench.happens);
    expect(bench.playback.motion, Motion.preparing);
    ['found', 'wait'].forEach(bench.happens);
    expect(bench.playback.motion, Motion.failed);
    expect(bench.player.smoothed.last, isNull);
    // The next video, and the switch, try again
    ['open', 'found'].forEach(bench.happens);
    expect(bench.playback.motion, Motion.preparing);
    expect(bench.player.smoothed.last, isNotNull);
  });

  bench('a plugin that stays silent is not taken for one that works', (bench) {
    ['open', 'found', 'made', ...List.filled(10, 'lost')].forEach(bench.happens);
    expect(bench.playback.motion, Motion.preparing);
  });

  bench('seconds of a jump, a pause or a drag say nothing about the level', (bench) {
    ['open', 'found'].forEach(bench.happens);
    for (final other in ['jump', 'pause']) {
      for (var i = 0; i < 20; i++) {
        ['late', other].forEach(bench.happens);
      }
    }
    bench.window.dragged.add(Drag.move);
    List.filled(20, 'late').forEach(bench.happens);
    bench.window.dragged.add(Drag.none);
    expect(bench.player.limits.toSet(), {'max-480/3'});
  });

  bench('the full screen of the system is that of the film', (bench) {
    ['open', 'found'].forEach(bench.happens);
    bench.window.turned.add(true);
    expect(bench.player.commands.last, ['set_property', 'fullscreen', true]);
    final before = bench.player.commands.length;
    bench.window.turned.add(false); // mpv has not said yes yet, so there is nothing to change
    expect(bench.player.commands, hasLength(before));
  });

  test('a phone hears how large a film is as it is seen', () {
    fakeAsync((time) {
      final phone = MemoryHandheld();
      final bench = PlaybackBench(time, handheld: phone);
      ['open', 'sound'].forEach(bench.happens);
      expect(phone.sizes, isEmpty);
      ['open', 'found', 'jump', 'open', 'made'].forEach(bench.happens);
      expect(phone.sizes, [(1920, 1080)]);
      bench.player.status!.add(const PlayerStatus(address: 'v3', width: 1920, height: 1080, turned: true));
      time.flushMicrotasks();
      expect(phone.sizes.last, (1080, 1920));
    });
  });

  group('the speed test', () {
    bench('runs once, on the start page', (bench) {
      bench.happens('wait');
      expect(bench.rife.speedTests, hasLength(1));
      bench.happens('open');
      expect(bench.rife.speedTests.single.aborted, isTrue);
      for (final event in ['found', 'pause', 'wait', 'end', 'wait', 'ended', 'wait']) {
        bench.happens(event);
      }
      expect(bench.rife.speedTests, hasLength(1));
    });

    bench('does not run when the program starts with a video', (bench) {
      for (final event in ['open', 'found', 'pause', 'wait', 'ended', 'wait']) {
        bench.happens(event);
      }
      expect(bench.rife.speedTests, isEmpty);
    });
  });
}
