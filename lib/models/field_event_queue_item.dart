/// Represents a single check-in or check-out action captured locally,
/// pending delivery to the backend's `/field-events/check-in|check-out`
/// endpoints (see FieldEventService).
///
/// Mirrors PendingSyncItem's conventions deliberately, so the two offline
/// queues behave consistently for anyone reading this codebase:
///   - [eventId] is a stable, client-generated id, created ONCE and never
///     changed afterwards - it doubles as the backend's idempotency key
///     (the unique (enumeratorId, eventId) index), so resending the same
///     queued item after a failed/timed-out attempt is always a safe
///     no-op rather than a duplicate check-in/out.
///   - [capturedAt] is the device's own clock at the moment the enumerator
///     tapped the action, not when it is eventually delivered - the
///     backend orders "latest event" by this field, never by its own
///     receipt time, so a delayed offline upload can never be mistaken
///     for newer activity than it actually was.
enum FieldEventType { checkIn, checkOut }

String _typeToString(FieldEventType type) => type.name;

FieldEventType _typeFromString(String? raw) {
  switch (raw) {
    case 'checkOut':
      return FieldEventType.checkOut;
    case 'checkIn':
    default:
      return FieldEventType.checkIn;
  }
}

class FieldEventQueueItem {
  final String eventId;
  final FieldEventType type;
  final double? latitude;
  final double? longitude;
  final double? gpsAccuracyM;
  final DateTime capturedAt;
  final String? assignmentContext;
  int retryCount;
  String? lastError;

  FieldEventQueueItem({
    required this.eventId,
    required this.type,
    this.latitude,
    this.longitude,
    this.gpsAccuracyM,
    required this.capturedAt,
    this.assignmentContext,
    this.retryCount = 0,
    this.lastError,
  });

  factory FieldEventQueueItem.fromJson(Map<String, dynamic> json) {
    return FieldEventQueueItem(
      eventId: json['eventId'] as String,
      type: _typeFromString(json['type'] as String?),
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      gpsAccuracyM: (json['gpsAccuracyM'] as num?)?.toDouble(),
      capturedAt: DateTime.parse(json['capturedAt'] as String),
      assignmentContext: json['assignmentContext'] as String?,
      retryCount: json['retryCount'] as int? ?? 0,
      lastError: json['lastError'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'eventId': eventId,
      'type': _typeToString(type),
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
      if (gpsAccuracyM != null) 'gpsAccuracyM': gpsAccuracyM,
      'capturedAt': capturedAt.toIso8601String(),
      if (assignmentContext != null) 'assignmentContext': assignmentContext,
      'retryCount': retryCount,
      if (lastError != null) 'lastError': lastError,
    };
  }
}
