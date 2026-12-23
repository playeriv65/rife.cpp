import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/desktop/halves.dart';

void main() {
  /// The line's left and right edge, top and bottom
  List<int>? line(Map<String, Object?> space) {
    final drawing = halvesDrawing(space, 'L', 'R')?.drawing;
    if (drawing == null) return null;
    final [x0, y0, x1, _, _, y1, ...] = [
      for (final n in RegExp(r'-?\d+').allMatches(drawing.split(r'\p1}')[1])) int.parse(n[0]!),
    ];
    return [x0, x1, y0, y1];
  }

  test('the line lies in the middle of the film, wherever that is in the window', () {
    expect(line({'w': 1920, 'h': 1080, 'ml': 0, 'mr': 0, 'mt': 0, 'mb': 0}), [959, 961, 0, 1080]);
    expect(line({'w': 1920, 'h': 1080, 'ml': 0, 'mr': 0, 'mt': 112, 'mb': 112}), [
      959,
      961,
      112,
      968,
    ]); // black above and below
    expect(line({'w': 1000, 'h': 800, 'ml': 100, 'mr': 300, 'mt': 0, 'mb': 0}), [399, 401, 0, 800]);
    expect(line({'w': 3840, 'h': 2160, 'ml': -200, 'mr': -200, 'mt': -50, 'mb': -50}), [
      1918,
      1922,
      0,
      2160,
    ]); // enlarged
    expect(line({}), isNull);
    expect(line({'w': 0, 'h': 0}), isNull);
  });

  test('the file of the right half may lie anywhere', () {
    final file = RegExp('movie=(.*?),scale').firstMatch(halfFrom(r"C:\it's [a], b\dis.mp4", 1024, 456))![1];
    expect(file, r"C\\:/it\\\'s \[a\]\, b/dis.mp4");
  });

  test('the right half has the size of the picture, which a small screen makes smaller than the film', () {
    expect(halfFrom('a', 1024, 456), allOf(contains('scale=512:456['), contains('overlay=x=512:')));
    expect(halfFrom('a', 1366, 609), allOf(contains('scale=684:609['), contains('overlay=x=682:')));
  });

  test('the names stand on both sides of it', () {
    final drawing = halvesDrawing({'w': 1920, 'h': 1080, 'ml': 0, 'mr': 0, 'mt': 0, 'mb': 0}, '补帧', '原片')!.drawing;
    expect(drawing, matches(r'\\an9\\pos\(9[0-5]\d,.*补帧\n'));
    expect(drawing, matches(r'\\an7\\pos\(9[6-9]\d,.*原片$'));
  });
}
