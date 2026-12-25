@TestOn('browser')
library;

// flutter test --platform chrome test/web

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter_test/flutter_test.dart';
import 'package:rife_panel/src/ports/reports.dart';
import 'package:rife_panel/src/web/web_log.dart';
import 'package:rife_panel/src/web/web_reports.dart';
import 'package:web/web.dart';

void main() {
  late JSAny fetch;
  setUp(() => fetch = globalContext['fetch']!);
  tearDown(() => globalContext['fetch'] = fetch);

  String? got;
  void answers(int status, String text) => globalContext['fetch'] = ((JSAny _, RequestInit init) {
    Future<Response> answer() async {
      final body = Blob([init.body! as JSArrayBuffer].toJS).stream();
      final plain = body.pipeThrough(DecompressionStream('gzip') as ReadableWritablePair);
      got = (await Response(plain).text().toDart).toDart;
      return Response(text.toJS, ResponseInit(status: status));
    }

    return answer().toJS;
  }).toJS;
  Matcher failsWith(String code) => throwsA(isA<ReportException>().having((e) => e.code, 'code', code));

  test('a report goes packed, and its number comes back', () async {
    answers(200, '{"number": "K7Q2MX"}');
    expect(await const WebReports('/report').send('{"said": "画面"}'), 'K7Q2MX');
    expect(got, '{"said": "画面"}');
  });

  test('why one does not arrive', () async {
    answers(429, '{}');
    await expectLater(const WebReports('/report').send('{}'), failsWith('busy'));
    answers(400, '{}');
    await expectLater(const WebReports('/report').send('{}'), failsWith('refused'));
    globalContext['fetch'] = fetch;
    await expectLater(const WebReports('http://127.0.0.1:1/report').send('{}'), failsWith('no_connection'));
  });

  test('the log outlives the page and stays small', () {
    window.localStorage.removeItem('log-test');
    final log = WebLog('log-test');
    for (var i = 0; i < 20000; i++) {
      log.add('line $i\n');
    }
    final kept = WebLog('log-test').read();
    expect(kept, allOf(endsWith('line 19999\n'), startsWith('line ')));
    expect(kept.length, inInclusiveRange(40000, 100000));
  });
}
