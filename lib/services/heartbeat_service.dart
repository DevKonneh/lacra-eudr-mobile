import 'dart:async' show Timer, unawaited;
import 'dart:math';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:shared_preferences/shared_preferences.dart';
import 'api_service.dart';
import 'auth_service.dart';

/// Mobile counterpart to the admin panel's Layout.tsx heartbeat sender
/// (POST /monitoring/heartbeat), so a logged-in enumerator's device shows
/// up correctly in the "User Activity" Online/Idle/Offline view.
///
/// Mobile has no literal browser tabs, so [tabId] is instead a stable
/// per-app-install session identifier, generated once and persisted in
/// shared_preferences (device-wide, not per-user - a session id surviving
/// a logout/login on the same device/install is harmless, since the
/// backend keys each UserSession row on (userId, tabId) together, not
/// tabId alone).
///
/// Unlike the web app (which distinguishes a background tab the user
/// hasn't touched from one they're actively looking at via click/keydown/
/// scroll listeners), this service simplifies "interacted" to "the app is
/// currently in the foreground" (AppLifecycleState.resumed) - fine-grained
/// gesture tracking isn't attempted, since a resumed mobile app is already
/// a much stronger signal of active use than a merely-open browser tab.
/// Heartbeats are only sent while resumed; nothing is sent while
/// backgrounded, so the device will naturally age into Idle/Offline on the
/// backend once the app is no longer in the foreground.
class HeartbeatService {
  static const Duration interval = Duration(seconds: 30);
  static const String _tabIdKey = 'monitoring_tab_id';

  final ApiService _apiService = ApiService();
  final AuthService _authService = AuthService();

  Timer? _timer;
  String? _tabId;

  static void _log(String message) {
    if (kDebugMode) {
      // ignore: avoid_print
      print('[Heartbeat] $message');
    }
  }

  Future<String> _getOrCreateTabId() async {
    if (_tabId != null) return _tabId!;
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_tabIdKey);
    if (id == null) {
      id =
          'mobile_${DateTime.now().microsecondsSinceEpoch}_'
          '${Random().nextInt(1 << 32)}';
      await prefs.setString(_tabIdKey, id);
    }
    _tabId = id;
    return id;
  }

  Future<void> _sendOnce() async {
    try {
      final token = await _authService.getToken();
      if (token == null || token.isEmpty) {
        // No longer logged in (e.g. user logged out while the periodic
        // timer was running) - stop entirely rather than keep polling
        // pointlessly until the app is backgrounded/foregrounded again.
        stop();
        return;
      }
      final tabId = await _getOrCreateTabId();
      await _apiService.sendHeartbeat(
        tabId: tabId,
        interacted: true,
        authToken: token,
      );
    } catch (e) {
      // Best-effort - a missed heartbeat only delays this device's
      // presence refreshing on the admin panel, never a fatal app error.
      _log('Heartbeat failed (non-fatal): $e');
    }
  }

  /// Starts sending heartbeats immediately, then every [interval] while
  /// the app remains in the foreground. Safe to call multiple times (e.g.
  /// every time the app resumes) - restarts cleanly from scratch.
  void start() {
    stop();
    unawaited(_sendOnce());
    _timer = Timer.periodic(interval, (_) => _sendOnce());
    _log('Started (every ${interval.inSeconds}s)');
  }

  /// Stops sending heartbeats (e.g. app backgrounded or logged out).
  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
