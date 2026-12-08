import "dart:async";
import "dart:convert";

import "package:flutter_secure_storage/flutter_secure_storage.dart";
import "package:http/http.dart" as http;
import "package:supabase_flutter/supabase_flutter.dart";

import "../config/supabase_config.dart";
import "../models/ai_verdict.dart";
import "../models/invite_code.dart";
import "../models/room_list_entry.dart";

class RoomSnapshot {
  const RoomSnapshot({
    required this.id,
    required this.code,
    required this.groupName,
    required this.topic,
    required this.memberLimit,
    required this.memberCount,
    required this.submittedCount,
    required this.status,
    required this.isOwner,
    required this.hasSubmitted,
    required this.opinions,
    this.verdict,
    this.verdictRunning = false,
    this.agendaNumber = 1,
    this.kingPersonality = "wise",
    this.finalizedAt,
  });

  final String id;
  final String code;
  final String groupName;
  final String topic;
  final String kingPersonality;
  final int memberLimit;
  final int memberCount;
  final int submittedCount;
  final String status;
  final bool isOwner;
  final bool hasSubmitted;
  final List<String> opinions;
  final AiVerdict? verdict;
  final bool verdictRunning;
  final int agendaNumber;
  final DateTime? finalizedAt;

  factory RoomSnapshot.fromJson(Map<String, dynamic> json) {
    final rawOpinions = json["opinions"];
    final rawVerdict = json["verdict"];
    return RoomSnapshot(
      finalizedAt: DateTime.tryParse(json["finalizedAt"]?.toString() ?? ""),
      kingPersonality: json["kingPersonality"]?.toString() ?? "wise",
      id: json["id"]?.toString() ?? "",
      code: json["code"]?.toString() ?? "",
      groupName: json["groupName"]?.toString() ?? "",
      topic: json["topic"]?.toString() ?? "",
      memberLimit: (json["memberLimit"] as num?)?.toInt() ?? 2,
      memberCount: (json["memberCount"] as num?)?.toInt() ?? 0,
      submittedCount: (json["submittedCount"] as num?)?.toInt() ?? 0,
      status: json["status"]?.toString() ?? "collecting",
      isOwner: json["isOwner"] == true,
      hasSubmitted: json["hasSubmitted"] == true,
      opinions: rawOpinions is List
          ? rawOpinions.map((value) => value.toString()).toList()
          : const [],
      verdictRunning: json["verdictRunning"] == true,
      agendaNumber: (json["agendaNumber"] as num?)?.toInt() ?? 1,
      verdict: rawVerdict is Map<String, dynamic>
          ? AiVerdict.fromJson(rawVerdict)
          : null,
    );
  }
}

class KingApiService {
  KingApiService({
    SupabaseClient? supabase,
    http.Client? httpClient,
    FlutterSecureStorage? secureStorage,
  })  : _supabase = supabase ?? Supabase.instance.client,
        _http = httpClient ?? http.Client(),
        _secureStorage = secureStorage ?? const FlutterSecureStorage();

  final SupabaseClient _supabase;
  final http.Client _http;
  final FlutterSecureStorage _secureStorage;

  static const roomPageSize = 20;

  Future<List<RoomListEntry>> listMyRooms({int offset = 0}) async {
    final user = _supabase.auth.currentUser;
    if (user == null || _supabase.auth.currentSession == null) {
      throw const KingApiException("ui:sessionExpired");
    }
    try {
      // Use the guest JWT, never a service-role key. The existing
      // rooms_select_for_members RLS policy restricts this to joined rooms.
      final query = _supabase
          .from("rooms")
          .select(
              "id, invite_code, series_code, agenda_number, group_name, topic, status, owner_id, created_at, finalized_at, room_members!inner(user_id)")
          .eq("room_members.user_id", user.id)
          .order("created_at", ascending: false)
          .order("id", ascending: false)
          .range(offset, offset + roomPageSize - 1);
      final rows = await query.timeout(const Duration(seconds: 15));
      return rows.map((row) => RoomListEntry.fromJson(row, user.id)).toList();
    } on AuthException {
      throw const KingApiException("ui:sessionExpired");
    } on PostgrestException {
      throw const KingApiException("ui:historyError");
    } catch (_) {
      throw const KingApiException("ui:historyNetwork");
    }
  }

  String _ownerTokenKey(String code) =>
      "king.room-owner.${normalizeInviteCode(code)}";

  Future<RoomSnapshot> createRoom({
    required String groupName,
    required String topic,
    required int memberLimit,
    String kingPersonality = "wise",
    String languageCode = "ko",
  }) {
    return _roomRequest(
      "POST",
      "/rooms",
      body: {
        "groupName": groupName,
        "topic": topic,
        "memberLimit": memberLimit,
        "kingPersonality": kingPersonality,
        "verdictLanguage": languageCode,
      },
    );
  }

  Future<RoomSnapshot> joinRoom(String code) async {
    final normalizedCode = normalizeInviteCode(code);
    final ownerToken = await _secureStorage.read(
      key: _ownerTokenKey(normalizedCode),
    );
    return _roomRequest(
      "POST",
      "/rooms/join",
      body: {
        "code": normalizedCode,
        if (ownerToken != null) "ownerToken": ownerToken,
      },
    );
  }

  Future<RoomSnapshot> getRoom(String roomId) =>
      _roomRequest("GET", "/rooms/$roomId");

  Future<RoomSnapshot> getCurrentAgenda(String roomId) =>
      _roomRequest("GET", "/rooms/$roomId/current-agenda");

  Future<RoomSnapshot> startNextAgenda(String roomId, String topic, {String? kingPersonality}) =>
      _roomRequest("POST", "/rooms/$roomId/next-agenda", body: {
        "topic": topic,
        if (kingPersonality != null) "kingPersonality": kingPersonality,
      });

  Future<RoomSnapshot> submitOpinion(String roomId, String content) =>
      _roomRequest(
        "POST",
        "/rooms/$roomId/opinions",
        body: {"content": content},
      );

  Future<RoomSnapshot> generateVerdict(String roomId) =>
      _roomRequest("POST", "/rooms/$roomId/verdict");

  Future<RoomSnapshot> cancelRoom(String roomId) =>
      _roomRequest("POST", "/rooms/$roomId/cancel");

  Future<RoomSnapshot> finalizeRoom(String roomId) =>
      _roomRequest("POST", "/rooms/$roomId/finalize");

  Future<RoomSnapshot> _roomRequest(
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final session = _supabase.auth.currentSession;
    if (session == null) {
      throw const KingApiException("ui:sessionExpired");
    }

    final generatingVerdict = method == "POST" && path.endsWith("/verdict");
    final abort = Completer<void>();
    final request = http.AbortableRequest(
      method,
      Uri.parse("${SupabaseConfig.functionBaseUrl}$path"),
      abortTrigger: abort.future,
    )..headers.addAll({
        "apikey": SupabaseConfig.anonKey,
        "Authorization": "Bearer ${session.accessToken}",
        "Content-Type": "application/json",
      });
    if (body != null) request.body = jsonEncode(body);

    final response = await _http.send(request).then(http.Response.fromStream)
        .timeout(Duration(seconds: generatingVerdict ? 110 : 15), onTimeout: () {
      abort.complete();
      throw KingApiException(
        generatingVerdict ? "ui:verdictRequestTimeout" : "ui:networkError",
      );
    });
    final agendaRequest =
        path.endsWith("/current-agenda") || path.endsWith("/next-agenda");
    final succeeded = response.statusCode >= 200 && response.statusCode < 300;
    Map<String, dynamic> decoded = {};
    try {
      if (response.bodyBytes.isNotEmpty) {
        final payload = jsonDecode(utf8.decode(response.bodyBytes));
        if (payload is Map<String, dynamic>) decoded = payload;
      }
    } on FormatException {
      if (succeeded) throw const KingApiException("ui:invalidResponse");
    }

    if (!succeeded) {
      final error = decoded["error"];
      if (agendaRequest && response.statusCode == 404 &&
          (error is! Map<String, dynamic> || error["code"] == null)) {
        throw const KingApiException("ui:agendaServerUnavailable");
      }
      final message =
          error is Map<String, dynamic> ? error["message"]?.toString() : null;
      final code = error is Map<String, dynamic> ? error["code"] : null;
      final retrySeconds = int.tryParse(response.headers["retry-after"] ?? "");
      throw KingApiException(
        message ?? "ui:serverError",
        displayKey: code is String ? "server:$code" : "ui:serverError",
        retryAfter: retrySeconds == null
            ? null
            : Duration(seconds: retrySeconds.clamp(1, 3600)),
      );
    }

    final room = decoded["room"];
    if (room is! Map<String, dynamic>) {
      throw const KingApiException("ui:invalidResponse");
    }
    final snapshot = RoomSnapshot.fromJson(room);
    final ownerToken = decoded["ownerToken"];
    if (ownerToken is String && ownerToken.isNotEmpty) {
      await _secureStorage.write(
        key: _ownerTokenKey(snapshot.code),
        value: ownerToken,
      );
    }
    return snapshot;
  }
}

class KingApiException implements Exception {
  const KingApiException(this.message, {this.displayKey, this.retryAfter});

  final String? displayKey;
  final Duration? retryAfter;

  final String message;

  @override
  String toString() => message;
}
