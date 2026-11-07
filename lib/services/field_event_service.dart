import 'dart:async' show unawaited;
import 'dart:convert';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/field_event_queue_item.dart';
import 'api_service.dart';
import 'auth_service.dart';
import 'gps_service.dart';

/// Handles self-reported field check-in/check-out for the current
/// enumerator, backed by POST /field-events/check-in and /check-out.
///
/// Mirrors OfflineSyncService's architecture on purpose:
///   - Per-logged-in-user shared_preferences scoping (same reasoning as
///     OfflineSyncService: multiple inspectors can share one device/app
///     install, and this data must not leak between accounts).
///   - The live API call is always attempted first; if it fails for any
///     reason (no connectivity, timeout, server error), the action is
///     still applied OPTIMISTICALLY to local state (the enumerator's
///     device-side "I'm checked in/out" status flips immediately,
///     regardless of connectivity) and the event is queued locally for a
///     later retry - exactly like a farmer registration being queued when
///     a live submission fails.
///   - The queued [FieldEventQueueItem.eventId] is stable and resent
///     unchanged on every retry, so the backend's (enumeratorId, eventId)
///     unique index makes a retried check-in/out a safe no-op rather than
///     a duplicate.
///
/// GPS handling follows the backend's explicit contract: check-in uses
/// [GpsService] best-effort (a denied permission or failed read simply
/// means the check-in is sent/queued without coordinates - it must never
/// block or fail the check-in itself); check-out never attempts a GPS
/// read at all.
class FieldEventService {
  final ApiService _apiService = ApiService();
  final AuthService _authService = AuthService();
  final GpsService _gpsService = GpsService();

  Future<String?> _currentUserId() async {
    final user = await _authService.getUser();
    return user?.id;
  }

  String _statusKeyFor(String? userId) => 'field_status_${userId ?? 'anon'}';
  String _queueKeyFor(String? userId) =>
      'field_event_queue_${userId ?? 'anon'}';

  static void _log(String message) {
    if (kDebugMode) {
      // ignore: avoid_print
      print('[FieldEvent] $message');
    }
  }

  String _generateEventId() =>
      'fe_${DateTime.now().microsecondsSinceEpoch}';

  /// The enumerator's last known field status on THIS device (null if they
  /// have never checked in on this device/login). Purely local - there is
  /// no GET endpoint for "my own current status", since the backend only
  /// ever receives discrete check-in/check-out events; the device's own
  /// last action is sufficient to drive the toggle UI.
  Future<FieldEventType?> getStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_statusKeyFor(await _currentUserId()));
    if (raw == null) return null;
    return raw == 'checkOut' ? FieldEventType.checkOut : FieldEventType.checkIn;
  }

  Future<void> _setStatus(FieldEventType type) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_statusKeyFor(await _currentUserId()), type.name);
  }

  Future<List<FieldEventQueueItem>> _loadQueue(
    SharedPreferences prefs,
    String key,
  ) async {
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((e) => FieldEventQueueItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      _log('Failed to decode field event queue, resetting it: $e');
      return [];
    }
  }

  Future<void> _saveQueue(
    SharedPreferences prefs,
    String key,
    List<FieldEventQueueItem> items,
  ) async {
    await prefs.setString(
      key,
      jsonEncode(items.map((i) => i.toJson()).toList()),
    );
  }

  /// Number of check-in/out events still waiting to be delivered.
  Future<int> pendingCount() async {
    final prefs = await SharedPreferences.getInstance();
    final items = await _loadQueue(prefs, _queueKeyFor(await _currentUserId()));
    return items.length;
  }

  /// Performs a check-in: best-effort GPS capture (never blocks on
  /// denial/failure), then attempts the live API call. Local status flips
  /// to checked-in immediately either way; on failure the event is queued
  /// for later retry via [trySyncQueue].
  Future<void> checkIn({String? assignmentContext}) async {
    double? lat;
    double? lng;
    double? accuracy;
    try {
      final hasPermission = await _gpsService.checkPermission();
      if (hasPermission) {
        final position = await _gpsService.getCurrentLocation();
        lat = position?.latitude;
        lng = position?.longitude;
        accuracy = position?.accuracy;
      }
    } catch (e) {
      // GPS is best-effort for check-in - permission denial or a failed
      // fix must never block the check-in itself, it's simply sent/queued
      // without coordinates.
      _log('Check-in proceeding without GPS: $e');
    }

    final eventId = _generateEventId();
    final capturedAt = DateTime.now();

    await _performAndQueueOnFailure(
      eventId: eventId,
      type: FieldEventType.checkIn,
      latitude: lat,
      longitude: lng,
      gpsAccuracyM: accuracy,
      capturedAt: capturedAt,
      assignmentContext: assignmentContext,
    );

    await _setStatus(FieldEventType.checkIn);
  }

  /// Performs a check-out. Deliberately never attempts a GPS read - the
  /// backend ignores any GPS fields on a check-out anyway.
  Future<void> checkOut({String? assignmentContext}) async {
    final eventId = _generateEventId();
    final capturedAt = DateTime.now();

    await _performAndQueueOnFailure(
      eventId: eventId,
      type: FieldEventType.checkOut,
      capturedAt: capturedAt,
      assignmentContext: assignmentContext,
    );

    await _setStatus(FieldEventType.checkOut);
  }

  /// Shared live-attempt-then-queue-on-failure logic for both checkIn()
  /// and checkOut(). Never throws - a failure here only means the event
  /// sits in the local queue for later retry, it must not surface as an
  /// error to the UI (the local status change itself always "succeeds"
  /// from the enumerator's point of view).
  Future<void> _performAndQueueOnFailure({
    required String eventId,
    required FieldEventType type,
    double? latitude,
    double? longitude,
    double? gpsAccuracyM,
    required DateTime capturedAt,
    String? assignmentContext,
  }) async {
    final token = await _authService.getToken();
    try {
      if (type == FieldEventType.checkIn) {
        await _apiService.checkIn(
          eventId: eventId,
          latitude: latitude,
          longitude: longitude,
          gpsAccuracyM: gpsAccuracyM,
          capturedAt: capturedAt,
          assignmentContext: assignmentContext,
          authToken: token,
        );
      } else {
        await _apiService.checkOut(
          eventId: eventId,
          capturedAt: capturedAt,
          assignmentContext: assignmentContext,
          authToken: token,
        );
      }
      _log('${type.name} delivered immediately ($eventId)');
    } catch (e) {
      _log('${type.name} failed, queuing for retry ($eventId): $e');
      final prefs = await SharedPreferences.getInstance();
      final key = _queueKeyFor(await _currentUserId());
      final items = await _loadQueue(prefs, key);
      items.add(
        FieldEventQueueItem(
          eventId: eventId,
          type: type,
          latitude: latitude,
          longitude: longitude,
          gpsAccuracyM: gpsAccuracyM,
          capturedAt: capturedAt,
          assignmentContext: assignmentContext,
          lastError: e.toString().replaceAll('Exception: ', ''),
        ),
      );
      await _saveQueue(prefs, key, items);
    }
  }

  /// Retries every queued check-in/check-out event. Successfully delivered
  /// events are removed from the queue; failed ones stay with an updated
  /// retryCount/lastError. Safe to call opportunistically (e.g. on app
  /// start, on connectivity restore, or from a periodic timer) since each
  /// retry reuses the same stable eventId and is therefore a safe no-op if
  /// an earlier attempt actually did reach the server.
  Future<void> trySyncQueue() async {
    final prefs = await SharedPreferences.getInstance();
    final key = _queueKeyFor(await _currentUserId());
    final items = await _loadQueue(prefs, key);
    if (items.isEmpty) return;

    final token = await _authService.getToken();
    final List<FieldEventQueueItem> remaining = [];

    for (final item in items) {
      try {
        if (item.type == FieldEventType.checkIn) {
          await _apiService.checkIn(
            eventId: item.eventId,
            latitude: item.latitude,
            longitude: item.longitude,
            gpsAccuracyM: item.gpsAccuracyM,
            capturedAt: item.capturedAt,
            assignmentContext: item.assignmentContext,
            authToken: token,
          );
        } else {
          await _apiService.checkOut(
            eventId: item.eventId,
            capturedAt: item.capturedAt,
            assignmentContext: item.assignmentContext,
            authToken: token,
          );
        }
        _log('Retried ${item.type.name} delivered (${item.eventId})');
      } catch (e) {
        item.retryCount += 1;
        item.lastError = e.toString().replaceAll('Exception: ', '');
        remaining.add(item);
        _log('Retry failed for ${item.type.name} (${item.eventId}): $e');
      }
    }

    await _saveQueue(prefs, key, remaining);
  }

  /// Fire-and-forget convenience for callers that just want to kick off a
  /// background retry without awaiting it (e.g. on dashboard load).
  void trySyncQueueInBackground() {
    unawaited(trySyncQueue());
  }
}
