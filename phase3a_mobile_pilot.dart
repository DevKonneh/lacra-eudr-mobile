// Standalone synthetic test harness: NEVER build into the production app.
// dart run phase3a_mobile_pilot.dart --dry-run
// Live smoke: use a short-lived synthetic JWT and stage gate from operator's
// local environment, never --dart-define, source code, or mobile release.
// No real farmer records, production URL, photos, or credentials in this file.
import 'dart:convert';
import 'dart:io';
import 'lib/models/pending_sync_item.dart';
const stage = 'https://lacra-cmis-stage-api.onrender.com';
const fixture = {
  'mode': 'synthetic-only',
  'clientRecordId': 'phase3a-synthetic-offline-001',
  'farmer': {
    'firstName': 'PHASE3A SYNTHETIC', 'lastName': 'FARMER',
    'phoneNumber': 'TEST-NOT-A-PHONE', 'consent': false,
  },
  'farms': [
    {'clientFarmId': 'phase3a-cocoa-001', 'name': 'PHASE3A SYNTHETIC COCOA', 'commodityCode': '1801'},
    {'clientFarmId': 'phase3a-coffee-001', 'name': 'PHASE3A SYNTHETIC COFFEE', 'commodityCode': '0901'},
  ],
};
const expectedDigest = 'c17738f412f5050e983295184ef10f838e074cf4d88646c63a6974b7af327c95';
void require(bool test, String code) { if (!test) throw StateError(code); }
Future<Map<String,dynamic>> sync(HttpClient c, String gate, String jwt, String body) async {
  final req = await c.postUrl(Uri.parse('$stage/stage/phase3a/offline-sync')).timeout(const Duration(seconds: 90));
  req.followRedirects = false;
  req.headers.contentType = ContentType.json;
  req.headers.set('X-LACRA-Stage-Key', gate);
  req.headers.set('Authorization', 'Bearer $jwt');
  req.write(body);
  final res = await req.close().timeout(const Duration(seconds: 90));
  require(res.statusCode == 200, 'STAGING_HTTP_${res.statusCode}');
  final response = await res.transform(utf8.decoder).join();
  final result = jsonDecode(response) as Map<String,dynamic>;
  require(result['digest'] == expectedDigest, 'CANONICAL_IDENTITY_CHANGED');
  require(result['manifest']['clientRecordId'] == fixture['clientRecordId'], 'CLIENT_ID_MISMATCH');
  require(result['manifest']['mode'] == 'synthetic-only', 'WRONG_MODE');
  return result;
}
Future<void> main(List<String> args) async {
  require(args.length == 1 && ['--dry-run','--live-synthetic'].contains(args[0]),'EXPLICIT_MODE_REQUIRED');
  // Exercise the actual mobile queue model, round-tripping its persisted
  // JSON exactly as SharedPreferences does without touching any device data.
  final item = PendingSyncItem(
    id: fixture['clientRecordId'] as String,
    farmer: Map<String,dynamic>.from(fixture['farmer'] as Map),
    farms: (fixture['farms'] as List).map((f) => Map<String,dynamic>.from(f as Map)).toList(),
    createdAt: DateTime.utc(2026,12,26),
  );
  final serialized = jsonEncode(item.toJson());
  final saved = PendingSyncItem.fromJson(jsonDecode(serialized) as Map<String,dynamic>);
  require(saved.id == item.id && saved.createdAt == item.createdAt,'OFFLINE_ID_NOT_PERSISTED');
  final queue = jsonEncode({'mode':'synthetic-only','clientRecordId':saved.id,
    'farmer':saved.farmer,'farms':saved.farms});
  require(queue == jsonEncode(fixture),'QUEUE_REPLAY_PAYLOAD_CHANGED');
  if (args[0] == '--dry-run') {
    stdout.writeln('PHASE3A MOBILE FIXTURE CHECK PASS');
    return;
  }
  final gate = Platform.environment['LACRA_STAGE_GATE_KEY'] ?? '';
  final jwt = Platform.environment['LACRA_SYNTHETIC_JWT'] ?? '';
  require(gate.isNotEmpty && jwt.isNotEmpty,'SYNTHETIC_CREDENTIALS_REQUIRED');
  final c = HttpClient()..connectionTimeout=const Duration(seconds: 90);
  try {
    final first = await sync(c,gate,jwt,queue);
    final second = await sync(c,gate,jwt,queue);
    require(second['replayed'] == true && jsonEncode(first['manifest']) == jsonEncode(second['manifest']), 'REPLAY_CONFLICT');
    stdout.writeln('MOBILE PHASE3A REPLAY VERIFIED: $expectedDigest');
  } finally { c.close(force:true); }
}
