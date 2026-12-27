import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/desktop/folders.dart';

void main() {
  test('the player keeps compiled kernels where the program `rife` does', () {
    final cache = Platform.isWindows ? 'LOCALAPPDATA' : 'XDG_CACHE_HOME';
    String kernels(String cache, [Map<String, String> environment = const {}]) =>
        Folders(program: 'p', settings: 's', cache: cache, environment: environment).kernels;
    // Beside the program everything goes into its own folder, else into that of the system
    expect(kernels(p.join('user', 'cache'), {cache: p.join('user', 'cache')}), p.join('user', 'cache', 'rife.cpp'));
    expect(kernels(p.join('system', 'rife-kit')), p.join('system', 'rife.cpp'));
  });

  test('on a Mac everything has the place that Apple gives it', () {
    final folders = Folders.mac('/Users/a', '/Applications/RIFE Kit.app/Contents');
    expect(folders.settings, '/Users/a/Library/Application Support/RIFE Kit');
    expect(folders.cache, '/Users/a/Library/Caches/RIFE Kit');
    expect(folders.tool('rife', 'tools'), '/Applications/RIFE Kit.app/Contents/Resources/tools/rife');
    // Where `rife` looks, which asks XDG_CACHE_HOME first
    expect(folders.kernels, '${folders.environment['XDG_CACHE_HOME']}/rife.cpp');
  }, skip: Platform.isWindows);
}
