import 'dart:convert';

import 'package:rife_panel/src/model/action.dart';
import 'package:rife_panel/src/ports/reports.dart';

class MemoryReports implements Reports {
  final List<Json> sent = [];
  final List<Json> speeds = [];

  /// Why the next one does not arrive.
  String? failure;

  @override
  Future<String> send(String report, {bool speed = false}) async {
    if (failure case final code?) throw ReportException(code);
    (speed ? speeds : sent).add(jsonDecode(report) as Json);
    return 'K7Q2MX';
  }
}
