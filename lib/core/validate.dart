import 'failures.dart';

/// Local checks mirroring the CHECK constraints in the migrations, so an
/// invalid row fails before it is written instead of after a round trip.

String requireText(String value, {required String field, required int max}) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) throw ValidationFailure('$field must not be empty');
  if (trimmed.length > max) {
    throw ValidationFailure('$field must be at most $max characters');
  }
  return trimmed;
}

void requirePositive(int cents, String field) {
  if (cents <= 0) throw ValidationFailure('$field must be greater than zero');
}

void requireNonNegative(int cents, String field) {
  if (cents < 0) throw ValidationFailure('$field must not be negative');
}

void requireRange(
  int value, {
  required int min,
  required int max,
  required String field,
}) {
  if (value < min || value > max) {
    throw ValidationFailure('$field must be between $min and $max');
  }
}

void requireNote(String? note) {
  if (note != null && note.length > 500) {
    throw const ValidationFailure('note must be at most 500 characters');
  }
}

/// `numeric(12,4)` in Postgres, so more than 4 decimal places would be rounded
/// away. Weights are the reason the scale is not 3.
void requireQuantity(double? value) {
  if (value == null) return;
  if (!value.isFinite || value <= 0) {
    throw const ValidationFailure('quantity must be greater than zero');
  }
  final scaled = value * 10000;
  if ((scaled - scaled.round()).abs() > 1e-6) {
    throw const ValidationFailure(
      'quantity must have at most 4 decimal places',
    );
  }
}

String requireCurrency(String value) {
  final currency = value.trim().toUpperCase();
  if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
    throw const ValidationFailure('currency must be a 3-letter code');
  }
  return currency;
}

String requireHexColor(String value) {
  final color = value.trim();
  if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color)) {
    throw const ValidationFailure('color must look like #RRGGBB');
  }
  return color;
}

void requireFirstOfMonth(DateTime month) {
  if (month.day != 1) {
    throw const ValidationFailure('month must be the first day of the month');
  }
}
