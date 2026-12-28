import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart';

/// The engine for browsers (web/src/kit.ts), read when it is asked for the first time.
Future<Engine> get engine =>
    _engine ??= importModule(Uri.parse(document.baseURI).resolve('engine/kit.js').toString().toJS).toDart
        .then(Engine._);
Future<Engine>? _engine;

extension type Engine._(JSObject _) implements JSObject {
  external JSPromise<JSBoolean> has(ModelFile file);
  external JSPromise<JSAny?> load(ModelFile file, [JSFunction? progress, AbortSignal? signal]);
  external JSPromise<JSAny?> remove(ModelFile file);
  external JSPromise<JSObject> describe();
  external JSPromise<JSObject> rates();
  external JSPromise<SizeTimes> presets(ModelFile file, FrameSize size, AbortSignal signal, JSFunction told);
  external JSPromise<JSString> levels(ModelFile file);
  external JSPromise<JSString> renewed(ModelFile file, String sizes);
  external JSPromise<JSObject> probe(String input);
  external JSPromise<JSObject> interpolate(
    String input,
    String name,
    ModelFile model,
    Conversion job,
    JSFunction progress,
    JSFunction notKept,
    AbortSignal signal,
  );
  external JSPromise<JSString> compare(
    String input,
    ModelFile model,
    Conversion job,
    String set,
    String file,
    JSFunction progress,
    AbortSignal signal,
  );
  external JSPromise<JSString?> compared(String set, String file);
  external JSString? growing(String set, String file);
  external void save(String output, String name);
  external JSPromise<JSAny?> release(String output);
  @JS('Frames')
  external JSFunction get _frames;
  Frames frames(String input, FrameChoice choice) => _frames.callAsConstructor<Frames>(input.toJS, choice);

  /// `pq` or `hlg` for a film in HDR that this browser and this screen can show as it is, else empty. On a screen with HDR it is told when the first picture is there.
  external JSPromise<JSString> hdr(HTMLVideoElement video);

  /// [less]: 0 to 3, how often the GPU has given up; each time it gets less to do.
  external JSPromise<FramePlayer> play(HTMLVideoElement video, HTMLCanvasElement canvas, ModelFile model, int less);
}

extension type ModelFile._(JSObject _) implements JSObject {
  external factory ModelFile({String url, String sha256});

  /// The two in one, as [Network.file] keeps them.
  factory ModelFile.parse(String file) {
    final [url, sha256] = file.split('#');
    return ModelFile(url: url, sha256: sha256);
  }
}

/// hint: `place` of the size before, else -1.
extension type FrameSize._(JSObject _) implements JSObject {
  external factory FrameSize({int width, int height, int hint, bool brief});
}

/// One of the `sizes` of `device.presets`, as JSON.
extension type SizeTimes._(JSObject _) implements JSObject {
  external String get json;
  external int get place;
  external bool get settled;
}

/// `Job` of web/src/convert.ts.
extension type Conversion._(JSObject _) implements JSObject {
  external factory Conversion({String level});
  external set fps(String fps);
  external set slowdown(num times);
  external set sound(String kind);
  external set right(String half);
}

/// `Frames` of web/src/tools.ts: the pictures of a video one after the other, null at the end.
extension type Frames._(JSObject _) implements JSObject {
  external JSPromise<JSUint8Array?> next();
  external void stop();
}

extension type FrameChoice._(JSObject _) implements JSObject {
  external factory FrameChoice({num start, num fps, int width, int height});
}

/// `Player` of web/src/player.ts: new frames on a canvas over a video.
extension type FramePlayer._(JSObject _) implements JSObject {
  external FrameStatus status();
  external set on(bool on);
  external set wanted(String level);
  external set onerror(JSFunction callback);
  external void stop();
}

extension type FrameStatus._(JSObject _) implements JSObject {
  external double get served;
  external double get late;
  external String get level;
  external double get ms;
  external double get p95;
  external double get rate;
  external bool get enough;
  external bool get settled;
  external double get delay;
  external bool get apart;
  external TurnsPerSecond get turns;
}

extension type TurnsPerSecond._(JSObject _) implements JSObject {
  external double get missed;
  external double get behind;
}

/// Whether a finger is what this device is used with: a phone or a tablet, which has far less memory for a page.
final bool byFinger = window.matchMedia('(pointer: coarse)').matches;

/// What JavaScript threw: its name, like `AbortError`, and its message.
(String, String) thrown(Object error) {
  final text = '$error', at = text.indexOf(': ');
  return at < 0 ? (text, '') : (text.substring(0, at), text.substring(at + 2));
}
