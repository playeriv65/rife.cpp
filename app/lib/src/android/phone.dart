import 'dart:async';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../desktop/folders.dart';
import '../model/player_status.dart';
import '../ports/handheld.dart';

/// A film that another app gave to this one, or that was chosen: its address (`content://` or a link) and its name.
typedef Given = ({String address, String? name});

/// What only the app's own part in Kotlin can ask of Android (android/app/src/main/kotlin/.../Phone.kt).
class Phone implements Handheld {
  static const _channel = MethodChannel('phone');

  /// Where Android keeps the programs and libraries of the app.
  final String libraries;
  final Folders folders;

  /// Held sideways. The surface of the film asks it for 60 Hz (FilmView.kt).
  final Screen screen;

  /// Maker and model.
  final String model;
  Phone._(this.libraries, this.folders, this.screen, this.model) {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'handed':
          _handed.add(_given(call.arguments as Map<Object?, Object?>).address);
        case 'interrupted':
          _interruptions.add(null);
        case 'shrunk':
          _shrunk.add(null);
        case 'enlarged':
          _enlarged.add(null);
        case 'cancelled':
          _cancelled.add(null);
      }
    });
  }

  static Future<Phone> find() async {
    final {
      'libraries': libraries,
      'program': program,
      'files': files,
      'cache': cache,
      'pictures': pictures,
      'model': model,
    } = (await _channel.invokeMapMethod<String, String>(
      'folders',
    ))!;
    final [width as int, height as int] = (await _channel.invokeListMethod<Object>('screen'))!;
    return Phone._(
      libraries,
      Folders(
        program: program,
        settings: p.join(files, 'settings'),
        cache: cache,
        pictures: p.join(pictures, 'RIFE Kit'), // where an app may add pictures without a permission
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
      Screen(width: width, height: height, rate: 60),
      model,
    );
  }

  static Given _given(Map<Object?, Object?> film) =>
      (address: film['address']! as String, name: film['name'] as String?);

  /// A file with the certificate authorities that this phone trusts; written anew whenever the app starts.
  final Future<String> certificates = _channel.invokeMethod<String>('certificates').then((path) => path!);

  /// The film that the app was opened with.
  Future<String?> get opened async => switch (await _channel.invokeMapMethod<Object?, Object?>('handed')) {
    final film? => _given(film).address,
    null => null,
  };

  @override
  Stream<String> get handed => _handed.stream;
  final _handed = StreamController<String>.broadcast();

  @override
  Stream<void> get interruptions => _interruptions.stream;
  final _interruptions = StreamController<void>.broadcast();

  @override
  Stream<void> get enlarged => _enlarged.stream;
  final _enlarged = StreamController<void>.broadcast();

  Future<List<XFile>> pick(List<String> types, {required bool multiple}) async => [
    for (final film in await _channel.invokeListMethod<Object?>('pick', {'types': types, 'multiple': multiple}) ?? [])
      if (_given(film! as Map<Object?, Object?>) case (:final address, :final name)) XFile(address, name: name),
  ];

  Future<String?> nameOf(String address) => _channel.invokeMethod('name', address);

  /// Those of the films of other apps that this one may still read, now that it has started again.
  Future<List<String>> readable(List<String> addresses) async =>
      (await _channel.invokeListMethod<String>('readable', addresses))!;

  /// The path of the film at [address] for another program, or null if it is not on this phone or may not be read. Asks for the permission the first
  /// time.
  Future<String?> fileOf(String address) => _channel.invokeMethod('file', address);

  /// Tells the gallery about a new video; returns its address for other apps.
  Future<String?> publish(String path) => _channel.invokeMethod('publish', path);

  /// Shows a video or a page in the app that the user has for it.
  Future<void> open(String address) => _channel.invokeMethod('open', address);

  /// Keeps the app at work when another one is open, with a notification that says how far it is; [rest] ends that.
  Future<void> work(String title, double fraction, {required String cancel}) =>
      _channel.invokeMethod('work', {'title': title, 'fraction': fraction, 'cancel': cancel});
  Future<void> rest() => _channel.invokeMethod('rest');

  /// "Cancel" in that notification.
  Stream<void> get cancelled => _cancelled.stream;
  final _cancelled = StreamController<void>.broadcast();

  @override
  Stream<void> get shrunk => _shrunk.stream;
  final _shrunk = StreamController<void>.broadcast();

  @override
  Future<void> smallAtHome(bool on) => _channel.invokeMethod('smallAtHome', on);

  @override
  Future<void> playing(bool on) => _channel.invokeMethod('playing', on);

  @override
  Future<void> filmIs(int width, int height) => _channel.invokeMethod('film', [width, height]);

  @override
  Future<double> get volume async => (await _channel.invokeMethod<double>('volume'))!;
  @override
  Future<void> setVolume(double volume) => _channel.invokeMethod('setVolume', volume);

  @override
  Future<double?> get brightness => _channel.invokeMethod('brightness');
  @override
  Future<void> setBrightness(double? brightness) => _channel.invokeMethod('setBrightness', brightness);
}
