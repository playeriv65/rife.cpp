import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart';

import '../ports/reports.dart';

class WebReports implements Reports {
  final String _address;
  const WebReports(this._address);

  @override
  Future<String> send(String report) async {
    final Response answer;
    try {
      final packed = Blob([report.toJS].toJS).stream().pipeThrough(CompressionStream('gzip') as ReadableWritablePair);
      final body = await Response(packed).arrayBuffer().toDart;
      answer = await window
          .fetch(
            _address.toJS,
            RequestInit(
              method: 'POST',
              body: body,
              credentials: 'omit',
              headers: {'Content-Type': 'application/gzip'}.jsify()! as HeadersInit,
              signal: AbortSignal.timeout(30000),
            ),
          )
          .toDart;
    } on Object {
      throw const ReportException('no_connection');
    }
    if (!answer.ok) throw ReportException.ofStatus(answer.status);
    return switch (jsonDecode((await answer.text().toDart).toDart)) {
      {'number': final String number} => number,
      _ => throw const ReportException('refused'),
    };
  }
}
