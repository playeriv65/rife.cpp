// A folder of numbered PNG files, such as a film or an animation, with more pictures per second:
//   ffmpeg -i film.mp4 film/%05d.png
//   dart run example/rife_cpp_example.dart model.gguf film/ 24 smooth/ 60
import 'dart:io';

import 'package:image/image.dart' as image;
import 'package:rife_cpp/rife_cpp.dart';

Stream<Picture> read(String folder, double fps) async* {
  final files = [...Directory(folder).listSync().whereType<File>()]..sort((a, b) => a.path.compareTo(b.path));
  for (final (i, file) in files.indexed) {
    final png = image.decodePng(await file.readAsBytes())!.convert(format: image.Format.uint8, numChannels: 4);
    yield Picture(png.getBytes(), png.width, png.height, time: i / fps);
  }
}

Future<void> main(List<String> args) async {
  final [model, film, filmFps, out, fps] = args;
  await Directory(out).create(recursive: true);
  final between = Interpolator(model);
  var n = 0;
  await for (final p in between.frames(read(film, double.parse(filmFps)), fps: double.parse(fps))) {
    final png = image.Image.fromBytes(width: p.width, height: p.height, bytes: p.bytes.buffer, numChannels: 4);
    await File('$out/${'${++n}'.padLeft(5, '0')}.png').writeAsBytes(image.encodePng(png));
  }
  await between.close();
}
