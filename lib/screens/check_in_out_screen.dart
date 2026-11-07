import 'package:flutter/material.dart';
import '../models/field_event_queue_item.dart';
import '../services/field_event_service.dart';
import '../theme/app_theme.dart';

/// Lets the current enumerator self-report a field check-in/check-out
/// (POST /field-events/check-in|check-out), which drives the admin panel's
/// Enumerator Monitoring "Field Status" column and activity timeline.
///
/// Check-in attempts a best-effort GPS capture (permission denial or a
/// failed fix never blocks the check-in - see GpsService/FieldEventService
/// for the tolerant handling); check-out never attempts GPS at all,
/// matching the backend's explicit contract.
///
/// Works offline: if the live call fails, the local status still flips
/// immediately and the event is queued for retry (mirrors the farmer
/// registration offline-sync pattern) - so field staff are never blocked
/// from checking in/out just because they have no signal at that moment.
class CheckInOutScreen extends StatefulWidget {
  const CheckInOutScreen({super.key});

  @override
  State<CheckInOutScreen> createState() => _CheckInOutScreenState();
}

class _CheckInOutScreenState extends State<CheckInOutScreen> {
  final FieldEventService _fieldEventService = FieldEventService();
  FieldEventType? _status;
  bool _isLoading = true;
  bool _isSubmitting = false;
  int _pendingCount = 0;
  String? _message;
  bool _messageIsError = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _isLoading = true);
    final status = await _fieldEventService.getStatus();
    final pending = await _fieldEventService.pendingCount();
    if (mounted) {
      setState(() {
        _status = status;
        _pendingCount = pending;
        _isLoading = false;
      });
    }
  }

  bool get _isCheckedIn => _status == FieldEventType.checkIn;

  Future<void> _handleCheckIn() async {
    setState(() {
      _isSubmitting = true;
      _message = null;
    });
    try {
      await _fieldEventService.checkIn();
      if (!mounted) return;
      setState(() {
        _message = 'Checked in successfully.';
        _messageIsError = false;
      });
    } finally {
      await _load();
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _handleCheckOut() async {
    setState(() {
      _isSubmitting = true;
      _message = null;
    });
    try {
      await _fieldEventService.checkOut();
      if (!mounted) return;
      setState(() {
        _message = 'Checked out successfully.';
        _messageIsError = false;
      });
    } finally {
      await _load();
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _retrySync() async {
    setState(() => _isSubmitting = true);
    try {
      await _fieldEventService.trySyncQueue();
      if (!mounted) return;
      setState(() {
        _message = 'Sync retried.';
        _messageIsError = false;
      });
    } finally {
      await _load();
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Field Check-In / Check-Out')),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      vertical: 36,
                      horizontal: 20,
                    ),
                    decoration: BoxDecoration(
                      gradient: _isCheckedIn
                          ? AppTheme.primaryGradient
                          : const LinearGradient(
                              colors: [
                                AppTheme.textSecondary,
                                AppTheme.textMuted,
                              ],
                            ),
                      borderRadius: BorderRadius.circular(AppTheme.radiusXl),
                      boxShadow: AppTheme.elevatedShadow,
                    ),
                    child: Column(
                      children: [
                        Icon(
                          _isCheckedIn
                              ? Icons.my_location
                              : Icons.location_off_outlined,
                          size: 64,
                          color: Colors.white,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _isCheckedIn ? 'Checked In' : 'Checked Out',
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _isCheckedIn
                              ? 'Your supervisor can see you are currently active in the field.'
                              : 'Tap Check In when you start your field work.',
                          style: const TextStyle(
                            fontSize: 13,
                            color: Colors.white70,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  if (_message != null)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _messageIsError
                            ? AppTheme.dangerBg
                            : AppTheme.successBg,
                        borderRadius: BorderRadius.circular(
                          AppTheme.radiusMd,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _messageIsError
                                ? Icons.error_outline
                                : Icons.check_circle_outline,
                            color: _messageIsError
                                ? AppTheme.danger
                                : AppTheme.success,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _message!,
                              style: TextStyle(
                                color: _messageIsError
                                    ? AppTheme.danger
                                    : AppTheme.success,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _isSubmitting
                          ? null
                          : (_isCheckedIn ? _handleCheckOut : _handleCheckIn),
                      icon: _isSubmitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  Colors.white,
                                ),
                              ),
                            )
                          : Icon(
                              _isCheckedIn ? Icons.logout : Icons.login,
                            ),
                      label: Text(
                        _isCheckedIn ? 'CHECK OUT' : 'CHECK IN',
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _isCheckedIn
                            ? AppTheme.danger
                            : AppTheme.primaryGreen,
                      ),
                    ),
                  ),
                  if (_pendingCount > 0) ...[
                    const SizedBox(height: 20),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppTheme.warningBg,
                        borderRadius: BorderRadius.circular(
                          AppTheme.radiusLg,
                        ),
                        border: Border.all(color: AppTheme.warning),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.cloud_off_outlined,
                                color: AppTheme.warning,
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '$_pendingCount check-in/out event(s) '
                                  'not yet delivered to the server.',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              onPressed: _isSubmitting ? null : _retrySync,
                              child: const Text('RETRY SYNC'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}
