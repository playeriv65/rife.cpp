import 'dart:io';

/// Says whether another process holds the lock of the file.
void main(List<String> arguments) {
  try {
    File(arguments.single).openSync(mode: FileMode.append).lockSync();
    stdout.writeln('free');
  } on FileSystemException {
    stdout.writeln('locked');
  }
}
