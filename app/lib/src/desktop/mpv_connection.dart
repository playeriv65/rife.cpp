import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:async/async.dart';

import '../model/action.dart';
import 'new_frames.dart';

/// A connection to a socket (Linux) or a named pipe (Windows) that carries one JSON object per line.
///
/// Reading and writing never overlap: Windows takes one operation at a time on a pipe that is opened as a file.
abstract class _Lines {
  final _received = BytesBuilder(copy: false);
  final _lines = Queue<String>();

  // Dart takes the name behind `\\.\` for that of a computer; `\\?\` means the same pipe
  static Future<_Lines> open(String address) async => Platform.isWindows
      ? _Pipe(await File(address.replaceFirst(r'\\.\', r'\\?\')).open(mode: FileMode.write))
      : _Socket(await Socket.connect(InternetAddress(address, type: InternetAddressType.unix), 0));

  Future<void> write(List<int> bytes);

  /// The next bytes, empty when the other side is gone.
  Future<Uint8List> read();
  Future<void> close();

  Future<void> send(Json message) => write(utf8.encode('${jsonEncode(message)}\n'));

  /// The next message, or null when the other side is gone.
  Future<Json?> next() async {
    while (_lines.isEmpty) {
      final bytes = await read();
      if (bytes.isEmpty) return null;
      final end = bytes.lastIndexOf(0x0a) + 1;
      if (end == 0) {
        _received.add(bytes);
        continue;
      }
      _received.add(Uint8List.sublistView(bytes, 0, end));
      _lines.addAll(const LineSplitter().convert(utf8.decode(_received.takeBytes(), allowMalformed: true)));
      _received.add(Uint8List.sublistView(bytes, end));
    }
    return jsonDecode(_lines.removeFirst()) as Json;
  }
}

class _Socket extends _Lines {
  final Socket _socket;
  late final _incoming = StreamQueue(_socket);
  _Socket(this._socket);

  @override
  Future<void> write(List<int> bytes) async => _socket.add(bytes);
  @override
  Future<Uint8List> read() async => await _incoming.hasNext ? await _incoming.next : Uint8List(0);
  @override
  Future<void> close() async => _socket.destroy();
}

class _Pipe extends _Lines {
  final RandomAccessFile _file;
  _Pipe(this._file);

  @override
  Future<void> write(List<int> bytes) => _file.writeFrom(bytes);
  @override
  Future<Uint8List> read() => _file.read(1 << 16);
  @override
  Future<void> close() => _file.close();
}

/// mpv's JSON IPC (https://mpv.io/manual/master/#json-ipc): one connection for commands and their answers, one that only
/// listens.
class MpvConnection implements MpvCommands {
  final _Lines _commands;
  final _Lines _events;
  Future<void> _last = Future.value();
  MpvConnection._(this._commands, this._events);

  /// Connects as soon as mpv listens at [address], and is told about errors and changes of [observed] properties.
  static Future<MpvConnection> open(String address, List<String> observed, {required bool Function() running}) async {
    Future<_Lines> connect() async {
      while (true) {
        try {
          return await _Lines.open(address);
        } on IOException {
          if (!running()) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }
    }

    final connection = MpvConnection._(await connect(), await connect());
    await connection.command(['disable_event', 'all']);
    await connection._events.send({
      'command': ['request_log_messages', 'error'],
    });
    for (final (i, name) in observed.indexed) {
      await connection._events.send({
        'command': ['observe_property', i + 1, name],
      });
    }
    return connection;
  }

  /// What mpv tells without being asked; ends with the connection.
  Stream<Json> get events async* {
    for (var message = await _events.next(); message != null; message = await _events.next()) {
      if (message.containsKey('event')) yield message;
    }
  }

  /// Sends a command when all earlier ones are answered; false if mpv refused it or is gone.
  @override
  Future<bool> command(List<Object?> command) async => (await _ask(command))?['error'] == 'success';

  /// The same, with what mpv answers; null if it refused or has nothing to say.
  Future<Object?> ask(List<Object?> command) async => (await _ask(command))?['data'];

  /// The value of a property; null while it has none.
  @override
  Future<Object?> property(String name) async => (await _ask(['get_property', name]))?['data'];

  Future<Json?> _ask(List<Object?> command) {
    final answer = _last.then((_) => _send(command));
    _last = answer.then((_) {});
    return answer;
  }

  Future<Json?> _send(List<Object?> command) async {
    try {
      await _commands.send({'command': command});
      for (var message = await _commands.next(); message != null; message = await _commands.next()) {
        if (message.containsKey('error')) return message;
      }
    } on IOException {
      // mpv is gone, which the end of [events] tells
    }
    return null;
  }

  Future<void> close() async {
    await _commands.close();
    await _events.close();
  }
}
