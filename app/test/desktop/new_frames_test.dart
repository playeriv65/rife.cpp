import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/desktop/new_frames.dart';
import 'package:rife_panel/src/model/player_status.dart';
import 'package:rife_panel/src/model/smoothing.dart';

/// Keeps what mpv was told, and answers with [metadata].
class _Mpv implements MpvCommands {
  final List<List<Object?>> commands = [];
  Object? metadata;

  @override
  Future<bool> command(List<Object?> command) async {
    commands.add(command);
    return true;
  }

  @override
  Future<Object?> property(String name) async => name == 'vf-metadata/rife' ? metadata : null;
}

void main() {
  const screen = Screen(width: 2560, height: 1440, rate: 100);
  const working = {
    'state': 'working',
    'fps': '59.940',
    'quality': 'high',
    'frame-mean-ms': '5.10',
    'frame-p95-ms': '6.25',
  };

  group('the filter in our mpv', () {
    late _Mpv mpv;
    late RifeFilter filter;
    setUp(() {
      mpv = _Mpv();
      filter = RifeFilter(library: '/p/rife.dll', cache: '/c');
    });

    test('gets what it needs when it starts, and nothing twice', () async {
      await filter.limit(mpv, Quality.high);
      expect(mpv.commands, isEmpty); // there is no filter yet
      expect(await filter.start(mpv, screen, model: '/m/a.gguf'), isTrue);
      expect(mpv.commands.single, [
        'set_property',
        'vf',
        [
          {
            'name': 'rife',
            'label': 'rife',
            'params': {
              'library': '/p/rife.dll',
              'model': '/m/a.gguf',
              'cache': '/c',
              'quality': 'high',
              'display': '100.0',
              'max-width': '2560',
              'max-height': '1440',
              'share': '0.95',
            },
          },
        ],
      ]);
    });

    test('changes while it runs', () async {
      await filter.start(mpv, screen, model: '/m/a.gguf');
      Future<List<Object?>> told(Future<void> Function() change) async {
        mpv.commands.clear();
        await change();
        return [for (final command in mpv.commands) command.sublist(2)];
      }

      expect(await told(() => filter.limit(mpv, Quality.fast)), [
        ['quality', 'fast'],
      ]);
      expect(await told(() => filter.limit(mpv, Quality.fast, gap: 0.4)), [
        ['gap', '0.4'],
      ]);
      expect(await told(() => filter.limit(mpv, null)), [
        ['enabled', 'no'],
        ['gap', '0.0'],
      ]);
      expect(await told(() => filter.limit(mpv, Quality.best)), [
        ['enabled', 'yes'],
        ['quality', 'best'],
      ]);
      expect(await told(() => filter.compare(mpv, RightHalf.film)), [
        ['compare', 'film'],
      ]);
      expect(await told(() => filter.compare(mpv, RightHalf.memc)), [
        ['compare', 'memc'],
      ]);
      expect(await told(() => filter.compare(mpv, null)), [
        ['compare', 'no'],
      ]);
      expect(await told(() => filter.speed(mpv, 1.5)), [
        ['speed', '1.5'],
      ]);
      // Another screen of the same size needs no new network
      expect(
        await told(() => filter.start(mpv, const Screen(width: 2560, height: 1440, rate: 60), model: '/m/a.gguf')),
        [
          ['display', '60.0'],
        ],
      );
      await told(() => filter.start(mpv, const Screen(width: 1920, height: 1080, rate: 60), model: '/m/a.gguf'));
      expect(mpv.commands.first.take(2), ['set_property', 'vf']);
    });

    test('keeps the speed when it is made again', () async {
      await filter.speed(mpv, 2);
      expect(mpv.commands, isEmpty);
      await filter.start(mpv, screen, model: '/m/a.gguf');
      expect(mpv.commands.last, ['vf-command', 'rife', 'speed', '2.0']);
    });

    test('says how it does', () async {
      for (final (metadata, expected) in [
        (null, (enough: false, error: null, quality: null)),
        ({'state': 'waiting'}, (enough: false, error: null, quality: null)),
        ({'state': 'opening'}, (enough: false, error: null, quality: null)),
        (working, (enough: false, error: null, quality: Quality.high)),
        ({...working, 'state': 'enough'}, (enough: true, error: null, quality: null)),
        ({...working, 'state': 'off'}, (enough: false, error: null, quality: null)),
        (
          {...working, 'state': 'failed', 'error': 'the "GPU" is gone'},
          (enough: false, error: 'the "GPU" is gone', quality: null),
        ),
      ]) {
        mpv.metadata = metadata;
        final said = await filter.read(mpv);
        expect(
          (enough: said.enough, error: said.error, quality: said.smoothing?.quality),
          expected,
          reason: '$metadata',
        );
      }
      mpv.metadata = working;
      final smoothing = (await filter.read(mpv)).smoothing!;
      expect((smoothing.meanMs, smoothing.p95Ms, smoothing.leftOut), (5.1, 6.25, 0));
    });

    test('says how many frames there should be, as mpv counts only those that differ from the one before', () async {
      mpv.metadata = working;
      expect((await filter.read(mpv)).fps, 59.94);
      mpv.metadata = {...working, 'state': 'enough'};
      expect((await filter.read(mpv)).fps, isNull);
    });

    test('counts the frames that were left out in the last two seconds', () async {
      final counted = <int>[];
      for (final total in [10, 10, 14, 20, 20, 20]) {
        mpv.metadata = {...working, 'left-out': '$total'};
        counted.add((await filter.read(mpv)).smoothing!.leftOut);
      }
      expect(counted, [0, 0, 4, 10, 6, 0]);
    });
  });

  test('the script for VapourSynth says it in a file', () async {
    final folder = Directory.systemTemp.createTempSync();
    addTearDown(() => folder.deleteSync(recursive: true));
    final filter = VapourSynthFilter('${folder.path}/x');
    for (final (text, enough, error) in [
      (null, false, null),
      ('{"new_frames": false}', true, null),
      (r'{"new_frames": false, "error": "the \"GPU\" is gone"}', false, 'the "GPU" is gone'),
    ]) {
      if (text != null) File('${folder.path}/x.json').writeAsStringSync(text);
      final said = await filter.read(_Mpv());
      expect((said.enough, said.error), (enough, error));
    }
    final limit = File('${folder.path}/x.limit');
    await filter.compare(_Mpv(), RightHalf.film);
    expect(limit.readAsStringSync(), 'best 0.0 film');
    await filter.limit(_Mpv(), Quality.high, gap: 0.4);
    expect(limit.readAsStringSync(), 'high 0.4 film');
    await filter.compare(_Mpv(), null);
    expect(limit.readAsStringSync(), 'high 0.4');
  });
}
