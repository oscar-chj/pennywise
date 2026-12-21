const FACTORS = [1, 10, 100, 1000, 10000];

/// Money and quantity rounding to the column precision (numeric(12,2) /
/// numeric(12,4)). Representation, not repair: the value is not clamped.
export function round(value: number, decimals: 2 | 4): number {
  const factor = FACTORS[decimals];
  return Math.round((value + Number.EPSILON) * factor) / factor;
}
