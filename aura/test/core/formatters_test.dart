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

  group('formatRelativeTime', () {
    final now = DateTime(2026, 12, 21, 12, 0);

    test('just now for recent timestamps and minor future skew', () {
      expect(
        formatRelativeTime(now.subtract(const Duration(seconds: 30)).millisecondsSinceEpoch, now: now),
        'just now',
      );
      expect(
        formatRelativeTime(now.add(const Duration(seconds: 15)).millisecondsSinceEpoch, now: now),
        'just now',
      );
    });

    test('minutes, hours, and days ago', () {
      expect(
        formatRelativeTime(now.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch, now: now),
        '5m ago',
      );
      expect(
        formatRelativeTime(now.subtract(const Duration(hours: 3)).millisecondsSinceEpoch, now: now),
        '3h ago',
      );
      expect(
        formatRelativeTime(now.subtract(const Duration(days: 2)).millisecondsSinceEpoch, now: now),
        '2d ago',
      );
    });

    test('YYYY-MM-DD once at least a week old', () {
      final old = DateTime(2026, 12, 10, 9, 30);
      expect(formatRelativeTime(old.millisecondsSinceEpoch, now: now), '2026-12-10');
      expect(
        formatRelativeTime(now.subtract(const Duration(days: 7)).millisecondsSinceEpoch, now: now),
        '2026-12-14',
      );
    });
  });
}
