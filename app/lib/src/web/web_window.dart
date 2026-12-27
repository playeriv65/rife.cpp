import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui';

import 'package:web/web.dart';

import '../ports/app_window.dart';
import 'picture.dart';

/// The page in its tab. The picture is an element below Flutter's canvas.
class WebWindow implements AppWindow {
  final Picture _picture;
  WebWindow(this._picture);

  @override
  bool get pictureBelow => true;
  @override
  Future<int?> createPicture() async => 0;
  @override
  Future<void> placePicture(Rect? place) async => _picture.place(place);
  @override
  Stream<Drag> get drags => const Stream.empty();
  @override
  Stream<bool> get fullScreens => const Stream.empty();

  @override
  Future<void> setFullScreen(bool on) async {
    if (on == (document.fullscreenElement != null)) return;
    await (on ? document.documentElement!.requestFullscreen() : document.exitFullscreen()).toDart;
  }

  @override
  Future<bool> copyPicture(Uint8List picture) async {
    // Browsers take only PNG
    final image = await window.createImageBitmap(Blob([picture.toJS].toJS)).toDart;
    final canvas = OffscreenCanvas(image.width, image.height);
    (canvas.getContext('2d')! as OffscreenCanvasRenderingContext2D).drawImage(image, 0, 0);
    try {
      final png = await canvas.convertToBlob(ImageEncodeOptions(type: 'image/png')).toDart;
      final item = ClipboardItem({'image/png': png}.jsify()! as JSObject);
      await window.navigator.clipboard.write([item].toJS).toDart;
      return true;
    } on Object {
      return false; // the user or the browser forbids it
    }
  }

  @override
  Future<void> setTitle(String title) async => document.title = title;

  // Not offered: `Player.acts`
  @override
  Future<void> setSmall(double? ratio) async {}
  @override
  Future<void> setOnTop(bool on) async {}
  @override
  Future<void> drag() async {}
  @override
  Future<void> setDark(bool on) async {}
}
