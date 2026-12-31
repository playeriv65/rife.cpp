import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:test/test.dart';

import '../hook/build.dart' as hook;

void main() {
  for (final (os, sdk, file) in [
    (OS.android, null, 'README.md'),
    (OS.iOS, IOSSdk.iPhoneOS, 'LICENSE'),
    (OS.iOS, IOSSdk.iPhoneSimulator, 'pubspec.yaml'),
  ]) {
    test('the library that the app names is taken for its target: $os, $sdk', () async {
      Uri? taken;
      await testCodeBuildHook(
        mainMethod: hook.main,
        targetOS: os,
        targetArchitecture: Architecture.arm64,
        targetIOSSdk: sdk,
        userDefines: PackageUserDefines(
          workspacePubspec: PackageUserDefinesSource(
            defines: {'android_arm64': 'README.md', 'ios_arm64': 'LICENSE', 'ios_arm64_simulator': 'pubspec.yaml'},
            basePath: Directory.current.uri.resolve('pubspec.yaml'),
          ),
        ),
        check: (_, output) => taken = output.assets.code.single.file,
      );
      expect(taken, Directory.current.uri.resolve(file));
    });
  }

  test('an app also builds for a target without a library', () async {
    var assets = -1;
    await testCodeBuildHook(
      mainMethod: hook.main,
      targetOS: OS.android,
      targetArchitecture: Architecture.ia32,
      check: (_, output) => assets = output.assets.code.length,
    );
    expect(assets, 0);
  });
}
