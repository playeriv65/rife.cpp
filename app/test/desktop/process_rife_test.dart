// The adapter against a real process that follows docs/cli.md.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/desktop/process_rife.dart';
import 'package:rife_panel/src/ports/rife.dart';
import 'package:rife_panel/src/state/catalog.dart';

import '../support/programs.dart';

void main() {
  late ProcessRife rife;
  late Directory folder;
  setUpAll(() async => rife = ProcessRife(await fakeRife()));
  setUp(() => folder = Directory.systemTemp.createTempSync('panel'));
  tearDown(() => folder.deleteSync(recursive: true));

  String file(String name) => p.join(folder.path, name);
  Matcher failsWith(String code, [Object message = anything]) =>
      throwsA(isA<RifeException>().having((e) => e.code, 'code', code).having((e) => e.message, 'message', message));

  test('the actions and lists the panel needs', () async {
    final catalog = await Catalog.load(rife);
    expect(
      catalog.actions.keys,
      containsAll(['video.interpolate', 'video.slow_motion', 'video.probe', 'video.frames']),
    );
    while (catalog.lists.length < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(catalog.lists.keys, unorderedEquals(['device.list', 'model.list']));
  });

  test('a failure has its code and message', () async {
    await expectLater(
      rife.run('video.interpolate', {'input': file('no such = 文件.mp4')}),
      failsWith('input_missing', contains('no such = 文件.mp4')),
    );
    await expectLater(rife.run('video.interpolate', {'input': 'a.mp4', 'no': 1}), failsWith('bad_argument'));
  });

  test('a program that crashes or is not there', () async {
    await expectLater(
      rife.run('video.slow_motion', {'input': 'crash.mp4'}),
      failsWith('internal', 'Segmentation fault'),
    );
    await expectLater(ProcessRife(file('rife')).run('actions', const {}), failsWith('program_missing'));
    await expectLater(
      rife.frames('fail-input_unreadable.mp4', start: Duration.zero, fps: 24, width: 32, height: 18),
      emitsError(isA<RifeException>().having((e) => e.code, 'code', 'input_unreadable')),
    );
  });

  test('what is not kept is said before the work', () async {
    final input = file('transparent.mp4');
    File(input).createSync();
    final abort = Completer<void>();
    final heard = <Object>[];
    final run = rife.run(
      'video.interpolate',
      {'input': input},
      abort: abort.future,
      onNotKept: heard.add,
      onProgress: (p) {
        heard.add(p.fraction);
        if (!abort.isCompleted) abort.complete();
      },
    );
    await expectLater(run, failsWith('cancelled'));
    expect(heard.take(2), [
      ['alpha', '12 bit'],
      0.0,
    ]);
  });

  test('the progress has the fields of its action', () async {
    final heard = <Object?>[];
    final result = await rife.run('device.presets', {
      'extent': 'brief',
    }, onFields: (fields) => heard.add(fields['kernels']));
    expect((heard[2]! as Map)['720/3'], [14, 35]);
    expect((heard.last! as Map)['720/3'], [35, 35]);
    expect(result['sizes'], hasLength(1));
  });

  test('progress arrives while it runs, and cancelling leaves nothing behind', () async {
    final input = file('slow.mp4');
    File(input).createSync();
    final abort = Completer<void>();
    final progress = <RunProgress>[];
    final run = rife.run(
      'video.interpolate',
      {'input': input},
      abort: abort.future,
      onProgress: (p) {
        progress.add(p);
        if (p.remaining != null && !abort.isCompleted) abort.complete();
      },
    );
    await expectLater(run, failsWith('cancelled'));
    expect(progress.first, (fraction: 0.0, remaining: null));
    expect(progress.last.fraction, inExclusiveRange(0, 0.5));
    expect(folder.listSync().map((f) => p.basename(f.path)), ['slow.mp4']);
  });
}
