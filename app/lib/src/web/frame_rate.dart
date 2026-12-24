/// How many frames per second a film has, from the times of some that followed each other, in seconds; 0 while that is not clear.
double frameRate(List<double> times) {
  final gaps = [for (var i = 1; i < times.length; i++) times[i] - times[i - 1]]..removeWhere((gap) => gap <= 0);
  if (gaps.length < 8) return 0;
  final usual = ([...gaps]..sort())[gaps.length ~/ 2];
  // Where one was left out the gap is that of two. A film that stood still or jumped has others
  final whole = gaps.where((gap) => gap < 3.5 * usual);
  final frames = whole.fold(0, (sum, gap) => sum + (gap / usual).round());
  final rate = frames / whole.reduce((a, b) => a + b);
  const known = [24000 / 1001, 24.0, 25.0, 30000 / 1001, 30.0, 48.0, 50.0, 60000 / 1001, 60.0, 120.0];
  final near = known.reduce((a, b) => (a - rate).abs() < (b - rate).abs() ? a : b);
  return (near / rate - 1).abs() < 0.004 ? near : rate;
}
