import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'rife.g.dart';

/// The model that rife.cpp recommends, 11 MB, under the MIT license.
///
/// It is not in this package: ship it as a file of the app or download it at the first start, compare [modelSha256],
/// and give its path to [Interpolator.new].
const modelUrl =
    'https://github.com/playeriv65/rife.cpp/releases/download/models-20261230/rife-4.25-lite-enhanced-20261223.gguf';

/// The SHA-256 of the file at [modelUrl], in hexadecimal.
const modelSha256 = '272865839c49405985e58851e9ffaf49024c0d9509e14db5138dbd6403c9befb';

/// An error of the engine, with its own message.
final class RifeException implements Exception {
  /// Creates an exception of this kind.
  const RifeException(this.status, this.message);

  /// The kind of error.
  final RifeStatus status;

  /// The reason, as the engine gives it.
  final String message;

  @override
  String toString() => 'RifeException(${status.name}): $message';
}

/// A GPU, or the processor of the computer.
final class Device {
  Device._(this.index, rife_gpu gpu)
    : name = _text(gpu.name),
      id = _text(gpu.id),
      driver = _text(gpu.driver),
      kind = _text(gpu.kind),
      missing = gpu.missing == nullptr ? null : _text(gpu.missing);

  /// The place among the GPUs, or -1 for the processor.
  final int index;

  /// The name that the driver gives, such as "NVIDIA GeForce RTX 4070".
  final String name;

  /// The identity, which stays when the order of the GPUs changes.
  final String id;

  /// The name and version of the driver.
  final String driver;

  /// One of "discrete", "integrated", "virtual", "cpu" and "other".
  final String kind;

  /// What the engine needs and does not find here, or `null` if it runs.
  final String? missing;

  @override
  String toString() => name;
}

/// Lists the GPUs, and last the processor if the engine runs on it.
///
/// An [Interpolator] without a device takes the first GPU that runs the engine, and the processor if there is none.
Future<List<Device>> devices() => Isolate.run(() {
  _checkVersion();
  final gpus = [for (var i = 0; i < rife_gpu_count(); i++) Device._(i, rife_describe_gpu(i).ref)];
  final processor = Device._(RIFE_PROCESSOR, rife_describe_gpu(RIFE_PROCESSOR).ref);
  return [...gpus, if (processor.missing == null) processor];
});

/// A picture with 8 bits per sample, in memory that the engine reads directly.
///
/// The engine takes a picture to the GPU once, however often it is used, so keep the same object for the next call.
final class Picture implements Finalizable {
  /// Copies [bytes], whose rows begin [stride] bytes apart, or follow each other without a gap.
  ///
  /// In a sequence [time] is when the picture is shown, in seconds, such as `i / 24`.
  ///
  /// Throws an [ArgumentError] if [bytes] is too short or [order] is [RifeOrder.planes].
  factory Picture(
    Uint8List bytes,
    int width,
    int height, {
    RifeOrder order = RifeOrder.rgba,
    int? stride,
    double time = 0,
  }) {
    final picture = Picture._(width, height, order, stride, time);
    return picture..bytes.setAll(0, Uint8List.sublistView(bytes, 0, picture.bytes.length));
  }

  factory Picture._(int width, int height, RifeOrder order, int? stride, double time) {
    if (width < 1 || height < 1) throw ArgumentError('a picture of $width x $height');
    final row = width * _samples(order);
    if ((stride ??= row) < row) throw ArgumentError.value(stride, 'stride', 'shorter than a row');
    return Picture._in(malloc(stride * height), width, height, order, stride, time);
  }

  Picture._in(this._memory, this.width, this.height, this.order, this.stride, this.time)
    : _id = ++_count,
      bytes = _memory.asTypedList(stride * height, finalizer: malloc.nativeFree);

  /// The same picture, in the same memory, at another time.
  Picture._at(Picture of, this.time)
    : _id = of._id,
      _memory = of._memory,
      width = of.width,
      height = of.height,
      order = of.order,
      stride = of.stride,
      bytes = of.bytes;

  static int _samples(RifeOrder order) => switch (order) {
    RifeOrder.rgb || RifeOrder.bgr => 3,
    RifeOrder.rgba || RifeOrder.bgra => 4,
    RifeOrder.planes => throw ArgumentError.value(order, 'order', 'the samples of a pixel must lie side by side'),
  };

  static int _count = 0;
  final int _id;
  final Pointer<Uint8> _memory;

  /// The number of pixels in a row.
  final int width;

  /// The number of rows.
  final int height;

  /// When the picture is shown, in seconds.
  final double time;

  /// The order of the samples of a pixel.
  final RifeOrder order;

  /// The bytes from the start of a row to the start of the next one.
  final int stride;

  /// The pixels, without a copy.
  ///
  /// They must not change once the picture has been given to an [Interpolator].
  final Uint8List bytes;

  _Kind get _kind => (width: width, height: height, order: order);
  _Frame get _frame => (id: _id, address: _memory.address, stride: stride);
}

typedef _Kind = ({int width, int height, RifeOrder order});
typedef _Frame = ({int id, int address, int stride});

/// A picture that the network has under this number; stays: nothing new comes before it.
typedef _Ahead = ({Picture picture, int id, bool stays});

/// Computes new pictures between those of a sequence: a film, an animation, a burst of photos.
///
/// ```dart
/// final between = Interpolator('model.gguf');
/// await for (final picture in between.frames(film, fps: 60)) {
///   show(picture.bytes, picture.time);
/// }
/// await between.close();
/// ```
///
/// All work runs on other isolates of the caller's group. The network is loaded for the size and order of the first
/// pictures, and again when they change. The first call on a new GPU or size takes seconds: the driver compiles.
final class Interpolator implements Finalizable {
  /// Prepares an interpolator for the [model], a GGUF file of rife.cpp such as that of [modelUrl].
  ///
  /// The [level] is "smooth", "balanced" or "quality", or an exact one such as "720-5". Without a [device] it is the
  /// first GPU on which the engine runs, or else the processor. Compiled kernels go to the folder [cache], by default
  /// to that of the user; on Android name one of the app.
  ///
  /// Throws an [UnsupportedError] if the app has no library that runs here, as [devices] does, and a [RifeException] if
  /// there is no such [level]. Whether the model can be read shows in the first
  /// [interpolate].
  Interpolator(this.model, {this.level = 'quality', this.device, this.cache, this.npuWait}) {
    _checkVersion();
    using((arena) => _find(nullptr, level, arena));
  }

  /// The path of the model file.
  final String model;

  /// The level of speed and quality.
  final String level;

  /// The device that was asked for.
  final Device? device;

  /// The folder for compiled kernels.
  final String? cache;

  /// How the GPU waits for a shared NPU result on Android: event (default) or semaphore.
  final String? npuWait;

  _Network? _network;
  bool _closed = false;

  /// Turns [input], pictures with rising [Picture.time], into a sequence with [fps] pictures per second.
  ///
  /// The times of [input] need no fixed distance. The new sequence begins with its first picture and ends no later than
  /// its last one. Across a cut to another scene the picture before it stays, unless [cuts] is false.
  ///
  /// It reads one picture ahead and gives it to the GPU while that still computes, holds no more than three of them and
  /// three new ones, and reads nothing while the listener is paused. Cancelling frees them all. An error of [input] or
  /// the engine ends the stream, as does an [ArgumentError] for a picture of another size or order or without a later
  /// time, and a [StateError] if this object is closed or used for another size meanwhile.
  Stream<Picture> frames(Stream<Picture> input, {required double fps, bool cuts = true}) {
    if (!(fps > 0 && fps.isFinite)) throw ArgumentError.value(fps, 'fps');
    final pictures = StreamIterator(input);
    late final StreamSubscription<Picture> made;
    late final StreamController<Picture> out;
    out = StreamController(
      sync: true,
      onListen: () => made = _frames(pictures, fps, cuts).listen(out.add, onError: out.addError, onDone: out.close),
      onPause: () => made.pause(),
      onResume: () => made.resume(),
      // An input that has nothing to give would keep _frames waiting
      onCancel: () => Future.wait([pictures.cancel(), made.cancel()]),
    );
    return out.stream;
  }

  Stream<Picture> _frames(StreamIterator<Picture> input, double fps, bool cuts) async* {
    _Network? network;
    final held = <int>{};

    Future<_Ahead?> next(Picture? last) async {
      if (!await input.moveNext()) return null;
      final picture = input.current;
      if (last != null && picture._kind != last._kind) throw ArgumentError('the pictures differ in size or order');
      if (last != null && !(picture.time > last.time)) throw ArgumentError('the time ${picture.time} is not later');
      final id = ++Picture._count; // of its own, as the caller may give a picture twice
      held.add(id);
      final motion = await (network ??= _opened(picture._kind)).prepare(picture, id, last, level);
      return (picture: picture, id: id, stays: motion == RifeMotion.still || cuts && motion == RifeMotion.cut);
    }

    var coming = next(null)..ignore();
    final running = Queue<Future<Picture>>();
    try {
      var a = await coming;
      if (a == null) return;
      final start = a.picture.time;
      var n = 0, span = 0.0;
      double time([int after = 0]) => start + (n + after) / fps;
      coming = next(a.picture)..ignore();
      for (_Ahead? b; (b = await coming) != null; a = b) {
        coming = next(b!.picture)..ignore();
        final from = a!.picture;
        span = b.picture.time - from.time;
        for (RifeShown shown; (shown = rife_shown_at(from.time, b.picture.time, time())) != RifeShown.second; n++) {
          final t = (time() - from.time) / span;
          final more = [-1, 1].any((m) => rife_shown_at(from.time, b!.picture.time, time(m)) == RifeShown.new$);
          running.add(
            shown == RifeShown.first || b.stays
                ? Future.value(Picture._at(from, time()))
                : (network!.interpolate(from, b.picture, t, level, time(), more ? 2 : 1, ids: (a.id, b.id))..ignore()),
          );
          if (running.length > 2) yield await running.removeFirst();
        }
        while (running.isNotEmpty) {
          yield await running.removeFirst();
        }
        network!.release(a.id);
        held.remove(a.id);
      }
      final last = a!.picture.time;
      if (rife_shown_at(last, last + span, time()) == RifeShown.first) yield Picture._at(a.picture, time());
    } finally {
      await input.cancel();
      for (final call in [coming, ...running]) {
        await call.then((_) {}, onError: (_) {});
      }
      held.forEach(network?.release ?? (_) {});
    }
  }

  /// Computes the one picture at [time] between [first], which is at 0, and [second], at 1.
  ///
  /// Calls may overlap. Throws a [RifeException] with the reason if the engine fails, and an [ArgumentError] if the
  /// two differ in size or order.
  ///
  /// [outputs] is how many new pictures there will be between the two, if you know: a single one is computed for its
  /// own time, several share work.
  Future<Picture> interpolate(Picture first, Picture second, [double time = 0.5, int outputs = 0]) {
    if (first._kind != second._kind) throw ArgumentError('the two pictures differ in size or order');
    final shown = first.time + (second.time - first.time) * time;
    return _opened(first._kind).interpolate(first, second, time, level, shown, outputs);
  }

  _Network _opened(_Kind kind) {
    if (_closed) throw StateError('the Interpolator is closed');
    final last = _network;
    if (last != null && last.kind == kind) return last;
    return _network = _Network(kind, _reopened(last, model, device?.index, cache, npuWait, kind));
  }

  /// Frees the network once the calls that run have ended.
  ///
  /// Without it the memory of the GPU is freed when this object is collected, or the isolate ends. Call it before
  /// `exit`: some drivers crash when a process ends with a network open.
  Future<void> close() async {
    _closed = true;
    await _network?.close();
  }
}

/// Opens a network after the one before has left the memory of the GPU.
Future<int> _reopened(_Network? before, String model, int? device, String? cache, String? npuWait, _Kind kind) async {
  await before?.close();
  return _open(model, device, cache, npuWait, kind);
}

// The functions with Isolate.run stand alone, so that its closure holds nothing but their arguments.

Future<int> _open(String model, int? device, String? cache, String? npuWait, _Kind kind) => Isolate.run(
  () => using((arena) {
    final options = arena<rife_options>();
    options.ref
      ..model = _chars(model, arena)
      ..gpu = device ?? rife_best_gpu()
      ..cache = cache == null ? nullptr : _chars(cache, arena)
      ..npu_wait = npuWait == null ? nullptr : _chars(npuWait, arena);
    final network = rife_open_sized(options, sizeOf<rife_options>(), _video(kind, arena));
    return network == nullptr ? throw _error() : network.address;
  }),
);

Future<void> _compute(int network, String level, _Frame first, _Frame second, double time, int outputs, _Frame made) =>
    Isolate.run(
      () => using((arena) {
        final out = arena<rife_output>();
        out.ref
          ..plane[0] = Pointer.fromAddress(made.address)
          ..stride[0] = made.stride;
        final opened = Pointer<rife>.fromAddress(network);
        final (a, b) = (_given(first, arena), _given(second, arena));
        final status = rife_interpolate_one_of(opened, a, b, time, _find(opened, level, arena), outputs, out);
        if (status != RifeStatus.ok) throw _error();
      }),
    );

/// Gives a picture ahead, and tells how it differs from the last one.
Future<RifeMotion> _prepare(int network, String level, _Kind kind, _Frame frame, _Frame? last) => Isolate.run(
  () => using((arena) {
    final opened = Pointer<rife>.fromAddress(network), given = _given(frame, arena);
    if (rife_prepare(opened, given, _find(opened, level, arena)) != RifeStatus.ok) throw _error();
    if (last == null) return RifeMotion.moves;
    return rife_motion_of(rife_compare(_video(kind, arena), _given(last, arena), given));
  }),
);

Future<void> _close(int network) => Isolate.run(() => rife_close(Pointer.fromAddress(network)));

/// A network for one kind of picture, from the moment that it begins to open.
final class _Network implements Finalizable {
  _Network(this.kind, this._opening) {
    _opening.then((address) {
      _closer.attach(this, _opened = Pointer.fromAddress(address), detach: this);
    }, onError: (_) {});
  }

  static final _closer = NativeFinalizer(addresses.rife_close.cast());

  final _Kind kind;
  final Future<int> _opening;
  Pointer<Void> _opened = nullptr;
  Future<void> _calls = Future.value(); // done when all of them are
  Future<void>? _closing;

  /// With [ids] of pictures that were prepared, else from their own memory.
  Future<Picture> interpolate(
    Picture a,
    Picture b,
    double t,
    String level,
    double time,
    int outputs, {
    (int, int)? ids,
  }) => _counted(_interpolate(a, b, t, level, time, outputs, ids));

  /// Gives a picture ahead under the number [id], and tells how it differs from the last one.
  Future<RifeMotion> prepare(Picture picture, int id, Picture? last, String level) =>
      _counted(_prepared(picture, id, last, level));

  // The arguments, `made` and this network stay until these functions end: they are Finalizable

  Future<Picture> _interpolate(
    Picture a,
    Picture b,
    double t,
    String level,
    double time,
    int outputs,
    (int, int)? ids,
  ) async {
    final network = await _open();
    final made = Picture._(kind.width, kind.height, kind.order, null, time);
    _Frame frame(Picture p, int? id) => id == null ? p._frame : (id: id, address: 0, stride: 0);
    await _compute(network, level, frame(a, ids?.$1), frame(b, ids?.$2), t, outputs, made._frame);
    return made;
  }

  Future<RifeMotion> _prepared(Picture picture, int id, Picture? last, String level) async {
    final frame = (id: id, address: picture._memory.address, stride: picture.stride);
    return await _prepare(await _open(), level, kind, frame, last?._frame);
  }

  Future<int> _open() {
    if (_closing != null) throw StateError('the Interpolator is closed, or has gone on to pictures of another size');
    return _opening;
  }

  Future<T> _counted<T>(Future<T> call) {
    _calls = Future.wait([_calls, call.then((_) {}, onError: (_) {})]);
    return call;
  }

  void release(int id) {
    if (_closing == null && _opened != nullptr) rife_release(_opened.cast(), id);
  }

  Future<void> close() => _closing ??= _closed();

  Future<void> _closed() async {
    await _calls;
    final int network;
    try {
      network = await _opening;
    } on RifeException {
      return; // there is none; the calls have thrown it
    }
    _closer.detach(this);
    await _close(network);
  }
}

Pointer<rife_video> _video(_Kind kind, Arena arena) {
  final video = arena<rife_video>();
  video.ref
    ..width = kind.width
    ..height = kind.height
    ..bits = 8
    ..rgb = 1
    ..order = kind.order.value;
  return video;
}

Pointer<rife_frame> _given(_Frame of, Arena arena) {
  final frame = arena<rife_frame>();
  frame.ref
    ..id = of.id
    ..full_range = 1
    ..plane[0] = Pointer.fromAddress(of.address)
    ..stride[0] = of.stride;
  return frame;
}

String _text(Pointer<Char> chars) => chars.cast<Utf8>().toDartString();

Pointer<Char> _chars(String text, Arena arena) => text.toNativeUtf8(allocator: arena).cast();

/// The reason of the last call that failed in this thread.
RifeException _error() => RifeException(rife_error_code(), _text(rife_error()));

int _find(Pointer<rife> network, String level, Arena arena) {
  final wish = rife_find_level(network, _chars(level, arena));
  return wish.level < 0 ? throw _error() : wish.level;
}

/// The first call into the library: the app may have been built without one, and a library that the user names may be of
/// another version than the bindings.
void _checkVersion() {
  final String found;
  try {
    found = _text(rife_version());
  } on ArgumentError catch (e) {
    throw UnsupportedError('rife_cpp has no library that runs on ${Abi.current()}: ${e.message}');
  }
  if (!found.startsWith('$RIFE_VERSION_MAJOR.$RIFE_VERSION_MINOR.')) {
    throw StateError('rife_cpp needs version $RIFE_VERSION_MAJOR.$RIFE_VERSION_MINOR of the library, not $found');
  }
}
