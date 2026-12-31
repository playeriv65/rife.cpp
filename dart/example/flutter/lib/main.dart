// Two pictures and the one between them, which the engine computes
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rife_cpp/rife_cpp.dart';

const width = 320, height = 180;

/// A square on a ramp, [x] from the left.
Picture square(int x) {
  final bytes = Uint8List(4 * width * height);
  for (var y = 0; y < height; y++) {
    for (var i = 0; i < width; i++) {
      final inside = i >= x && i < x + 60 && y >= 60 && y < 120;
      bytes.setAll(4 * (y * width + i), [inside ? 255 : i * 255 ~/ width, inside ? 200 : y, 80, 255]);
    }
  }
  return Picture(bytes, width, height);
}

/// The file of the model in the assets, as a file that the engine can open.
Future<String> modelFile() async {
  final data = await rootBundle.load('model.gguf');
  final file = File('${Directory.systemTemp.path}/model.gguf');
  await file.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
  return file.path;
}

void main() => runApp(const MaterialApp(home: Scaffold(body: Between())));

class Between extends StatefulWidget {
  const Between({super.key});

  @override
  State<Between> createState() => _BetweenState();
}

class _BetweenState extends State<Between> {
  late final Future<List<ui.Image>> pictures = compute();

  Future<List<ui.Image>> compute() async {
    final first = square(60), second = square(100);
    // an app on iOS may write in a few folders only
    final between = Interpolator(await modelFile(), cache: Directory.systemTemp.path);
    final middle = await between.interpolate(first, second, 0.5);
    await between.close();
    return Future.wait([first, middle, second].map(image));
  }

  Future<ui.Image> image(Picture picture) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(picture.bytes);
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: width,
      height: height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    return (await (await descriptor.instantiateCodec()).getNextFrame()).image;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: pictures,
    builder: (context, made) => Center(
      child: made.hasError
          ? Text('${made.error}')
          : !made.hasData
          ? const CircularProgressIndicator()
          : Column(
              key: const Key('pictures'),
              mainAxisSize: MainAxisSize.min,
              children: [for (final picture in made.data!) Flexible(child: RawImage(image: picture))],
            ),
    ),
  );
}
