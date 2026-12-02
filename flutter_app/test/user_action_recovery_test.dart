import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:king/src/controller/king_controller.dart';
import 'package:king/src/services/king_api_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

RoomSnapshot room(String id, {bool submitted = false}) => RoomSnapshot(
      id: id,
      code: 'ab7x',
      groupName: 'Group $id',
      topic: 'Topic $id',
      memberLimit: 2,
      memberCount: 2,
      submittedCount: submitted ? 1 : 0,
      status: 'collecting',
      isOwner: true,
      hasSubmitted: submitted,
      opinions: [],
    );

class RecoveryApi extends KingApiService {
  RecoveryApi()
      : super(
            supabase: SupabaseClient('http://localhost', 'test',
                authOptions: const AuthClientOptions(autoRefreshToken: false)));
  Completer<RoomSnapshot>? pendingOpen;
  Completer<RoomSnapshot>? pendingCreate;
  Completer<RoomSnapshot>? pendingSubmission;
  bool serverSubmitted = false;
  bool failReconciliation = false;
  int submissions = 0;
  int saves = 0;
  @override
  Future<RoomSnapshot> getRoom(String id) async {
    if (failReconciliation) throw const KingApiException('offline');
    return pendingOpen != null
        ? await pendingOpen!.future
        : room(id, submitted: serverSubmitted);
  }

  @override
  Future<RoomSnapshot> createRoom(
          {required String groupName,
          required String topic,
          required int memberLimit,
          String kingPersonality = 'wise'}) =>
      pendingCreate!.future;
  @override
  Future<RoomSnapshot> submitOpinion(String id, String text) async {
    submissions++;
    if (pendingSubmission != null) return await pendingSubmission!.future;
    if (serverSubmitted) throw const KingApiException('already submitted');
    saves++;
    serverSubmitted = true;
    throw const KingApiException('response lost after commit');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      'abandoned room response cannot resurrect old state or overwrite new input',
      () async {
    final api = RecoveryApi()..pendingOpen = Completer<RoomSnapshot>();
    final c = KingController(api: api);
    final pending = c.openRoom('old');
    c.reset();
    c.updateTopic('New input');
    api.pendingOpen!.complete(room('old'));
    expect(await pending, isFalse);
    expect(c.roomId, isNull);
    expect(c.topic, 'New input');
    c.dispose();
  });
  test(
      'old completion does not unlock a newer request or clear its error state',
      () async {
    final api = RecoveryApi()..pendingOpen = Completer<RoomSnapshot>();
    final c = KingController(api: api);
    final old = c.openRoom('old');
    c.reset();
    api.pendingCreate = Completer<RoomSnapshot>();
    final fresh = c.createRoom();
    api.pendingOpen!.completeError(const KingApiException('old failure'));
    expect(await old, isFalse);
    expect(c.isRoomBusy, isTrue);
    expect(c.roomError, isNull);
    api.pendingCreate!.complete(room('new'));
    expect(await fresh, isTrue);
    expect(c.roomId, 'new');
    expect(c.isRoomBusy, isFalse);
    c.dispose();
  });
  test('lost submission acknowledgement reconciles without another write',
      () async {
    final api = RecoveryApi();
    final c = KingController(api: api);
    await c.openRoom('room');
    c.updateOpinion('This is a long enough opinion.');
    await c.submitOpinion();
    expect(c.hasSubmitted, isTrue);
    expect(c.opinion, isEmpty); // Do not label an unverified local draft as saved.
    expect(c.roomError, isNull);
    await c.submitOpinion();
    expect(api.submissions, 1);
    expect(api.saves, 1);
    c.dispose();
  });
  test('offline reconciliation can be retried later without duplicate storage',
      () async {
    final api = RecoveryApi();
    final c = KingController(api: api);
    await c.openRoom('room');
    api.failReconciliation = true;
    c.updateOpinion('This is a long enough opinion.');
    await c.submitOpinion();
    expect(c.hasSubmitted, isFalse);
    expect(c.roomError, isNotNull);
    expect(c.isRoomBusy, isFalse);
    api.failReconciliation = false;
    await c.submitOpinion();
    expect(c.hasSubmitted, isTrue);
    expect(api.saves, 1);
    c.dispose();
  });
  test('an old submission cannot enter a new room after reset', () async {
    final api = RecoveryApi();
    final c = KingController(api: api);
    await c.openRoom('old');
    c.updateOpinion('This is a long enough opinion.');
    api.pendingOpen = Completer<RoomSnapshot>();
    final submitting = c.submitOpinion();
    c.reset();
    api.pendingOpen!.complete(room('old', submitted: true));
    await submitting;
    expect(c.roomId, isNull);
    expect(c.hasSubmitted, isFalse);
    c.dispose();
  });
  test('editing while a submit is pending does not display unsaved edits as the saved opinion', () async {
    final api = RecoveryApi()..pendingSubmission = Completer<RoomSnapshot>();
    final c = KingController(api: api);
    await c.openRoom('room');
    c.updateOpinion('Original submitted opinion.');
    final pending = c.submitOpinion();
    c.updateOpinion('Changed while the request was running.');
    api.pendingSubmission!.complete(room('room', submitted: true));
    await pending;
    expect(c.opinion, 'Original submitted opinion.');
    expect(c.hasSubmitted, isTrue);
    c.dispose();
  });

  test('emoji validation counts Unicode code points, not UTF-16 units', () {
    final c = KingController(api: RecoveryApi());
    c.updateOpinion('😀' * 5);
    expect(c.opinionLength, 5);
    expect(c.validOpinion, isFalse);
    c.updateOpinion('😀' * 10);
    expect(c.validOpinion, isTrue);
    c.updateOpinion('😀' * 301);
    expect(c.validOpinion, isFalse);
    c.dispose();
  });
  test(
      'HTTP timeout releases busy state and ignores a late successful response',
      () async {
    final token = 'e30.${base64Url.encode(utf8.encode(jsonEncode({
              'sub': 'guest',
              'exp': DateTime.now()
                      .add(const Duration(hours: 1))
                      .millisecondsSinceEpoch ~/
                  1000,
            }))).replaceAll('=', '')}.signature';
    final client = SupabaseClient(
      'https://example.supabase.co',
      'public',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async => http.Response(
          jsonEncode({
            'access_token': token,
            'refresh_token': 'refresh',
            'expires_in': 3600,
            'token_type': 'bearer',
            'user': {
              'id': 'guest',
              'aud': 'authenticated',
              'role': 'authenticated',
              'created_at': '2026-12-02T00:00:00Z',
              'app_metadata': {},
              'user_metadata': {}
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
          request: request)),
    );
    addTearDown(client.dispose);
    await client.auth.signInAnonymously();
    final pending = Completer<http.Response>();
    final c = KingController(
        api: KingApiService(
            supabase: client,
            requestTimeout: const Duration(milliseconds: 10),
            httpClient: MockClient((_) => pending.future)));
    expect(await c.openRoom('room'), isFalse);
    expect(c.isRoomBusy, isFalse);
    expect(c.roomError, 'ui:requestTimeout');
    pending.complete(http.Response(
        jsonEncode({
          'room': {'id': 'room', 'code': 'ab7x'}
        }),
        200));
    await Future<void>.delayed(Duration.zero);
    expect(c.roomId, isNull);
    c.dispose();
  });
}
