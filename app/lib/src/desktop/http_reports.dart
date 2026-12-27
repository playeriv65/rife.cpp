import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../ports/reports.dart';

class HttpReports implements Reports {
  final Uri _address;
  HttpReports(this._address);

  static const _longest = Duration(seconds: 30);

  @override
  Future<String> send(String report, {bool speed = false}) async {
    final client = HttpClient()
      ..connectionTimeout = _longest
      ..userAgent = 'RIFE Kit';
    try {
      return await _send(
        client,
        speed ? _address.replace(query: 'speed') : _address,
        gzip.encode(utf8.encode(report)),
      ).timeout(_longest);
    } on ReportException {
      rethrow;
    } on Exception {
      throw const ReportException('no_connection');
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _send(HttpClient client, Uri address, List<int> body) async {
    final request = await client.postUrl(address);
    request.headers.contentType = ContentType('application', 'gzip');
    request.contentLength = body.length;
    request.add(body);
    final answer = await request.close();
    if (answer.statusCode != HttpStatus.ok) throw ReportException.ofStatus(answer.statusCode);
    return switch (jsonDecode(await utf8.decodeStream(answer))) {
      {'number': final String number} => number,
      _ => throw const ReportException('refused'),
    };
  }
}
