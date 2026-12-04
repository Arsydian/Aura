// Tests for the duration/percent formatters used across the UI.
import 'package:aura/core/utils/formatters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('formatClock', () {
    expect(formatClock(Duration.zero), '0:00');
    expect(formatClock(const Duration(seconds: 61)), '1:01');
    expect(formatClock(const Duration(minutes: 59, seconds: 59)), '59:59');
    expect(formatClock(const Duration(hours: 1)), '1:00:00');
    expect(formatClock(const Duration(hours: 12, minutes: 3, seconds: 4)), '12:03:04');
  });

  test('formatHoursMinutes', () {
    expect(formatHoursMinutes(const Duration(minutes: 42)), '42m');
    expect(formatHoursMinutes(const Duration(hours: 12, minutes: 41)), '12h 41m');
    expect(formatHoursMinutes(Duration.zero), '0m');
  });

  test('formatPercent clamps to 0..100', () {
    expect(formatPercent(0.425), '43%');
    expect(formatPercent(-0.2), '0%');
    expect(formatPercent(1.7), '100%');
  });
}
