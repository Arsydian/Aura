// Server connection + login screen.
//
// First-run entry point, also reachable from the server switcher ("Add
// server"). Ghost-style inputs with a Gemini gradient underline on focus,
// per the design system's input spec.
//
// Two ways to add a server, picked at the top of the card:
//   * Audiobookshelf — server address, username and password (the original
//     flow, unchanged).
//   * AuraWeb — scan the pairing QR code from the web app (Settings →
//     Devices → Pair a device) or paste its setup string ("aura1:…").
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../api/aura_backend.dart';
import '../../api/aura_web_api.dart';
import '../../core/theme/aura_colors.dart';
import '../../core/theme/aura_typography.dart';
import '../../core/widgets/aura_background.dart';
import '../../core/widgets/frosted_container.dart';
import '../../core/widgets/gemini_gradient.dart';
import '../../core/widgets/glow_button.dart';
import '../../data/providers.dart';
import 'qr_scan_screen.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _url = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _setup = TextEditingController();
  bool _submitting = false;
  String? _error;

  /// Which kind of server is being added.
  BackendKind _mode = BackendKind.abs;

  @override
  void initState() {
    super.initState();
    // Landing here because the session expired is a re-login, not a fresh
    // setup: prefill what we still know so only the password is missing.
    if (ref.read(sessionExpiredProvider)) {
      final server = ref.read(serverRepositoryProvider).getActiveServer();
      if (server != null && server.kind == BackendKind.auraweb) {
        // A signed-out AuraWeb device re-pairs; there's nothing to prefill.
        _mode = BackendKind.auraweb;
      } else if (server != null) {
        _url.text = server.url;
        _username.text = server.username;
      }
    }
  }

  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _password.dispose();
    _setup.dispose();
    super.dispose();
  }

  /// Opens the camera to scan AuraWeb's pairing QR code, then pairs.
  Future<void> _scan() async {
    final scanned = await Navigator.of(context)
        .push<String>(MaterialPageRoute(builder: (_) => const QrScanScreen()));
    if (scanned == null || !mounted) return;
    _setup.text = scanned;
    await _pair();
  }

  /// Pairs with AuraWeb using the setup string in the field.
  Future<void> _pair() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref.read(authProvider.notifier).pairAuraWeb(_setup.text);
      final session = ref.read(authProvider);
      if (session.hasError) throw session.error!;
      if (mounted) context.go('/home');
    } catch (e) {
      setState(() => _error = _friendlyPairError(e));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// Maps pairing failures onto human messages. AuraWeb's own error
  /// messages are written for people, so they're shown when present.
  String _friendlyPairError(Object e) {
    if (e is FormatException) return e.message;
    if (e is DioException) {
      if (e.error is AuraWebServiceTokenRejected) return e.error.toString();
      final status = e.response?.statusCode;
      if (status == 401) {
        return 'That pairing code is wrong, expired or already used — make a new one in AuraWeb.';
      }
      if (status == 429) return 'Too many attempts — wait a minute and try again.';
      final body = e.response?.data;
      if (body is Map && body['error'] is Map && (body['error'] as Map)['message'] is String) {
        return (body['error'] as Map)['message'] as String;
      }
      if (status == null) {
        return 'Could not reach AuraWeb. Check your network and try again.';
      }
    }
    return 'Pairing failed. Make a new pairing code in AuraWeb and try again.';
  }

  Future<void> _connect() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref.read(authProvider.notifier).login(
            url: _url.text,
            username: _username.text.trim(),
            password: _password.text,
          );
      final session = ref.read(authProvider);
      if (session.hasError) throw session.error!;
      if (mounted) context.go('/home');
    } catch (e) {
      setState(() => _error = _friendlyError(e));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// Maps raw network/auth errors onto human messages.
  String _friendlyError(Object e) {
    final msg = e.toString();
    if (msg.contains('401') || msg.contains('Unauthorized')) {
      return 'Wrong username or password.';
    }
    if (msg.contains('SocketException') || msg.contains('connection')) {
      return 'Could not reach the server. Check the address and your network.';
    }
    return 'Connection failed. Double-check the server address.';
  }

  @override
  Widget build(BuildContext context) {
    final hasServers = ref.watch(serverRepositoryProvider).getServers().isNotEmpty;
    // Cancel only makes sense while a live session exists to go back to —
    // after an expiry there is none, and /home would just bounce back here.
    final hasSession = ref.watch(authProvider).value != null;
    final expired = ref.watch(sessionExpiredProvider);
    return Scaffold(
      body: AuraBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                // Keeps the card a comfortable width on tablets.
                constraints: const BoxConstraints(maxWidth: 420),
                child: FrostedContainer(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(child: GradientText('AURA', style: AuraTypography.headlineLg)),
                      const SizedBox(height: 4),
                      Center(
                        child: Text(
                            _mode == BackendKind.abs
                                ? 'CONNECT TO AUDIOBOOKSHELF'
                                : 'CONNECT TO AURAWEB',
                            style: AuraTypography.labelSmDim),
                      ),
                      const SizedBox(height: 20),
                      _ModePicker(
                        mode: _mode,
                        onChanged: _submitting
                            ? null
                            : (mode) => setState(() {
                                  _mode = mode;
                                  _error = null;
                                }),
                      ),
                      if (expired) ...[
                        const SizedBox(height: 24),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.lock_clock_rounded,
                                size: 18, color: AuraColors.geminiCyan),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _mode == BackendKind.auraweb
                                    ? 'This device was signed out — pair it again from AuraWeb.'
                                    : 'Session expired — please sign in again.',
                                style: AuraTypography.bodyMd
                                    .copyWith(color: AuraColors.onSurfaceVariant),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 32),
                      if (_mode == BackendKind.abs) ...[
                        _AuraField(
                          controller: _url,
                          label: 'Server address',
                          hint: 'https://abs.example.com',
                          keyboardType: TextInputType.url,
                        ),
                        const SizedBox(height: 20),
                        _AuraField(controller: _username, label: 'Username'),
                        const SizedBox(height: 20),
                        _AuraField(
                          controller: _password,
                          label: 'Password',
                          obscure: true,
                          onSubmitted: (_) => _connect(),
                        ),
                      ] else ...[
                        Text(
                          'In AuraWeb, open Settings → Devices → Pair a device. '
                          'Scan its QR code, or copy the setup string and paste it below.',
                          style: AuraTypography.bodyMd
                              .copyWith(color: AuraColors.onSurfaceVariant),
                        ),
                        const SizedBox(height: 20),
                        Center(
                          child: GhostButton(
                            label: 'Scan QR code',
                            icon: Icons.qr_code_scanner_rounded,
                            onPressed: _submitting ? null : _scan,
                          ),
                        ),
                        const SizedBox(height: 20),
                        _AuraField(
                          controller: _setup,
                          label: 'Setup string',
                          hint: 'aura1:…',
                          onSubmitted: (_) => _pair(),
                        ),
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 20),
                        Text(_error!,
                            style: AuraTypography.bodyMd.copyWith(color: AuraColors.error)),
                      ],
                      const SizedBox(height: 32),
                      _submitting
                          ? const Center(
                              child: SizedBox(
                                width: 28,
                                height: 28,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2.5, color: AuraColors.geminiCyan),
                              ),
                            )
                          : GlowButton(
                              label: _mode == BackendKind.abs ? 'Connect' : 'Pair',
                              icon: _mode == BackendKind.abs
                                  ? Icons.bolt_rounded
                                  : Icons.link_rounded,
                              expand: true,
                              onPressed: _mode == BackendKind.abs ? _connect : _pair,
                            ),
                      // Back out to the existing session when adding a server.
                      if (hasServers && hasSession) ...[
                        const SizedBox(height: 16),
                        Center(
                          child: GhostButton(
                            label: 'Cancel',
                            onPressed: () => context.canPop() ? context.pop() : context.go('/home'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Two-way pill toggle choosing which kind of server to add.
class _ModePicker extends StatelessWidget {
  const _ModePicker({required this.mode, required this.onChanged});

  final BackendKind mode;
  final ValueChanged<BackendKind>? onChanged;

  @override
  Widget build(BuildContext context) {
    Widget option(BackendKind value, String label) {
      final selected = mode == value;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onChanged == null ? null : () => onChanged!(value),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              color: selected ? AuraColors.chipFill(AuraColors.geminiCyan) : null,
              border: Border.all(
                color: selected ? AuraColors.geminiCyan : AuraColors.outlineVariant,
                width: selected ? 1 : 0.5,
              ),
            ),
            child: Text(
              label,
              style: AuraTypography.labelMd.copyWith(
                  color: selected ? AuraColors.geminiCyan : AuraColors.silverText),
            ),
          ),
        ),
      );
    }

    return Row(children: [
      option(BackendKind.abs, 'Audiobookshelf'),
      const SizedBox(width: 8),
      option(BackendKind.auraweb, 'AuraWeb'),
    ]);
  }
}

/// Ghost-style text field: no fill, hairline underline that becomes a
/// Gemini gradient when focused (approximated with the cyan accent).
class _AuraField extends StatelessWidget {
  const _AuraField({
    required this.controller,
    required this.label,
    this.hint,
    this.obscure = false,
    this.keyboardType,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final bool obscure;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboardType,
      onSubmitted: onSubmitted,
      autocorrect: false,
      style: AuraTypography.bodyMd,
      cursorColor: AuraColors.geminiCyan,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: AuraTypography.labelMd.copyWith(color: AuraColors.onSurfaceVariant),
        hintStyle: AuraTypography.bodyMd.copyWith(color: AuraColors.outlineVariant),
        enabledBorder: const UnderlineInputBorder(
          borderSide: BorderSide(color: AuraColors.outlineVariant),
        ),
        focusedBorder: const UnderlineInputBorder(
          borderSide: BorderSide(color: AuraColors.geminiCyan, width: 1.5),
        ),
      ),
    );
  }
}
