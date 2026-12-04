// Server connection + login screen.
//
// First-run entry point, also reachable from the server switcher ("Add
// server"). Ghost-style inputs with a Gemini gradient underline on focus,
// per the design system's input spec.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/aura_colors.dart';
import '../../core/theme/aura_typography.dart';
import '../../core/widgets/aura_background.dart';
import '../../core/widgets/frosted_container.dart';
import '../../core/widgets/gemini_gradient.dart';
import '../../core/widgets/glow_button.dart';
import '../../data/providers.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _url = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // Landing here because the session expired is a re-login, not a fresh
    // setup: prefill what we still know so only the password is missing.
    if (ref.read(sessionExpiredProvider)) {
      final server = ref.read(serverRepositoryProvider).getActiveServer();
      if (server != null) {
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
    super.dispose();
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
                        child: Text('CONNECT TO AUDIOBOOKSHELF',
                            style: AuraTypography.labelSmDim),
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
                                'Session expired — please sign in again.',
                                style: AuraTypography.bodyMd
                                    .copyWith(color: AuraColors.onSurfaceVariant),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 32),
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
                              label: 'Connect',
                              icon: Icons.bolt_rounded,
                              expand: true,
                              onPressed: _connect,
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
