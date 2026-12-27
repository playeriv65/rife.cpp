import 'package:cross_file/cross_file.dart';

import '../ports/files.dart';
import 'phone.dart';

/// The system's picker, which asks for no permission.
class PhoneFiles implements Files {
  final Phone _phone;
  PhoneFiles(this._phone);

  static const _types = {
    FileKind.video: ['video/*'],
    FileKind.sound: ['audio/*'],
    // Android knows no types for them
    FileKind.subtitles: ['application/*', 'text/*'],
  };

  @override
  Future<List<XFile>> pick({bool multiple = true, FileKind kind = FileKind.video}) =>
      _phone.pick(_types[kind]!, multiple: multiple);

  @override
  Future<String?> pickFolder() async => null;

  @override
  String take(XFile file) => file.path;

  @override
  Future<void> show(String path) async {
    if (await _phone.publish(path) case final address?) await _phone.open(address);
  }

  @override
  Future<void> browse(Uri page) => _phone.open('$page');

  @override
  Future<void> release(String path) async {}
}
