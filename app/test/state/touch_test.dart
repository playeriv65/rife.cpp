import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/media.dart';
import 'package:rife_panel/src/state/controls.dart';
import 'package:rife_panel/src/state/touch.dart';

import '../support/memory_handheld.dart';
import '../support/playback_bench.dart';

void main() {
  /// A film that plays, and fingers on it.
  void film(String what, void Function(PlaybackBench bench, Touch touch, MemoryHandheld handheld) body) =>
      test(what, () {
        fakeAsync((time) {
          final handheld = MemoryHandheld();
          final bench = PlaybackBench(time, handheld: handheld)..happens('open');
          bench.plays(const Media());
          bench.player.commands.clear();
          final touch = Touch(bench.playback.controls, handheld);
          body(bench, touch, handheld);
          touch.dispose();
          bench.playback.dispose();
          unawaited(handheld.close());
        });
      });

  film('a tap shows the controls and hides them', (bench, touch, _) {
    final controls = bench.playback.controls..sleep();
    touch.tap(0.5);
    expect(controls.shown, isTrue);
    touch.tap(0.5);
    expect(controls.shown, isFalse);
  });

  film('a tap closes an open panel first', (bench, touch, _) {
    final controls = bench.playback.controls..toggle(Panel.sound);
    touch.tap(0.5);
    expect(controls.panel, isNull);
  });

  film('double taps at a side add up, and so do the taps behind them', (bench, touch, _) {
    touch.doubleTap(0.9);
    touch.tap(0.9);
    expect(touch.skipped, 20);
    touch.doubleTap(0.1);
    expect(touch.skipped, -10);
    expect(bench.player.commands, [
      ['seek', 10, 'relative+exact'],
      ['seek', 10, 'relative+exact'],
      ['seek', -10, 'relative+exact'],
    ]);
    bench.time.elapse(const Duration(seconds: 1));
    expect(touch.skipped, 0);
  });

  film('a double tap in the middle pauses', (bench, touch, _) {
    touch.doubleTap(0.5);
    expect(bench.player.commands, [
      ['cycle', 'pause'],
    ]);
  });

  film('a finger on the right changes the volume, on the left the brightness', (bench, touch, handheld) {
    touch.startSwipe(0.8);
    bench.time.flushMicrotasks();
    touch
      ..swipe(0.25)
      ..swipe(0.5);
    expect(touch.swiped, (what: Swipe.volume, value: 1.0));
    expect(handheld.loud, 1);
    touch
      ..endSwipe()
      ..startSwipe(0.2);
    bench.time.flushMicrotasks();
    touch.swipe(-0.1);
    expect(handheld.bright, closeTo(0.4, 1e-9));
    touch.endSwipe();
    expect(touch.swiped, isNull);
  });

  film('a finger that left before the phone answered changes nothing', (bench, touch, _) {
    touch
      ..startSwipe(0.8)
      ..endSwipe();
    bench.time.flushMicrotasks();
    expect(touch.swiped, isNull);
  });

  film('a finger that goes sideways moves the place, and stays in the film', (bench, touch, _) {
    bench.player.position.value = const Duration(seconds: 60);
    touch
      ..startSlide()
      ..slide(0.5);
    expect(bench.playback.controls.dragged, const Duration(seconds: 105));
    touch.slide(-1);
    expect(bench.playback.controls.dragged, Duration.zero);
    touch.endSlide();
    expect(bench.playback.controls.dragged, isNull);
  });

  film('a finger that rests makes the film fast, and as it was before', (bench, touch, _) {
    bench.plays(const Media(speed: 1.25));
    bench.player.commands.clear();
    touch.hold();
    expect(touch.fast, isTrue);
    touch.release();
    expect(bench.player.commands, [
      ['set_property', 'speed', 2.0],
      ['set_property', 'speed', 1.25],
    ]);
    touch.release();
    expect(bench.player.commands, hasLength(2));
  });

  film('a film opens on the whole screen, and the phone knows that it plays', (bench, touch, handheld) {
    expect(handheld.played, [true]);
    bench
      ..happens('open')
      ..happens('found');
    expect(bench.player.commands, contains(equals(['set_property', 'fullscreen', true])));
    bench.happens('pause');
    expect(handheld.played, [true, false]);
  });

  film('a call or another app pauses it, the small window does not', (bench, touch, handheld) {
    const paused = ['set_property', 'pause', true];
    handheld.calls.add(null);
    bench.time.flushMicrotasks();
    expect(bench.player.commands, contains(equals(paused)));
    bench.player.commands.clear();
    bench.playback
      ..small = true
      ..hide();
    bench.time.flushMicrotasks();
    expect(bench.player.commands, isNot(contains(equals(paused))));
    handheld.larger.add(null);
    bench.time.flushMicrotasks();
    expect(bench.playback.small, isFalse);
    bench.playback.hide();
    bench.time.flushMicrotasks();
    expect(bench.player.commands, contains(equals(paused)));
  });

  film('a film that nobody sees has no network, so that another app can have the units of the phone', (
    bench,
    touch,
    handheld,
  ) {
    bench.plays(const Media());
    expect(bench.player.smoothed.last, isNotNull);
    bench.playback.hide();
    bench.time.flushMicrotasks();
    expect(bench.player.smoothed.last, isNull);
    bench.playback.show();
    bench.time.flushMicrotasks();
    expect(bench.player.smoothed.last, isNotNull);

    // Nor one whose small window is closed
    bench.playback
      ..small = true
      ..hide();
    bench.time.flushMicrotasks();
    expect(bench.player.smoothed.last, isNotNull);
    bench.player.commands.clear();
    handheld.larger.add(null);
    bench.time.flushMicrotasks();
    expect(bench.player.smoothed.last, isNull);
    expect(bench.player.commands, contains(equals(['set_property', 'pause', true])));
  });
}
