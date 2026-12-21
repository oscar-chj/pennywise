import 'package:flutter_test/flutter_test.dart';
import 'package:pennywise/core/codecs.dart';

void main() {
  test('centsFrom keeps integer arithmetic for Postgres numerics', () {
    expect(centsFrom('12.34'), 1234);
    expect(centsFrom('0.05'), 5);
    expect(centsFrom('-1.5'), -150);
    expect(centsFrom(12), 1200);
    expect(centsFrom(0.07), 7);
  });

  test('centsToJson is the numeric the server accepts', () {
    expect(centsToJson(1234), 12.34);
    expect(centsToJson(5), 0.05);
  });

  test('dates are UTC midnight and month keys are stable', () {
    final date = parseDate('2026-12-14');
    expect(date, DateTime.utc(2026, 12, 14));
    expect(dateOnly(date), '2026-12-14');
    expect(monthKey(DateTime.utc(2026, 12, 29)), '2026-12-01');
  });

  test('quantity rounds to the numeric(12,4) scale', () {
    expect(quantityToJson(0.345649), 0.3456);
    expect(quantityToJson(2), 2);
  });
}
