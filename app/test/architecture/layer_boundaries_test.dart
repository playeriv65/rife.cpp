// Keeps the direction of the layers: ui -> state -> ports -> model, with the platform behind the ports. Only main.dart and what it starts put
// them together, so another platform brings its own adapters and nothing else.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// What the files of a folder under lib/src/ may import from the other folders and from packages that reach outside.
const _allowed = {
  'model': <String>{},
  'ports': {'model'},
  'state': {'model', 'ports'},
  'ui': {'model', 'ports', 'state', 'flutter widgets', 'desktop_drop'},
  'desktop': {'model', 'ports', 'dart:io', 'file_selector'},
  'android': {'model', 'ports', 'desktop', 'dart:io'},
  'web': {'model', 'ports', 'browser', 'file_selector'},
};

final _import = RegExp(r'''^(?:import|export)\s+['"]([^'"]+)['"]''');

/// The name in [_allowed] for what [uri] in [file] imports; null for what every layer may use.
String? _layer(String file, String uri) {
  if (uri == 'dart:io') return uri;
  if (RegExp(r'^dart:(js_interop|ui_web)|^package:web/').hasMatch(uri)) return 'browser';
  if (RegExp(r'^package:flutter/(material|widgets|cupertino)').hasMatch(uri)) return 'flutter widgets';
  if (RegExp(r'^package:(desktop_drop|file_selector)/').firstMatch(uri) case final match?) return match[1];
  if (uri.contains(':')) return null;
  final parts = p.posix.split(p.posix.normalize(p.posix.join(p.posix.dirname(file), uri)));
  return parts.first == 'src' ? parts[1] : null;
}

void main() {
  test('layers only depend inwards', () {
    final violations = <String>[];
    for (final entity in Directory('lib/src').listSync(recursive: true).whereType<File>()) {
      final file = p.posix.joinAll(p.split(p.relative(entity.path, from: 'lib')));
      final layer = p.posix.split(file)[1];
      for (final line in entity.readAsLinesSync()) {
        if (_import.firstMatch(line) case final match?) {
          final target = _layer(file, match[1]!);
          if (target != null && target != layer && !_allowed[layer]!.contains(target)) {
            violations.add('$file imports ${match[1]}');
          }
        }
      }
    }
    expect(violations, isEmpty);
  });

  test('the page about the device can become a web page', () {
    // With the widgets and the port Rife alone, whatever its files import in turn
    final seen = <String>{}, outside = <String>{};
    void follow(String file) {
      if (!seen.add(file)) return;
      for (final line in File(p.join('lib', file)).readAsLinesSync()) {
        final uri = _import.firstMatch(line)?[1];
        if (uri == null) continue;
        final layer = _layer(file, uri);
        if (const {'desktop', 'android', 'web'}.contains(layer) ||
            layer != null && !layer.startsWith('flutter') && uri.contains(':')) {
          outside.add('$file imports $uri');
        }
        if (uri == 'dart:ffi') outside.add('$file imports $uri');
        if (!uri.contains(':') && uri.startsWith(RegExp(r'\.|\w'))) {
          final next = p.posix.normalize(p.posix.join(p.posix.dirname(file), uri));
          if (next.startsWith('src/')) follow(next);
        }
      }
    }

    follow('src/ui/device_page.dart');
    expect(seen, contains('src/state/speed_test.dart'));
    expect(outside, isEmpty);
  });
}
