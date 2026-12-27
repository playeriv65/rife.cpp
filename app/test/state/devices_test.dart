import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/ports/rife.dart';
import 'package:rife_panel/src/ports/store.dart';
import 'package:rife_panel/src/state/devices.dart';
import 'package:rife_panel/src/state/models.dart';
import 'package:rife_panel/src/state/preferences.dart';

import '../support/contract.dart' as contract;
import '../support/memory_rife.dart';

/// The first GPU has matrix units that nobody has tried.
class _New extends MemoryRife {
  final RifeException? fault;
  final calls = <String>[];
  _New([this.fault]);

  @override
  Future<Json> run(
    String action,
    Map<String, Object> arguments, {
    bool replace = false,
    bool dryRun = false,
    void Function(RunProgress)? onProgress,
    void Function(List<String>)? onNotKept,
    void Function(Json fields)? onFields,
    Future<void>? abort,
  }) async {
    if (arguments['device'] == '0' && action == 'device.try') {
      calls.add(action);
      return fault == null ? const {} : throw fault!;
    }
    final result = await super.run(action, arguments, abort: abort);
    if (arguments['device'] != '0' || action != 'device.describe') return result;
    final tried = calls.contains('device.try');
    calls.add(action);
    return {
      ...result,
      'kernels': tried && fault == null ? 'matrix 16x16x16' : 'plain',
      if (!tried) 'untried': 'matrix 16x16x16',
    };
  }
}

class _Forgets implements Store {
  @override
  Future<Json> read() async => {};
  @override
  Future<void> write(Json values) async {}
}

Future<Devices> _devices(Rife rife) async {
  final preferences = await Preferences.load(_Forgets());
  final devices = Devices(rife, preferences, Models(rife, preferences, () {}));
  await pumpEventQueue();
  return devices;
}

void main() {
  const once = ['device.describe', 'device.try', 'device.describe'];

  test('untried matrix units get their picture before a film', () async {
    final rife = _New();
    expect((await _devices(rife)).all.first.kernels, 'matrix 16x16x16');
    expect(rife.calls, once);
  });

  test('a driver that crashes at them leaves the plain kernels', () async {
    final rife = _New(const RifeException('internal', 'exit status 139'));
    final devices = await _devices(rife);
    expect(devices.all.first.kernels, 'plain');
    expect(devices.failure, isNull);
    expect(rife.calls, once);
  });

  test('the test finds what a job would use: the processor in place of a GPU with wrong pictures', () async {
    final rife = MemoryRife()..devices.add(contract.processor);
    final devices = await _devices(rife);
    final [gpu, _, processor] = devices.all;
    expect((devices.used, devices.testOf(gpu)), (gpu, devices.speedTest));
    devices.speedTest.run(rates: true);
    await pumpEventQueue();
    expect(rife.speedTests.single.arguments, isNot(contains('device')));
    rife.speedTests.single.finishTest(onProcessor: true);
    await pumpEventQueue();
    expect((devices.speedTest.processor, devices.speedTest.gpu), (true, 'Ryzen 7'));
    expect((devices.used, devices.chosen, devices.testOf(processor)), (processor, processor, devices.speedTest));
    expect(devices.speedTest.rates, isNull);

    // The GPU can still be asked by its number, and has no results from the processor
    final ofGpu = devices.testOf(gpu);
    ofGpu.run();
    await pumpEventQueue();
    expect((ofGpu.processor, ofGpu.sizes.length), (false, 0));
    expect(rife.speedTests.last.arguments['device'], '0');
  });
}
