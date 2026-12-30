import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:test/test.dart';

import '../hook/build.dart' as hook;

void main() {
  test('the library that the app names is taken for its target', () async {
    Uri? taken;
    await testCodeBuildHook(
      mainMethod: hook.main,
      targetOS: OS.android,
      targetArchitecture: Architecture.arm64,
      userDefines: PackageUserDefines(
        workspacePubspec: PackageUserDefinesSource(
          defines: {'android_arm64': 'README.md', 'linux_x64': 'LICENSE'},
          basePath: Directory.current.uri.resolve('pubspec.yaml'),
        ),
      ),
      check: (_, output) => taken = output.assets.code.single.file,
    );
    expect(taken, Directory.current.uri.resolve('README.md'));
  });
}
