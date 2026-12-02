import "dart:async";
import "../models/invite_code.dart";
import "dart:convert";

import "package:flutter_secure_storage/flutter_secure_storage.dart";
import "package:http/http.dart" as http;
import "package:supabase_flutter/supabase_flutter.dart";

import "../config/supabase_config.dart";
import "../models/ai_verdict.dart";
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
    this.requestTimeout = const Duration(seconds: 30),
    this.verdictTimeout = const Duration(seconds: 180),
  })  : _supabase = supabase ?? Supabase.instance.client,
        _http = httpClient ?? http.Client(),
        _secureStorage = secureStorage ?? const FlutterSecureStorage();

  final SupabaseClient _supabase;
  final http.Client _http;
  final FlutterSecureStorage _secureStorage;
  final Duration requestTimeout;
  final Duration verdictTimeout;

  static const roomPageSize = 20;

  Future<List<RoomListEntry>> listMyRooms({int offset = 0}) async {
    final user = _supabase.auth.currentUser;
    if (user == null || _supabase.auth.currentSession == null) {
      throw const KingApiException("ui:sessionExpired");
    }
    try {
      // Use the guest JWT, never a service-role key. The existing
      // rooms_select_for_members RLS policy restricts this to joined rooms.
      final rows = await _supabase
          .from("rooms")
          .select(
              "id, invite_code, group_name, topic, status, owner_id, created_at, finalized_at, room_members!inner(user_id)")
          .eq("room_members.user_id", user.id)
          .order("created_at", ascending: false)
          .order("id", ascending: false)
          .range(offset, offset + roomPageSize - 1)
          .timeout(requestTimeout);
      return rows.map((row) => RoomListEntry.fromJson(row, user.id)).toList();
    } on TimeoutException {
      throw const KingApiException("ui:requestTimeout");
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
  }) {
    return _roomRequest(
      "POST",
      "/rooms",
      body: {
        "groupName": groupName,
        "topic": topic,
        "memberLimit": memberLimit,
        "kingPersonality": kingPersonality,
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

  Future<RoomSnapshot> submitOpinion(String roomId, String content) =>
      _roomRequest(
        "POST",
        "/rooms/$roomId/opinions",
        body: {"content": content},
      );

  Future<RoomSnapshot> generateVerdict(String roomId) =>
      _roomRequest("POST", "/rooms/$roomId/verdict");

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

    final request = http.Request(
      method,
      Uri.parse("${SupabaseConfig.functionBaseUrl}$path"),
    )..headers.addAll({
        "apikey": SupabaseConfig.anonKey,
        "Authorization": "Bearer ${session.accessToken}",
        "Content-Type": "application/json",
      });
    if (body != null) request.body = jsonEncode(body);

    final http.Response response;
    try {
      response = await (() async {
        final streamed = await _http.send(request);
        return await http.Response.fromStream(streamed);
      })()
          .timeout(path.endsWith("/verdict") ? verdictTimeout : requestTimeout);
    } on TimeoutException {
      throw const KingApiException("ui:requestTimeout");
    }
    final decoded = response.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = decoded["error"];
      final message =
          error is Map<String, dynamic> ? error["message"]?.toString() : null;
      final code = error is Map<String, dynamic> ? error["code"] : null;
      throw KingApiException(
        message ?? "ui:serverError",
        displayKey: code is String ? "server:$code" : "ui:serverError",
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
  const KingApiException(this.message, {this.displayKey});

  final String? displayKey;

  final String message;

  @override
  String toString() => message;
}
