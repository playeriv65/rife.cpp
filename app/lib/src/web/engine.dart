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
  external JSPromise<JSArray<LevelTime>> benchmark(
    ModelFile file,
    BenchmarkSize size,
    JSFunction progress,
    AbortSignal signal,
  );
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
  external void save(String output, String name);
  external JSPromise<JSAny?> release(String output);
  @JS('Frames')
  external JSFunction get _frames;
  Frames frames(String input, FrameChoice choice) => _frames.callAsConstructor<Frames>(input.toJS, choice);
  external JSPromise<FramePlayer> play(HTMLVideoElement video, HTMLCanvasElement canvas, ModelFile model);
}

extension type ModelFile._(JSObject _) implements JSObject {
  external factory ModelFile({String url, String sha256});

  /// The two in one, as [Network.file] keeps them.
  factory ModelFile.parse(String file) {
    final [url, sha256] = file.split('#');
    return ModelFile(url: url, sha256: sha256);
  }
}

extension type BenchmarkSize._(JSObject _) implements JSObject {
  external factory BenchmarkSize({int width, int height, num seconds});
}

/// `Job` of web/src/convert.ts.
extension type Conversion._(JSObject _) implements JSObject {
  external factory Conversion({String quality});
  external set fps(String fps);
  external set slowdown(num times);
  external set sound(String kind);
}

/// `Frames` of web/src/tools.ts: the pictures of a video one after the other, null at the end.
extension type Frames._(JSObject _) implements JSObject {
  external JSPromise<JSUint8Array?> next();
  external void stop();
}

extension type FrameChoice._(JSObject _) implements JSObject {
  external factory FrameChoice({num start, num fps, int width, int height});
}

extension type LevelTime._(JSObject _) implements JSObject {
  external double get mean;
  external double get p95;
}

/// `Player` of web/src/player.ts: new frames on a canvas over a video.
extension type FramePlayer._(JSObject _) implements JSObject {
  external FrameStatus status();
  external int get levels;
  external set on(bool on);
  external set best(num level);
  external String? get halves;
  external JSPromise<JSAny?> compare([String? right]);
  external set onerror(JSFunction callback);
  external void stop();
}

extension type FrameStatus._(JSObject _) implements JSObject {
  external double get shown;
  external double get late;
  external int get level;
  external double get ms;
  external double get p95;
  external double get rate;
  external bool get enough;
  external bool get settled;
}

/// What JavaScript threw: its name, like `AbortError`, and its message.
(String, String) thrown(Object error) {
  final text = '$error', at = text.indexOf(': ');
  return at < 0 ? (text, '') : (text.substring(0, at), text.substring(at + 2));
}
