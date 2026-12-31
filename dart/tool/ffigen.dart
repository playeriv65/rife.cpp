// Writes lib/src/rife.g.dart from include/rife.h: dart run tool/ffigen.dart. It needs libclang.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ffigen/ffigen.dart';

/// Changes with the interface, not with its comments; the test compares it.
String headerStamp(String header) {
  final code = header.replaceAll(RegExp('//.*'), '').replaceAll(RegExp(r'\s+'), ' ');
  return 'Interface ${sha256.convert(utf8.encode(code)).toString().substring(0, 16)}';
}

/// wrong_picture to wrongPicture
String _camel(String name) => name.toLowerCase().replaceAllMapped(RegExp('_(.)'), (m) => m[1]!.toUpperCase());

String _public(String name) => name[0].toUpperCase() + _camel(name.substring(1));

Future<void> main() async {
  final header = Platform.script.resolve('../../include/rife.h');
  await FfiGenerator(
    // ffigen takes it for the `long` of the computer that runs it, which has 32 bits on Windows
    importType: (d) => d.originalName == 'ptrdiff_t'
        ? ImportedType(const LibraryImport('ffi', 'dart:ffi'), 'IntPtr', 'int', 'ptrdiff_t')
        : null,
    input: Input(entryPoints: [header], include: (h) => h.path == header.path),
    visitors: [
      Visitor(
        func: (f) => f
          ..isIncluded = f.originalName.startsWith('rife_')
          ..exposeSymbolAddress = f.originalName == 'rife_close',
        struct: (s) => s.isIncluded = s.originalName.startsWith('rife'),
        macroConstant: (m) => m.isIncluded = m.originalName.startsWith('RIFE_'),
        enumClass: (e) => e
          ..isIncluded = true
          ..name = _public(e.originalName)
          ..silenceWarning = true, // they are int with every compiler that builds the library
        enumConstant: (c) => c.name = _camel(c.originalName.replaceFirst('RIFE_', '')),
      ),
    ],
    output: Output(
      dart: DartOutput(path: Platform.script.resolve('../lib/src/rife.g.dart')),
      commentType: const CommentType(CommentStyle.any, CommentLength.full),
      preamble:
          '''
// Generated from include/rife.h by tool/ffigen.dart. Do not edit. ${headerStamp(File.fromUri(header).readAsStringSync())}
// ignore_for_file: type=lint, unused_element, unused_field, public_member_api_docs, comment_references''',
    ),
  ).generate();
}
