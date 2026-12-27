import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../ports/player.dart';

/// What can lie on the picture at the same moment, from the lowest to the highest.
enum Layer { names, performance, bottomBar, topBar, middle, notice, panel, glance, menu, submenu, tooltip }

/// The layers on the picture of [player], null where it lies below what Flutter draws. [phone]: fingers use it. Its place is that of the render object of [picture].
class PictureLayers {
  final Player? player;
  final bool phone;
  final picture = GlobalKey();
  final _senders = <Layer, _Sender>{};
  PictureLayers(this.player, {this.phone = false});

  _Sender? _sender(Layer layer) => switch (player) {
    final player? => _senders[layer] ??= _Sender(player, layer, picture),
    null => null,
  };
}

/// Tells the [OnPicture]s below it where to go.
class PictureScope extends InheritedWidget {
  final PictureLayers layers;
  const PictureScope({super.key, required this.layers, required super.child});

  /// Whether [context] is on the picture of a phone, where a finger is wider than the point of a mouse.
  static bool onPhone(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PictureScope>()?.layers.phone ?? false;

  @override
  bool updateShouldNotify(PictureScope old) => layers != old.layers;
}

/// Shows [child] on the picture of the player. That covers everything that Flutter draws, so the pixels of the child go to the player, which
/// lays them over its own; mouse and keys reach the child where it is, as anywhere else.
///
/// Nothing is sent while nothing changes. A change of the child, of its place or size sends all of it: it should be no larger than it has to be.
class OnPicture extends StatefulWidget {
  final Layer layer;
  final Widget child;
  const OnPicture({super.key, required this.layer, required this.child});

  @override
  State<OnPicture> createState() => _OnPictureState();
}

class _OnPictureState extends State<OnPicture> {
  _Sender? _sender;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = context.dependOnInheritedWidgetOfExactType<PictureScope>()!;
    final sender = scope.layers._sender(widget.layer);
    if (sender != _sender) _sender?.release(this);
    _sender = sender?..take(this);
  }

  @override
  void dispose() {
    _sender?.release(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _sender == null
      ? widget.child
      : _Painted(
          pixelRatio: MediaQuery.devicePixelRatioOf(context),
          onPainted: () => _sender?.changed(),
          child: widget.child,
        );
}

/// Takes the pixels of one layer to the player: the latest ones, never two at a time.
class _Sender {
  final Player _player;
  final Layer _layer;
  final GlobalKey _picture;
  _Sender(this._player, this._layer, this._picture);

  /// The widget that is shown now. In the frame in which another one takes its place both exist.
  State? _owner;
  bool _due = false;
  bool _busy = false;

  void take(State owner) => _owner = owner;

  void release(State owner) {
    if (_owner != owner) return;
    _owner = null;
    changed();
  }

  void changed() {
    if (_due) return;
    _due = true;
    if (!_busy) SchedulerBinding.instance.addPostFrameCallback((_) => _send());
  }

  Future<void> _send() async {
    if (_busy) return;
    _busy = true;
    while (_due) {
      _due = false;
      await _player.lay(_layer.index, await _pixels());
    }
    _busy = false;
  }

  Future<Drawing?> _pixels() async {
    final owner = _owner;
    if (owner == null || !owner.mounted) return null;
    final box = owner.context.findRenderObject();
    final picture = _picture.currentContext?.findRenderObject();
    if (box is! _RenderPainted || picture is! RenderBox || !box.hasSize || box.size.isEmpty) return null;
    final at = box.localToGlobal(Offset.zero, ancestor: picture) * box.pixelRatio;
    final corner = Offset(at.dx.roundToDouble(), at.dy.roundToDouble());
    final image = box.layer?.pixels(Offset.zero & box.size, box.pixelRatio);
    if (image == null) return null;
    final (:width, :height, :bytes) = await image;
    return bytes == null ? null : (at: corner, width: width, height: height, pixels: bytes.buffer.asUint8List());
  }
}

typedef _Pixels = ({int width, int height, ByteData? bytes});

class _Painted extends SingleChildRenderObjectWidget {
  final double pixelRatio;
  final VoidCallback onPainted;
  const _Painted({required this.pixelRatio, required this.onPainted, super.child});

  @override
  _RenderPainted createRenderObject(BuildContext context) => _RenderPainted(pixelRatio, onPainted);

  @override
  void updateRenderObject(BuildContext context, _RenderPainted object) {
    object.onPainted = onPainted;
    if (object.pixelRatio == pixelRatio) return;
    object
      ..pixelRatio = pixelRatio
      ..markNeedsPaint();
  }
}

class _RenderPainted extends RenderProxyBox {
  double pixelRatio;
  VoidCallback onPainted;
  _RenderPainted(this.pixelRatio, this.onPainted);

  @override
  bool get isRepaintBoundary => true;

  @override
  _PaintedLayer? get layer => super.layer as _PaintedLayer?;

  @override
  OffsetLayer updateCompositedLayer({required covariant _PaintedLayer? oldLayer}) =>
      (oldLayer ?? _PaintedLayer())..onChanged = onPainted;
}

/// A layer that tells when it or anything in it is painted anew: only then the engine is given its content again.
class _PaintedLayer extends OffsetLayer {
  VoidCallback? onChanged;
  bool _copying = false;

  @override
  void addToScene(ui.SceneBuilder builder) {
    // In Flutter's own window nobody sees it, so it is not drawn there
    _copying ? super.addToScene(builder) : onChanged?.call();
  }

  // The player wants blue first
  static const _swap = ColorFilter.matrix([
    0, 0, 1, 0, 0, //
    0, 1, 0, 0, 0, //
    1, 0, 0, 0, 0, //
    0, 0, 0, 1, 0, //
  ]);

  Future<_Pixels> pixels(Rect bounds, double pixelRatio) async {
    final width = (bounds.width * pixelRatio).ceil(), height = (bounds.height * pixelRatio).ceil();
    final transform = Matrix4.diagonal3Values(pixelRatio, pixelRatio, 1)
      ..translateByDouble(-(bounds.left + offset.dx), -(bounds.top + offset.dy), 0, 1);
    final builder = ui.SceneBuilder()
      ..pushColorFilter(_swap)
      ..pushTransform(transform.storage);
    _copying = true;
    final ui.Scene scene;
    try {
      scene = buildScene(builder);
    } finally {
      _copying = false;
    }
    final image = await scene.toImage(width, height);
    scene.dispose();
    final bytes = await image.toByteData();
    image.dispose();
    return (width: width, height: height, bytes: bytes);
  }
}
