import 'dart:async';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../model/player_status.dart';
import '../ports/player.dart';
import 'folders.dart';
import 'mpv_host.dart';
import 'new_frames.dart';

typedef _Start = Pointer<Utf8> Function(Pointer<Pointer<Utf8>>, int, Pointer<NativeFunction<Void Function(Int)>>);

/// mpv in this process, through native/mpv_host.c: on Android and macOS no other program can draw into our window.
class MpvLibrary implements MpvHost {
  final Folders _folders;

  /// The file of mpv_host.c.
  final String library;

  /// The library with the network, for the filter.
  final String engine;

  /// See [RifeFilter.megahertz].
  final int? megahertz;

  /// What differs from our settings for the desktop, before everything else is set.
  final Map<String, String> settings;

  /// Whether mpv is told where its picture goes when it starts. On Android mpv_host.c does that whenever there is a surface.
  final bool drawsInPicture;
  @override
  final Screen? screen;
  final Future<String?> Function(String address)? _nameOf;

  /// The file with the certificate authorities that https is checked with; null where the system has them.
  final Future<String>? certificates;
  @override
  final String? secondProgram;
  MpvLibrary(
    this._folders, {
    required this.library,
    required this.engine,
    required this.settings,
    this.megahertz,
    this.drawsInPicture = false,
    this.certificates,
    this._nameOf,
    this.screen,
    this.secondProgram,
  });

  @override
  String address(String name) => p.join(_folders.cache, name);

  /// Everything that mpv is started with, in this order.
  Future<Map<String, String>> all(Map<String, String> options) async => {
    'config-dir': p.join(_folders.program, 'player', 'settings'),
    'include': p.join(_folders.program, 'player', 'settings', 'mpv.conf'),
    if (certificates case final file?) 'tls-ca-file': await file,
    ...settings,
    ...options,
  };

  @override
  Future<({Future<String> ended})> start(Map<String, String> options, int picture) async {
    final host = DynamicLibrary.open(library);
    final start = host
        .lookupFunction<
          Pointer<Utf8> Function(Pointer<Pointer<Utf8>>, Int, Pointer<NativeFunction<Void Function(Int)>>),
          _Start
        >('kit_mpv_start');
    final given = [
      for (final MapEntry(:key, :value) in (await all({
        ...options,
        if (drawsInPicture) 'wid': '$picture',
      })).entries) ...[key, value],
    ];
    final ended = Completer<String>();
    late final NativeCallable<Void Function(Int)> callback;
    callback = NativeCallable.listener((int _) {
      callback.close();
      ended.complete('');
    });
    final wrong = using((arena) {
      final strings = arena<Pointer<Utf8>>(given.length);
      for (final (i, text) in given.indexed) {
        strings[i] = text.toNativeUtf8(allocator: arena);
      }
      final wrong = start(strings, given.length, callback.nativeFunction);
      if (wrong == nullptr) return null;
      final text = wrong.toDartString();
      host.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('kit_free')(wrong);
      return text;
    });
    if (wrong != null) {
      callback.close();
      throw PlayerException('program_missing', wrong);
    }
    return (ended: ended.future);
  }

  @override
  NewFrames newFrames(String files) => RifeFilter(library: engine, cache: _folders.kernels, megahertz: megahertz);

  @override
  Future<String?> titleOf(String address) async =>
      address.startsWith('content://') ? await _nameOf?.call(address) : null;
}
