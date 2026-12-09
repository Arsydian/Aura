// Small facts about the device that only native code knows: its model name
// (what an AuraWeb listener sees on their Devices page after pairing) and its
// IANA time zone (so AuraWeb's stats days end at the listener's midnight).
//
// Served by a tiny method channel in MainActivity.kt / AppDelegate.swift
// rather than two more plugins. Every call degrades gracefully — pairing must
// never fail because a nicety is unavailable (tests, a headless engine).
import 'dart:io';

import 'package:flutter/services.dart';

abstract final class DevicePlatform {
  static const _channel = MethodChannel('org.proverbs31.aura/device');

  /// The phone's model ("Pixel 9"), or a generic name when unknown.
  static Future<String> deviceName() async {
    try {
      final model = (await _channel.invokeMethod<String>('model'))?.trim();
      if (model != null && model.isNotEmpty) return model.length > 80 ? model.substring(0, 80) : model;
    } catch (_) {}
    if (Platform.isIOS) return 'iPhone';
    if (Platform.isAndroid) return 'Android device';
    return 'Aura';
  }

  /// IANA time zone ("America/New_York"), or null when unknown. Dart's own
  /// DateTime.timeZoneName gives abbreviations ("EST"), which servers can't
  /// use for day boundaries.
  static Future<String?> timeZone() async {
    try {
      final zone = (await _channel.invokeMethod<String>('timeZone'))?.trim();
      return zone == null || zone.isEmpty ? null : zone;
    } catch (_) {
      return null;
    }
  }
}
