/// Why a report did not arrive: `busy` (too many of them, now), `refused` or `no_connection`.
class ReportException implements Exception {
  final String code;
  const ReportException(this.code);

  /// Of an answer that is not a number.
  ReportException.ofStatus(int status) : this(status == 429 || status == 503 ? 'busy' : 'refused');

  @override
  String toString() => code;
}

/// The computer that takes reports: server/reports.py. Nothing else of the program speaks to it.
abstract interface class Reports {
  /// Sends [report], a text of JSON, and returns the number that it is kept under, or throws a [ReportException]. [speed]: it is what a speed test found and
  /// nothing else, and is kept apart.
  Future<String> send(String report, {bool speed = false});
}
