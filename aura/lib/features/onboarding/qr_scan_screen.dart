// Full-screen QR scanner for AuraWeb pairing.
//
// Scans the code AuraWeb shows under Settings → Devices → Pair a device and
// pops with its setup string ("aura1:…"). Any other QR code is ignored with
// a hint, so a stray code in frame can't end the scan. Camera permission is
// requested by mobile_scanner itself on first use.
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../api/aura_web_api.dart';
import '../../core/theme/aura_colors.dart';
import '../../core/theme/aura_typography.dart';

class QrScanScreen extends StatefulWidget {
  const QrScanScreen({super.key});

  @override
  State<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends State<QrScanScreen> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _done = false;
  String? _hint;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue?.trim();
      if (value == null || value.isEmpty) continue;
      if (value.startsWith(AuraWebSetup.prefix)) {
        _done = true;
        Navigator.of(context).pop(value);
        return;
      }
      setState(() => _hint = 'That QR code isn’t an AuraWeb pairing code.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AuraColors.deepCanvas,
      appBar: AppBar(title: Text('Scan pairing code', style: AuraTypography.titleMd)),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(controller: _controller, onDetect: _onDetect),
          // Viewfinder frame.
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AuraColors.geminiCyan, width: 2),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 48,
            child: Text(
              _hint ??
                  'In AuraWeb, open Settings → Devices → Pair a device and point the camera at the QR code.',
              textAlign: TextAlign.center,
              style: AuraTypography.bodyMd.copyWith(color: AuraColors.silverText),
            ),
          ),
        ],
      ),
    );
  }
}
