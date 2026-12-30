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
    const network = {'model': 'rife-4.25-lite-enhanced', 'level': 'quality'};
    expect(options('video.interpolate').arguments, {'fps': '60', 'format': 'source', ...network});
    expect(options('video.slow_motion').arguments, {'slowdown': 2, 'sound': 'slow', 'format': 'source', ...network});
  });

  test('a list with one entry leaves nothing to choose', () {
    catalog.lists['device.list'] = const [ListItem('0', 'GPU')];
    expect(shown(options('video.interpolate')), ['fps', 'format', 'model', 'level']);
  });

  test('without a choice the first device is shown, and the program takes it itself', () {
    catalog.lists['device.list'] = const [ListItem('cpu', 'Processor'), ListItem('0', 'GPU')];
    final chosen = options('video.interpolate');
    expect((chosen['device'], chosen.arguments['device']), ('cpu', null));
    chosen['device'] = '0';
    expect(chosen.arguments['device'], '0');
  });

  test('without a GPU everything else can still be chosen', () async {
    catalog = await Catalog.load(MemoryRife()..failing.add('device.list'));
    await pumpEventQueue();
    expect(catalog.lists['device.list'], isEmpty);
    expect(shown(options('video.interpolate')), ['fps', 'format', 'model', 'level']);
  });
}
