import 'dart:async';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../desktop/folders.dart';
import '../model/player_status.dart';

/// A film that another app gave to this one, or that was chosen: its address (`content://`) and its name.
typedef Given = ({String address, String? name});

/// What only the app's own part in Kotlin can ask of Android (android/app/src/main/kotlin/.../Phone.kt).
class Phone {
  static const _channel = MethodChannel('phone');

  /// Where Android keeps the programs and libraries of the app.
  final String libraries;
  final Folders folders;

  /// Held sideways, with the best refresh rate that it has.
  final Screen screen;
  Phone._(this.libraries, this.folders, this.screen) {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'handed':
          _handed.add(_given(call.arguments as Map<Object?, Object?>).address);
        case 'interrupted':
          _interruptions.add(null);
        case 'cancelled':
          _cancelled.add(null);
      }
    });
  }

  static Future<Phone> find() async {
    final {'libraries': libraries, 'program': program, 'files': files, 'cache': cache} = (await _channel
        .invokeMapMethod<String, String>('folders'))!;
    final [width as int, height as int, rate as double] = (await _channel.invokeListMethod<Object>('screen'))!;
    return Phone._(
      libraries,
      Folders(
        program: program,
        settings: p.join(files, 'settings'),
        cache: cache,
        pictures: p.join(cache, 'pictures'),
        // `rife` starts FFmpeg, whose libraries are beside it
        environment: {
          'LD_LIBRARY_PATH': libraries,
          'RIFE_MODELS': p.join(program, 'models'),
          'HOME': files,
          'XDG_DATA_HOME': files,
          'XDG_CACHE_HOME': cache,
          'TMPDIR': cache,
        },
      ),
      Screen(width: width, height: height, rate: rate),
    );
  }

  static Given _given(Map<Object?, Object?> film) =>
      (address: film['address']! as String, name: film['name'] as String?);

  /// The film that the app was opened with.
  Future<String?> get opened async => switch (await _channel.invokeMapMethod<Object?, Object?>('handed')) {
    final film? => _given(film).address,
    null => null,
  };

  /// Those that are handed over while it runs.
  Stream<String> get handed => _handed.stream;
  final _handed = StreamController<String>.broadcast();

  /// A call, another player, or headphones that were pulled out.
  Stream<void> get interruptions => _interruptions.stream;
  final _interruptions = StreamController<void>.broadcast();

  Future<List<XFile>> pick(List<String> types, {required bool multiple}) async => [
    for (final film in await _channel.invokeListMethod<Object?>('pick', {'types': types, 'multiple': multiple}) ?? [])
      if (_given(film! as Map<Object?, Object?>) case (:final address, :final name)) XFile(address, name: name),
  ];

  Future<String?> nameOf(String address) => _channel.invokeMethod('name', address);

  /// The path of the film at [address] for another program, or null if it is not on this phone or may not be read. Asks for the permission the first
  /// time.
  Future<String?> fileOf(String address) => _channel.invokeMethod('file', address);

  /// Tells the gallery about a new video; returns its address for other apps.
  Future<String?> publish(String path) => _channel.invokeMethod('publish', path);

  /// Shows a video in the app that the user has for it.
  Future<void> open(String address) => _channel.invokeMethod('open', address);

  /// Keeps the app at work when another one is open, with a notification that says how far it is; [rest] ends that.
  Future<void> work(String title, double fraction, {required String cancel}) =>
      _channel.invokeMethod('work', {'title': title, 'fraction': fraction, 'cancel': cancel});
  Future<void> rest() => _channel.invokeMethod('rest');

  /// "Cancel" in that notification.
  Stream<void> get cancelled => _cancelled.stream;
  final _cancelled = StreamController<void>.broadcast();

  /// While a film plays the screen stays on, and other players are asked to be quiet.
  Future<void> playing(bool on) => _channel.invokeMethod('playing', on);

  /// Of the phone's music, 0 to 1.
  Future<double> get volume async => (await _channel.invokeMethod<double>('volume'))!;
  Future<void> setVolume(double volume) => _channel.invokeMethod('setVolume', volume);

  /// Of this window, 0 to 1; null: that of the phone.
  Future<double?> get brightness => _channel.invokeMethod('brightness');
  Future<void> setBrightness(double? brightness) => _channel.invokeMethod('setBrightness', brightness);
}
