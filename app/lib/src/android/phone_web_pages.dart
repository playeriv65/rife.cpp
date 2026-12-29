import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../model/web_page.dart';
import '../model/web_site.dart';
import '../ports/web_pages.dart';

/// On Android's WebView: android/app/src/main/kotlin/.../WebPages.kt.
class PhoneWebPages implements WebPages {
  static const _channel = MethodChannel('web_page');
  final _asked = StreamController<String>.broadcast(), _pressed = StreamController<String>.broadcast();
  final _states = StreamController<(int, WebPageState?)>.broadcast();
  final _icons = StreamController<(int, Uint8List)>.broadcast();
  final _files = StreamController<WebFile>.broadcast();
  final _closed = StreamController<int>.broadcast();
  bool Function(int tab, String host) _starts = (_, _) => true;
  int Function(int opener)? _opens;

  /// For our player: the folder for what the driver has compiled, the certificates for https, and the clock of the GPU.
  final String kernels;
  final Future<String> certificates;
  final int megahertz;

  PhoneWebPages({required this.kernels, required this.certificates, required this.megahertz}) {
    unawaited(_channel.invokeMethod('clock', megahertz));
    _channel.setMethodCallHandler((call) async {
      switch ((call.method, call.arguments)) {
        case ('state', final Map<Object?, Object?> state):
          _states.add((
            state['tab']! as int,
            (
              address: state['address'] as String? ?? '',
              title: state['title'] as String? ?? '',
              progress: (state['progress']! as int) / 100,
              back: state['back']! as bool,
              forward: state['forward']! as bool,
              makes: state['makes']! as bool,
              full: state['full']! as bool,
              problem: state['problem'] as String?,
            ),
          ));
        case ('icon', {'tab': final int tab, 'picture': final Uint8List picture}):
          _icons.add((tab, picture));
        case ('file', final Map<Object?, Object?> file):
          _files.add((
            tab: file['tab']! as int,
            address: file['address']! as String,
            name: file['name']! as String,
            type: file['type'] as String? ?? '',
            bytes: file['bytes'] as int?,
          ));
        case ('pressed', {'address': final String address}):
          _pressed.add(address);
        case ('closed', {'tab': final int tab}):
          _closed.add(tab);
        case ('gone', final int tab):
          _states.add((tab, null));
        case ('asked', final String address):
          _asked.add(address);
        case ('starts', {'tab': final int tab, 'host': final String host}):
          return _starts(tab, host);
        case ('window', final int opener):
          return _opens?.call(opener);
      }
    });
  }

  @override
  Future<List<WebSite>> get sites async => WebSite.listFrom((await _channel.invokeMethod<String>('sites'))!);
  @override
  Future<String?> get opened => _channel.invokeMethod('asked');
  @override
  Stream<String> get asked => _asked.stream;
  @override
  Future<bool> get keepsApart async => (await _channel.invokeMethod<bool>('keepsApart'))!;
  @override
  Stream<(int, WebPageState?)> get states => _states.stream;
  @override
  Stream<(int, Uint8List)> get icons => _icons.stream;
  @override
  Stream<String> get pressed => _pressed.stream;
  @override
  Stream<WebFile> get files => _files.stream;
  @override
  Stream<int> get closed => _closed.stream;
  @override
  set startsOn(bool Function(int tab, String host) starts) => _starts = starts;
  @override
  set onWindow(int Function(int opener) opens) => _opens = opens;

  @override
  Future<void> open(int tab, String address, {required bool desktop, required bool incognito}) =>
      _channel.invokeMethod('open', {'tab': tab, 'address': address, 'desktop': desktop, 'incognito': incognito});
  @override
  Future<void> show(int? tab) => _channel.invokeMethod('show', tab);
  @override
  Future<void> drop(int tab) => _channel.invokeMethod('drop', tab);
  @override
  Future<void> forget() => _channel.invokeMethod('forget');
  @override
  Future<void> back() => _channel.invokeMethod('back');
  @override
  Future<void> forward() => _channel.invokeMethod('forward');
  @override
  Future<void> reload() => _channel.invokeMethod('reload');
  @override
  Future<void> leaveFull() => _channel.invokeMethod('leaveFull');
  @override
  Future<void> setFrames(bool on) => _channel.invokeMethod('frames', on);
  @override
  Future<Uint8List?> get picture => _channel.invokeMethod('picture');
  @override
  Future<void> place(Rect place) => _channel.invokeMethod('place', [place.left, place.top, place.width, place.height]);
  @override
  Future<void> cover(bool on) => _channel.invokeMethod('cover', on);
  @override
  Future<void> setSettings(Map<String, Object?> settings) => _channel.invokeMethod('settings', jsonEncode(settings));
  @override
  Future<void> setFilms(FilmChoice? choice) async {
    final trusted = await certificates;
    await _channel.invokeMethod(
      'films',
      choice == null
          ? null
          : {
              'model': choice.model,
              'kernels': kernels,
              'certificates': trusted,
              'megahertz': megahertz,
              'levels': [
                for (final (:lines, :level) in choice.levels) {'lines': lines, 'level': level},
              ],
            },
    );
  }

  @override
  Future<void> pin(String name, String address, Uint8List? icon) =>
      _channel.invokeMethod('pin', {'name': name, 'address': address, 'icon': icon});

  @override
  Future<int?> download(WebFile file) => _channel.invokeMethod('download', {
    'tab': file.tab,
    'address': file.address,
    'name': file.name,
    'type': file.type,
  });
  @override
  Future<List<DownloadState>> downloads(List<int> ids) async => [
    for (final state in (await _channel.invokeListMethod<List<Object?>>('downloads', ids))!)
      (
        bytes: state[0]! as int,
        whole: (state[1]! as int) < 0 ? null : state[1]! as int,
        phase: DownloadPhase.values.byName(state[2]! as String),
      ),
  ];
  @override
  Future<bool> openDownload(int id) async => (await _channel.invokeMethod<bool>('openDownload', id))!;
  @override
  Future<void> cancelDownload(int id) => _channel.invokeMethod('cancelDownload', id);
  @override
  Future<void> close() => _channel.invokeMethod('close');
}
