// The app against the receiver of ../server, as a process.

@OnPlatform({
  'mac-os': Skip('the receiver runs on Linux; on a Mac Python looks for the name of the computer for half a minute'),
})
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:rife_panel/src/desktop/http_reports.dart';
import 'package:rife_panel/src/ports/reports.dart';

void main() {
  final python = Platform.isWindows ? 'python' : 'python3', script = p.absolute('..', 'server', 'reports.py');
  late Directory folder;
  late Process server;
  late int port;
  late Map<String, String> environment;
  setUp(() async {
    folder = Directory.systemTemp.createTempSync('reports');
    environment = {'RIFE_REPORTS': folder.path, 'PYTHONUTF8': '1'};
    final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    port = free.port;
    await free.close();
    server = await Process.start(python, [script, 'serve', '--port', '$port'], environment: environment);
    for (var i = 0; i < 200; i++) {
      try {
        (await Socket.connect('127.0.0.1', port)).destroy();
        return;
      } on SocketException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    fail('the receiver does not start');
  });
  tearDown(() async {
    server.kill();
    await server.exitCode;
    folder.deleteSync(recursive: true);
  });

  HttpReports reports() => HttpReports(Uri.parse('http://127.0.0.1:$port/report'));
  Matcher failsWith(String code) => throwsA(isA<ReportException>().having((e) => e.code, 'code', code));

  test('a report arrives as it was sent, and is found by its number', () async {
    final report = jsonEncode({'format': 1, 'said': '画面是绿的', 'log': 'line\n' * 50000});
    final number = await reports().send(report);
    final shown = await Process.run(
      python,
      [script, 'show', number, 'said'],
      environment: environment,
      stdoutEncoding: utf8,
    );
    expect((shown.stdout as String).trim(), '画面是绿的');
  });

  test('a speed arrives, and lies apart', () async {
    final speed = jsonEncode({'format': 1, 'kind': 'speed', 'device': 'Radeon 780M', 'sizes': const <Object>[]});
    final number = await reports().send(speed, speed: true);
    final listed = await Process.run(python, [script, 'speeds'], environment: environment, stdoutEncoding: utf8);
    expect(listed.stdout, allOf(contains(number), contains('Radeon 780M')));
    await expectLater(reports().send(speed), failsWith('refused'));
  });

  test('why one does not arrive', () async {
    await expectLater(reports().send('{}'), failsWith('refused'));
    for (var i = 0; i < 9; i++) {
      await expectLater(reports().send('{}'), failsWith('refused'));
    }
    await expectLater(reports().send('{}'), failsWith('busy'));
    server.kill();
    await server.exitCode;
    await expectLater(reports().send('{}'), failsWith('no_connection'));
  });
}
