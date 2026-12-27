import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/android/phone.dart';
import 'package:rife_panel/src/android/phone_rife.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/ports/rife.dart';

/// Answers when the test says so.
class _Rife implements Rife {
  final asked = <(String, Map<String, Object>)>[];
  final answer = Completer<Json>();
  void Function(RunProgress)? progress;
  bool aborted = false;

  @override
  Future<Json> run(action, arguments, {replace = false, dryRun = false, onProgress, onNotKept, onFields, abort}) {
    asked.add((action, arguments));
    progress = onProgress;
    abort?.then((_) {
      aborted = true;
      answer.completeError(const RifeException('cancelled', ''));
    });
    return answer.future;
  }

  @override
  Stream<Uint8List> frames(input, {required start, required fps, required width, required height}) =>
      const Stream.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('phone');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late _Rife inner;
  late PhoneRife rife;
  setUp(() async {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'folders' => {
          'libraries': '/lib',
          'program': '/program',
          'files': '/files',
          'cache': '/cache',
          'pictures': '/pictures',
          'model': 'OnePlus X, Android 16',
        },
        'screen' => [2772, 1272],
        'certificates' => '/certificates.pem',
        'file' => call.arguments == 'content://films/1' ? '/films/one.mp4' : null,
        _ => null,
      };
    });
    rife = PhoneRife(inner = _Rife(), await Phone.find());
    calls.clear();
  });

  List<String> called() => [for (final call in calls) call.method];

  test('a film gets its path, the app stays awake for it, and the gallery hears of the result', () async {
    final fractions = <double>[];
    final result = rife.run('video.slow_motion', {
      'input': 'content://films/1',
    }, onProgress: (progress) => fractions.add(progress.fraction));
    await pumpEventQueue();
    expect(inner.asked.single.$2['input'], '/films/one.mp4');
    inner.progress!((fraction: 0.5, remaining: null));
    inner.answer.complete({'output': '/films/one-60fps.mp4'});
    await result;
    expect(fractions, [0.5]);
    expect(called(), ['file', 'work', 'work', 'publish', 'rest']);
    expect(calls[2].arguments, containsPair('title', 'one.mp4'));
    expect(calls[3].arguments, '/films/one-60fps.mp4');
  });

  test('"cancel" in the notification ends the work', () async {
    final result = rife.run('video.interpolate', {'input': 'content://films/1'});
    final ended = expectLater(result, throwsA(isA<RifeException>().having((e) => e.code, 'code', 'cancelled')));
    await pumpEventQueue();
    await messenger.handlePlatformMessage(
      'phone',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('cancelled')),
      (_) {},
    );
    await ended;
    expect(inner.aborted, isTrue);
    expect(called().last, 'rest');
  });

  test('a film that is not on the phone is refused', () async {
    await expectLater(
      rife.run('video.probe', {'input': 'content://cloud/2'}),
      throwsA(isA<RifeException>().having((e) => e.code, 'code', 'input_unreadable')),
    );
    expect(inner.asked, isEmpty);
  });

  test('the speed test runs at the clock of the player', () async {
    inner.answer.complete({});
    await rife.run('device.presets', {'device': '0'});
    expect(inner.asked.single.$2, {'device': '0', 'gpu_mhz': 700});
    expect(called(), isEmpty);
  });
}
