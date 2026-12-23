import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/quality_limit.dart';
import 'package:rife_panel/src/model/smoothing.dart';

void main() {
  test('goes down at once and up only after a long quiet time, longer after every failure', () {
    final limit = QualityLimit();
    void play(int seconds, double lost) {
      for (var i = 0; i < seconds; i++) {
        limit.second(lost, limit.best);
      }
    }

    play(100, 0.02);
    expect(limit.best, Quality.best);
    play(1, 0.4); // one bad second is no reason
    play(1, 0);
    expect(limit.best, Quality.best);
    play(2, 0.4);
    expect(limit.best, Quality.high);
    play(4, 0.4); // the first three say nothing yet
    expect(limit.best, Quality.high);
    play(1, 0.4);
    expect(limit.best, Quality.balanced);

    play(62, 0);
    expect(limit.best, Quality.balanced);
    play(1, 0);
    expect(limit.best, Quality.high);
    play(5, 0.4);
    expect(limit.best, Quality.balanced);
    play(122, 0);
    expect(limit.best, Quality.balanced);
    play(1, 0);
    expect(limit.best, Quality.high);
    expect(limit.exhausted, isFalse);
  });

  test('says when the fastest quality is too slow', () {
    final limit = QualityLimit()
      ..second(1, Quality.fastest)
      ..second(1, Quality.fastest);
    expect(limit.exhausted, isTrue);

    // Of a size that has no faster one than the third
    final fewer = QualityLimit();
    for (var i = 0; i < 10; i++) {
      fewer.second(1, Quality.balanced);
    }
    expect((fewer.best, fewer.exhausted), (Quality.fast, true));
  });
}
