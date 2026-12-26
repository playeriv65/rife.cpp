import '../model/device.dart';
import '../model/smoothing.dart';
import '../state/speed_test.dart';
import 'about.dart';
import 'labels.dart';

/// Three digits: `102`, `7.2`, `0.51`.
String rateNumber(double value) => shortNumber(value, digits: value >= 100 ? 0 : (value >= 10 ? 1 : 2));

/// What is known about a GPU, as Markdown for an issue. In English, whatever the language of the program.
String deviceReport(Device device, SpeedTest test) {
  final rates = test.rates?.json ?? const {};
  return [
    [
      '**${device.name}**',
      if (device.memoryGb case final memory?) '(${device.kind}, ${shortNumber(memory, digits: 1)} GB)',
    ].join(' '),
    '',
    '- RIFE Kit $version, model ${test.model ?? '-'}',
    if (device.browser case final browser?)
      '- $browser, WebGPU'
    else
      '- driver ${device.driver}, Vulkan ${device.vulkan}',
    '- kernels: ${device.kernels}',
    if (device.missing case final missing?) '- does not run: $missing',
    if (test.wrong case final wrong?) '- ${wrong.message}',
    if (test.failure case final failure?) '- the test failed: ${failure.message}',
    if (test.report?['forms'] case {'fp16': final num fp16, 'fp32': final num fp32})
      '- ${fp16.toStringAsFixed(2)} ms per new frame with 16-bit arithmetic, ${fp32.toStringAsFixed(2)} with 32 bits; the faster one is used',
    if (test.busy) '- the computer was busy while it was measured',
    '',
    '| feature | | value | use |',
    '|---|---|---|---|',
    for (final f in device.features)
      '| ${f.name} (${f.technical}) | ${f.present ? 'yes' : 'no'} | ${f.value} | ${f.use.code.replaceAll('_', ' ')} |',
    if (rates.isNotEmpty) ...[
      '',
      '| rate | |',
      '|---|---:|',
      for (final MapEntry(:key, :value) in rates.entries) '| $key | ${rateNumber((value! as num).toDouble())} |',
    ],
    for (final size in test.sizes) ...[
      '',
      '| ${size.lines}p | mean ms | P99 ms | new frames/s | 60 fps | 120 fps |',
      '|---|---:|---:|---:|---|---|',
      for (final MapEntry(key: level, value: speed) in size.byTime)
        '| $level | ${speed.meanMs.toStringAsFixed(1)} | ${speed.p99Ms.toStringAsFixed(1)} | ${speed.newFps.round()} '
            '| ${SpeedTest.keepsUp(speed) ? 'yes' : 'no'} | ${SpeedTest.keepsUp(speed, fps: 120) ? 'yes' : 'no'} |',
      '',
      for (final fps in [60, 120])
        '- $fps fps: ${[for (final preset in Preset.values) '${preset.name} ${size.of(preset, fps: fps)}'].join(', ')}',
    ],
    '',
  ].join('\n');
}
