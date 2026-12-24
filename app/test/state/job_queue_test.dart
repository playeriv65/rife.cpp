import 'package:cross_file/cross_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/state/job_queue.dart';

import '../support/memory_rife.dart';

void main() {
  late MemoryRife rife;
  late JobQueue queue;
  setUp(() => queue = JobQueue(rife = MemoryRife()));

  Job job(String name) => Job(const RifeAction('video.interpolate', []), XFile('/v/$name.mp4'), const {'fps': '60'});

  test('jobs run one after the other', () async {
    final (a, b) = (job('a'), job('b'));
    queue
      ..add(a)
      ..add(b);
    expect(rife.runs.single.arguments, {'input': '/v/a.mp4', 'fps': '60'});
    expect(b.state, isA<Waiting>());

    rife.runs.single.onProgress!((fraction: 0.5, remaining: const Duration(seconds: 3)));
    expect((a.state as Running).progress!.fraction, 0.5);
    rife.runs.single.finish('/v/a_60fps.mp4');
    await pumpEventQueue();
    expect((a.state as Done).output.path, '/v/a_60fps.mp4');
    expect(rife.runs.last.arguments['input'], '/v/b.mp4');
  });

  test('what a result will not have is known while it runs and after', () async {
    final a = job('a');
    queue.add(a);
    expect(a.notKept, isEmpty);
    rife.runs.single.onNotKept!(['alpha']);
    expect(a.notKept, ['alpha']);
    rife.runs.single.finish('/v/a_60fps.mp4');
    await pumpEventQueue();
    expect(a.state, isA<Done>());
    expect(a.notKept, ['alpha']);
  });

  test('a failure keeps its reason and the next job starts', () async {
    final (a, b) = (job('a'), job('b'));
    queue
      ..add(a)
      ..add(b);
    rife.runs.single.fail('disk_full');
    await pumpEventQueue();
    expect((a.state as Failed).error.code, 'disk_full');
    expect(b.state, isA<Running>());
  });

  test('removing a running job cancels it, a waiting one never starts', () async {
    final (a, b, c) = (job('a'), job('b'), job('c'));
    [a, b, c].forEach(queue.add);
    queue
      ..remove(b)
      ..remove(a);
    await pumpEventQueue();
    expect(rife.runs.first.aborted, isTrue);
    expect(queue.jobs, [c]);
    expect(rife.runs.last.arguments['input'], '/v/c.mp4');
  });

  test('an existing result is replaced only when asked', () async {
    final a = job('a');
    queue.add(a);
    expect(rife.runs.single.replace, isFalse);
    rife.runs.single.fail('output_exists');
    await pumpEventQueue();
    queue.replace(a);
    expect(rife.runs.last.replace, isTrue);
    expect(queue.jobs, hasLength(1));
  });

  test('closing the window cancels everything', () async {
    [job('a'), job('b')].forEach(queue.add);
    await queue.cancelAll();
    expect(rife.runs.single.aborted, isTrue);
    expect(queue.jobs, isEmpty);
  });
}
