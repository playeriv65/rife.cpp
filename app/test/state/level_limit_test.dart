import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/level_limit.dart';

void main() {
  test('goes down at once and up only after a long quiet time, longer after every failure', () {
    final limit = LevelLimit(5);
    void play(int seconds, double lost) {
      for (var i = 0; i < seconds; i++) {
        limit.second(lost, limit.best);
      }
    }

    play(100, 0.02);
    expect(limit.best, 4);
    play(1, 0.4); // one bad second is no reason
    play(1, 0);
    expect(limit.best, 4);
    play(2, 0.4);
    expect(limit.best, 3);
    play(4, 0.4); // the first three say nothing yet
    expect(limit.best, 3);
    play(1, 0.4);
    expect(limit.best, 2);

    play(62, 0);
    expect(limit.best, 2);
    play(1, 0);
    expect(limit.best, 3);
    play(5, 0.4);
    expect(limit.best, 2);
    play(122, 0);
    expect(limit.best, 2);
    play(1, 0);
    expect(limit.best, 3);
    expect(limit.exhausted, isFalse);
  });

  test('says when the fastest level is too slow', () {
    final limit = LevelLimit(5)
      ..second(1, 0)
      ..second(1, 0);
    expect(limit.exhausted, isTrue);
  });

  test('begins fast where nobody knows the computer, and stops after a step that proves too much', () {
    final limit = LevelLimit.climbing(4);
    void play(int seconds, double lost) {
      for (var i = 0; i < seconds; i++) {
        limit.second(lost, limit.best);
      }
    }

    expect((limit.best, limit.climbing), (1, true));
    play(11, 0);
    expect(limit.best, 2);
    play(11, 0);
    expect((limit.best, limit.climbing), (3, false));
    play(5, 0.4);
    expect(limit.best, 2);
    play(60, 0);
    expect(limit.best, 2);
    expect(LevelLimit.climbing(1).best, 0); // a network with one level
  });
}
