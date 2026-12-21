import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// Client-generated id so offline inserts never clash (§6).
String newId() => _uuid.v4();

/// Parses a Postgres `numeric` (JSON int/double/string) into integer cents
/// without going through floating point for string input.
int centsFrom(Object? value) {
  if (value == null) return 0;
  if (value is int) return value * 100;
  if (value is num) return (value * 100).round();
  final raw = value.toString().trim();
  final match = RegExp(r'^(-?)(\d+)(?:\.(\d+))?$').firstMatch(raw);
  if (match == null) throw FormatException('not a decimal: $raw');
  final whole = int.parse(match.group(2)!);
  final fraction = (match.group(3) ?? '').padRight(2, '0').substring(0, 2);
  final cents = whole * 100 + int.parse(fraction);
  return match.group(1) == '-' ? -cents : cents;
}

/// Cents to the JSON number PostgREST expects for `numeric`. The server rounds
/// to its column scale, so cents stay the source of truth.
num centsToJson(int cents) => cents / 100;

String dateOnly(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

DateTime parseDate(Object value) {
  final parts = value.toString().split('T').first.split('-');
  return DateTime.utc(
    int.parse(parts[0]),
    int.parse(parts[1]),
    int.parse(parts[2]),
  );
}

String timestamp(DateTime value) => value.toUtc().toIso8601String();

DateTime parseTimestamp(Object value) =>
    DateTime.parse(value.toString()).toUtc();

/// `numeric(12,4)` quantity: JSON numbers stay doubles, but the value is
/// rounded so a floating-point artefact never reaches the server.
double quantityToJson(double value) => (value * 10000).round() / 10000;

DateTime monthStart(DateTime value) => DateTime.utc(value.year, value.month);

/// First day of the month as the `month` column is stored everywhere.
String monthKey(DateTime value) => dateOnly(monthStart(value));
