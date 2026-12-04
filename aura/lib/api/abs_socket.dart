// Socket.IO connection to the active ABS server.
//
// ABS pushes real-time events over Socket.IO. Aura listens for progress
// updates made by *other* clients (web app, another phone) so the UI and
// resume points stay live without polling. The client authenticates by
// emitting 'auth' with the access token after connecting.
import 'dart:async';

import 'package:socket_io_client/socket_io_client.dart' as io;

import 'models/media_progress.dart';

class AbsSocket {
  AbsSocket({required this.baseUrl});

  final String baseUrl;
  io.Socket? _socket;

  final _progressController = StreamController<MediaProgress>.broadcast();

  /// Progress updates pushed by the server (any client of this user).
  Stream<MediaProgress> get progressUpdates => _progressController.stream;

  /// Connects and authenticates. Safe to call repeatedly; reconnection is
  /// handled by socket_io_client automatically.
  ///
  /// [accessToken] is a CALLBACK, not a string, because access tokens rotate:
  /// a captured token goes stale on the next refresh, and socket.io then
  /// re-sent that dead token on every 3s reconnect forever ("Cannot validate
  /// socket - invalid token" in the server log, on repeat). Reading it at
  /// emit time means each reconnect authenticates with the live token.
  void connect(String? Function() accessToken) {
    disconnect();
    final socket = io.io(
      baseUrl,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .disableAutoConnect()
          .setReconnectionDelay(3000)
          .build(),
    );
    socket
      ..onConnect((_) {
        final token = accessToken();
        if (token != null) socket.emit('auth', token);
      })
      ..on('user_item_progress_updated', (data) {
        // Payload: { id: <progressId>, data: <MediaProgress json> }
        if (data is Map && data['data'] is Map) {
          _progressController
              .add(MediaProgress.fromJson(Map<String, dynamic>.from(data['data'] as Map)));
        }
      })
      ..connect();
    _socket = socket;
  }

  void disconnect() {
    _socket?.dispose();
    _socket = null;
  }

  void dispose() {
    disconnect();
    _progressController.close();
  }
}
