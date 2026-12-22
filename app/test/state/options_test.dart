import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/state/catalog.dart';
import 'package:rife_panel/src/state/options.dart';

import '../support/memory_rife.dart';

void main() {
  late Catalog catalog;
  setUp(() async {
    catalog = await Catalog.load(MemoryRife());
    await pumpEventQueue();
  });

  Options options(String action) => Options(catalog.actions[action]!, catalog);
  List<String> shown(Options options) => [for (final param in options.shown) param.name];

  test('the defaults come from the program', () {
    const network = {'model': '4.25.lite-exits', 'quality': 'auto', 'device': '0'};
    expect(options('video.interpolate').arguments, {'fps': '60', ...network});
    expect(options('video.slow_motion').arguments, {'slowdown': 2, 'sound': 'slow', ...network});
  });

  test('a size limit takes the place of the quality', () {
    final compress = options('video.compress');
    expect(compress.arguments, {'codec': 'h264', 'quality': 'medium'});
    compress['size_mb'] = 25;
    expect(compress.arguments, {'codec': 'h264', 'size_mb': 25});
    compress['size_mb'] = null;
    expect(compress.arguments, {'codec': 'h264', 'quality': 'medium'});
  });

  test('a list with one entry leaves nothing to choose', () {
    catalog.lists['device.list'] = const [ListItem('0', 'GPU')];
    expect(shown(options('video.interpolate')), ['fps', 'model', 'quality']);
  });

  test('without a GPU everything else still works', () async {
    catalog = await Catalog.load(MemoryRife()..failing.add('device.list'));
    await pumpEventQueue();
    expect(catalog.lists['device.list'], isEmpty);
    expect(shown(options('video.compress')), ['codec', 'quality', 'size_mb']);
  });

  test('a cut takes its range from the page', () {
    expect(shown(options('video.cut')), isEmpty);
  });
}
