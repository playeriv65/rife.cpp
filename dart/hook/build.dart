import 'dart:io';

import 'package:archive/archive.dart';
import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';
import 'package:rife_cpp/src/release.dart';

/// Bundles the library that the app's pubspec.yaml names for the target, or else the one of the release.
Future<void> main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  final code = input.config.code;
  final target = '${code.targetOS.name}_${code.targetArchitecture.name}';
  final given = input.userDefines.path(target);
  if (given != null) output.dependencies.add(given);
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: 'src/rife.g.dart',
      linkMode: DynamicLoadingBundled(),
      file: given ?? await _released(target, code.targetOS, input.outputDirectoryShared),
    ),
  );
});

Future<Uri> _released(String target, OS os, Uri folder) async {
  final archive = archives[target];
  if (archive == null) {
    throw BuildError(
      message:
          'rife.cpp $version has no library for $target. Name a file in pubspec.yaml:\n'
          'hooks:\n  user_defines:\n    rife_cpp:\n      $target: path/to/${os.dylibFileName('rife')}',
    );
  }
  final (name, hash, member) = archive;
  final library = File.fromUri(folder.resolve('$version/$target/${os.dylibFileName('rife')}'));
  if (library.existsSync()) return library.uri;

  final url = Uri.parse('https://github.com/playeriv65/rife.cpp/releases/download/v$version/$name');
  final bytes = await _download(url);
  final found = '${sha256.convert(bytes)}';
  if (found != hash) throw BuildError(message: '$url has the SHA-256 $found, not $hash');
  final files = name.endsWith('.zip')
      ? ZipDecoder().decodeBytes(bytes)
      : TarDecoder().decodeBytes(GZipDecoder().decodeBytes(bytes));
  library.parent.createSync(recursive: true);
  final part = File('${library.path}.part')
    ..writeAsBytesSync(files.firstWhere((f) => f.name.endsWith('/$member')).content);
  part.renameSync(library.path); // a build that breaks off leaves no half library
  return library.uri;
}

Future<List<int>> _download(Uri url) async {
  final client = HttpClient()..findProxy = HttpClient.findProxyFromEnvironment;
  try {
    final response = await (await client.getUrl(url)).close();
    if (response.statusCode != 200) throw InfraError(message: '$url: HTTP ${response.statusCode}');
    return await response.expand((chunk) => chunk).toList();
  } on IOException catch (e) {
    throw InfraError(message: '$url: $e');
  } finally {
    client.close();
  }
}
