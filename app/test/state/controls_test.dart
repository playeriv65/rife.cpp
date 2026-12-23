import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/act.dart';
import 'package:rife_panel/src/model/media.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/state/controls.dart';

import '../support/playback_bench.dart';

void main() {
  /// With a video that plays; [media] is what the player says of it.
  void bench(
    String name,
    void Function(FakeAsync time, PlaybackBench bench, Controls controls) test, {
    Media media = const Media(),
  }) => testWidgets(name, (_) async {
    FakeAsync().run((time) {
      final bench = PlaybackBench(time)
        ..happens('open')
        ..plays(media);
      test(time, bench, bench.playback.controls);
      bench.playback.dispose();
      time.flushTimers();
    });
  });

  const second = Duration(seconds: 1);

  bench('the bars go when the mouse rests, and stay while they are used', (time, bench, controls) {
    time.elapse(second * 3);
    expect(controls.shown, isFalse);
    controls.wake();
    time.elapse(second * 2);
    controls.wake();
    time.elapse(second * 2);
    expect(controls.shown, isTrue);
    controls.held = true;
    time.elapse(second * 9);
    expect(controls.shown, isTrue);
    controls.held = false;
    time.elapse(second * 3);
    expect(controls.shown, isFalse);
    controls.toggle(Panel.sound);
    time.elapse(second * 9);
    expect(controls.shown, isTrue);
    controls.toggle(Panel.subtitles);
    expect(controls.panel, Panel.subtitles);
    controls.toggle(Panel.subtitles);
    expect(controls.panel, isNull);
  });

  bench('a slider sends its latest value, one at a time', (time, bench, controls) {
    bench.player.commands.clear();
    for (final volume in [90, 80, 70, 60]) {
      controls.set(Setting.volume, volume);
    }
    time.flushMicrotasks();
    expect(bench.player.commands, [
      ['set_property', 'volume', 90],
      ['set_property', 'volume', 60],
    ]);
  });

  bench('a press on the bar goes to a key frame, a drag to the exact place', (time, bench, controls) {
    bench.player.commands.clear();
    controls.drag(second * 10);
    time.flushMicrotasks();
    controls
      ..drag(second * 11)
      ..drag(second * 12);
    time.flushMicrotasks();
    expect(controls.dragged, second * 12);
    expect(bench.player.commands, [
      ['seek', 10.0, 'absolute+keyframes'],
      ['seek', 11.0, 'absolute+exact'],
      ['seek', 12.0, 'absolute+exact'],
    ]);
    controls.drop();
    expect(controls.dragged, isNull);
  });

  bench('keys do what mpv does with them, and the others go to mpv', (time, bench, controls) {
    bench.player.commands.clear();
    controls
      ..key('SPACE')
      ..key('SPACE', again: true) // held: once is enough
      ..key('RIGHT')
      ..key('RIGHT', again: true)
      ..key('1');
    time.flushMicrotasks();
    expect(bench.player.commands, [
      ['cycle', 'pause'],
      ['seek', 5],
      ['seek', 5],
    ]);
    expect(bench.player.keys, ['1']);
  });

  bench('what a key did is shown for a moment', (time, bench, controls) {
    controls.key('m');
    time.flushMicrotasks();
    expect(controls.shows, Shows.volume);
    time.elapse(second * 2);
    expect(controls.shows, isNull);
    controls.key('TAB');
    time.flushMicrotasks();
    expect((controls.shows, bench.playback.smooth), (Shows.smooth, false));
  });

  bench('Escape closes one thing after the other', (time, bench, controls) {
    bench.playback.small = true;
    controls.toggle(Panel.keys);
    controls.key('ESC');
    expect((controls.panel, bench.playback.small), (null, true));
    controls.key('ESC');
    expect(bench.playback.small, isFalse);
    expect(bench.window.small, isNull);
    controls.key('ESC');
    time.flushMicrotasks();
    expect(bench.player.commands.last, ['set_property', 'fullscreen', false]);
  });

  bench('the menu goes before the panel, and one of them is open', (time, bench, controls) {
    controls.toggle(Panel.sound);
    controls.openMenu(const Offset(10, 20));
    expect((controls.panel, controls.menu), (null, const Offset(10, 20)));
    time.elapse(second * 9);
    expect(controls.shown, isTrue);
    controls.key('ESC');
    expect(controls.menu, isNull);
    controls.openMenu(Offset.zero);
    controls.key('SPACE');
    expect(controls.menu, isNull);
  });

  bench('the window stays on top after it was small, and not after the film', (time, bench, controls) {
    controls.key('T');
    expect(bench.window.onTop, isTrue);
    bench.playback.small = true;
    bench.window.onTop = false; // as the system leaves it
    bench.playback.small = false;
    expect(bench.window.onTop, isTrue);
    controls.key('q');
    time.flushMicrotasks();
    expect(bench.window.onTop, isFalse);
  });

  bench('subtitles stand above the bar while it shows', media: const Media(subtitles: [Track(id: 1, selected: true)]), (
    time,
    bench,
    controls,
  ) {
    controls.covered = 0.1;
    List<Object?> last() => bench.player.commands.lastWhere((command) => command[1] == 'sub-pos');
    expect(last().last, 90);
    time.elapse(second * 3);
    expect(last().last, 100);
    controls.set(Setting.subtitlePlace, 60);
    controls.wake();
    time.flushMicrotasks();
    expect(last().last, 60); // where the user wants them, high enough
    expect(controls.subtitlePlace, 60);
  });

  bench('after the end the video begins again', (time, bench, controls) {
    bench.happens('end');
    bench.player.commands.clear();
    controls.key('SPACE');
    time.flushMicrotasks();
    expect(bench.player.commands, [
      ['seek', 0.0, 'absolute+exact'],
      ['set_property', 'pause', false],
    ]);
  });

  bench('a screenshot says where it is', (time, bench, controls) {
    bench.player.answers['screenshot'] = {'filename': '/p/a 0:01.jpg'};
    controls.key('s');
    time.flushMicrotasks();
    expect((controls.shows, controls.saved), (Shows.saved, '/p/a 0:01.jpg'));
  });

  bench('volume beyond 100% is a choice that is kept', (time, bench, controls) {
    controls.boosts = true;
    time.flushMicrotasks();
    expect(bench.player.commands.last, ['set_property', 'volume-max', 150]);
    bench.plays(const Media(volume: 130, loudest: 150));
    controls.boosts = false;
    time.flushMicrotasks();
    expect(bench.player.commands.reversed.take(2), [
      ['set_property', 'volume-max', 100],
      ['set_property', 'volume', 100],
    ]);
  });

  group('the place of a video', () {
    const folder = Media(entries: [Entry('v1', current: true), Entry('v2')]);
    void left(FakeAsync time, PlaybackBench bench, Duration at) {
      bench.player.position.value = at;
      bench.player.commands.clear();
      bench.playback.step(1);
      time.flushMicrotasks();
    }

    bench('is kept when another one begins', media: folder, (time, bench, controls) {
      left(time, bench, second * 60);
      expect(bench.player.commands.map((command) => command.first), [
        'write-watch-later-config',
        'playlist-play-index',
        'set_property',
      ]);
      expect(bench.playback.recent.all.single, (
        address: 'v1',
        title: '',
        position: second * 60,
        duration: second * 600,
      ));
    });

    for (final (name, at) in [('the beginning', second * 4), ('the end', second * 597)]) {
      bench('is not kept near $name', media: folder, (time, bench, controls) {
        left(time, bench, at);
        expect(bench.player.commands.first, ['delete-watch-later-config']);
        expect(bench.playback.recent.all.single.position, Duration.zero);
      });
    }

    bench('is kept once for a file, however it is written', (time, bench, controls) {
      void add(String address) =>
          bench.playback.recent.add(address, title: address, position: second, duration: second * 60);
      ['/v/a.mkv', '/v/b.mkv', '/v/x/../a.mkv', 'file:///v/b.mkv', 'https://a.b/c?d'].forEach(add);
      expect(bench.playback.recent.all.map((seen) => seen.title), [
        'https://a.b/c?d',
        'file:///v/b.mkv',
        '/v/x/../a.mkv',
      ]);
      bench.playback.forget('/v/a.mkv');
      expect(bench.playback.recent.all, hasLength(2));
    });

    bench('is also kept while it plays, for a crash', (time, bench, controls) {
      bench.player.position.value = second * 40;
      for (var i = 0; i < 30; i++) {
        bench.happens('made');
      }
      time.flushMicrotasks();
      expect(bench.player.commands, contains(equals(['write-watch-later-config'])));
    });

    bench('is kept when the video is closed', (time, bench, controls) {
      bench.player.position.value = second * 40;
      controls.key('q');
      time.flushMicrotasks();
      expect(
        bench.player.commands.map((command) => command.first),
        containsAllInOrder(['write-watch-later-config', 'stop']),
      );
      expect(bench.playback.motion, Motion.nothing);
    });
  });

  bench('a subtitle file is added to the video that plays', (time, bench, controls) {
    bench.playback.open('/v/a.SRT');
    time.flushMicrotasks();
    expect(bench.player.commands.last, ['sub-add', '/v/a.SRT', 'select']);
    expect(bench.player.opened, hasLength(1));
  });
}
