import "../models/invite_code.dart";
import "package:flutter/foundation.dart";

import "../data/demo_data.dart";
import "../models/ai_verdict.dart";
import "../models/king_personality.dart";
import "../models/room_list_entry.dart";
import "../services/king_api_service.dart";

class KingController extends ChangeNotifier {
  KingController({KingApiService? api}) : _api = api ?? KingApiService();

  final KingApiService _api;
  static const maxMembers = 30;

  final Map<String, String> _drafts = {};
  int _roomContext = 0;
  int _roomActionVersion = 0;

  String groupName = DemoData.groupName;
  String topic = DemoData.topic;
  int memberLimit = 5;
  KingPersonality kingPersonality = KingPersonality.wise;
  int memberCount = 0;
  int submittedCount = 0;
  String opinion = "";
  String? roomId;
  String roomCode = "";
  String roomStatus = "collecting";
  bool isOwner = false;
  bool hasSubmitted = false;
  AiVerdict? verdict;
  String? verdictError;
  Duration? verdictRetryAfter;
  String? roomError;
  int agendaNumber = 1;
  bool isGeneratingVerdict = false;
  bool verdictRunning = false;
  bool isSavingRecord = false;
  bool isRecordSaved = false;
  DateTime? finalizedAt;
  bool isRoomBusy = false;
  List<String> opinions = const [];

  Future<List<RoomListEntry>> listMyRooms({int offset = 0}) =>
      _api.listMyRooms(offset: offset);

  Future<bool> openRoom(String id) => _runRoomAction((roomContext) async {
        final snapshot = await _api.getRoom(id);
        if (snapshot.status == "finalized" && snapshot.verdict == null) {
          throw const KingApiException("ui:verdictMissing");
        }
        if (roomContext == _roomContext) {
          verdictError = null;
          verdictRetryAfter = null;
          _apply(snapshot);
        }
      });

  void updateGroupName(String value) {
    groupName = value;
    notifyListeners();
  }

  void selectKing(KingPersonality value) {
    if (isRoomBusy) return;
    kingPersonality = value;
    notifyListeners();
  }

  void updateTopic(String value) {
    topic = value;
    notifyListeners();
  }

  void changeMemberLimit(int delta) {
    memberLimit = (memberLimit + delta).clamp(2, maxMembers).toInt();
    notifyListeners();
  }

  void updateOpinion(String value) {
    opinion = value;
    if (roomId case final id? when !hasSubmitted && !isCancelled) {
      if (value.isEmpty) {
        _drafts.remove(id);
      } else {
        _drafts[id] = value;
      }
    }
    notifyListeners();
  }

  Future<bool> createRoom({String languageCode = "ko"}) async {
    return _runRoomAction((roomContext) async {
      final snapshot = await _api.createRoom(
        groupName: groupName,
        topic: topic,
        memberLimit: memberLimit,
        kingPersonality: kingPersonality.id,
        languageCode: languageCode,
      );
      if (roomContext == _roomContext) _apply(snapshot);
    });
  }

  Future<bool> joinRoom(String code) async {
    return _runRoomAction((roomContext) async {
      final snapshot = await _api.joinRoom(normalizeInviteCode(code));
      if (roomContext == _roomContext) _apply(snapshot);
    });
  }

  Future<RoomSnapshot> getCurrentAgenda(String id) => _api.getCurrentAgenda(id);

  Future<bool> startNextAgenda(String topic, {KingPersonality? king}) async {
    final id = roomId;
    if (id == null || !isOwner || roomStatus == "collecting") return false;
    return _runRoomAction((roomContext) async {
      final snapshot = await _api.startNextAgenda(id, topic.trim(), kingPersonality: king?.id);
      if (roomContext != _roomContext || roomId != id) return;
      verdictError = null;
      verdictRetryAfter = null;
      _apply(snapshot);
    });
  }

  bool get isCancelled => roomStatus == "cancelled";

  bool get canCancelRoom =>
      isOwner && roomId != null && roomStatus == "collecting";

  Future<bool> cancelRoom() async {
    final id = roomId;
    if (id == null || !canCancelRoom) return false;
    return _runRoomAction((roomContext) async {
      final snapshot = await _api.cancelRoom(id);
      if (roomContext != _roomContext || roomId != id) return;
      _apply(snapshot);
      if (!isCancelled) throw const KingApiException("ui:cancelRoomError");
    });
  }

  bool get allOpinionsSubmitted =>
      memberLimit >= 2 &&
      memberCount == memberLimit &&
      submittedCount == memberLimit;

  Future<bool> refreshRoom({bool background = false}) async {
    final id = roomId;
    if (id == null) return false;
    if (background) {
      if (isRoomBusy || isGeneratingVerdict || isSavingRecord) return false;
      final roomContext = _roomContext;
      final actionVersion = _roomActionVersion;
      try {
        final snapshot = await _api.getRoom(id);
        if (roomContext != _roomContext ||
            actionVersion != _roomActionVersion ||
            roomId != id ||
            isGeneratingVerdict ||
            isSavingRecord) {
          return false;
        }
        _apply(snapshot);
        notifyListeners();
        return true;
      } catch (_) {
        return false;
      }
    }
    return _runRoomAction((roomContext) async {
      final snapshot = await _api.getRoom(id);
      if (roomContext == _roomContext && roomId == id) _apply(snapshot);
    });
  }

  bool get hasMinimumOpinionLength => opinion.trim().runes.length >= 10;

  Future<void> submitOpinion() async {
    final id = roomId;
    if (id == null ||
        isCancelled ||
        !hasMinimumOpinionLength ||
        hasSubmitted ||
        isRoomBusy) {
      return;
    }
    await _runRoomAction((roomContext) async {
      try {
        final snapshot = await _api.submitOpinion(id, opinion.trim());
        if (roomContext == _roomContext && roomId == id) _apply(snapshot);
      } on KingApiException catch (error) {
        if (error.displayKey != "server:ROOM_CLOSED" &&
            error.displayKey != "server:ALREADY_SUBMITTED") {
          rethrow;
        }
        final room = await _api.getRoom(id);
        if (roomContext != _roomContext || roomId != id) return;
        _apply(room);
        if (!isCancelled && !hasSubmitted) rethrow;
      }
    });
  }

  Future<bool> generateVerdict() async {
    final id = roomId;
    if (id == null || isGeneratingVerdict) return false;
    final roomContext = _roomContext;
    isGeneratingVerdict = true;
    verdictError = null;
    verdictRetryAfter = null;
    notifyListeners();
    try {
      // Always confirm readiness against the server, even if a caller bypasses
      // the waiting screen or the last local snapshot is out of date.
      final snapshot = await _api.getRoom(id);
      if (roomContext != _roomContext || roomId != id) return false;
      _apply(snapshot);
      if (isCancelled || verdictRunning) return false;
      if (roomStatus != "finalized" && !allOpinionsSubmitted) {
        verdictError = "ui:verdictWait";
        return false;
      }
      if (verdict != null) return true;
      if (roomStatus == "finalized") {
        verdictError = "ui:verdictMissing";
        return false;
      }
      final generated = await _api.generateVerdict(id);
      if (roomContext != _roomContext || roomId != id) return false;
      _apply(generated);
      if (verdict == null) {
        if (!verdictRunning) verdictError = "ui:verdictPending";
        return false;
      }
      return true;
    } on KingApiException catch (error) {
      if (roomContext != _roomContext || roomId != id) return false;
      if (error.message == "ui:verdictRequestTimeout" ||
          error.displayKey == "server:VERDICT_IN_PROGRESS") {
        verdictRunning = true;
      } else if (error.displayKey == "server:VERDICT_BUSY") {
        verdictRetryAfter = error.retryAfter ?? const Duration(seconds: 15);
      } else {
        verdictError = error.displayKey ?? error.message;
      }
      return false;
    } catch (_) {
      if (roomContext == _roomContext) verdictError = "ui:verdictError";
      return false;
    } finally {
      if (roomContext == _roomContext) {
        isGeneratingVerdict = false;
        notifyListeners();
      }
    }
  }

  Future<bool> saveDecision() async {
    final id = roomId;
    if (isRecordSaved) return true;
    if (id == null || verdict == null || !isOwner || isSavingRecord) {
      return false;
    }
    final roomContext = _roomContext;
    roomError = null;
    isSavingRecord = true;
    notifyListeners();
    try {
      final snapshot = await _api.finalizeRoom(id);
      if (roomContext != _roomContext || roomId != id) return false;
      _apply(snapshot);
      if (!isRecordSaved) {
        roomError = "ui:finalizeUnconfirmed";
      }
      return isRecordSaved;
    } on KingApiException catch (error) {
      if (roomContext == _roomContext) {
        roomError = error.displayKey ?? error.message;
      }
      return false;
    } catch (_) {
      if (roomContext == _roomContext) roomError = "ui:finalizeError";
      return false;
    } finally {
      if (roomContext == _roomContext) {
        isSavingRecord = false;
        notifyListeners();
      }
    }
  }

  void startAnotherDecision() {
    _roomContext++;
    isRoomBusy = false;
    isGeneratingVerdict = false;
    isSavingRecord = false;
    kingPersonality = KingPersonality.wise;
    topic = "";
    opinion = "";
    roomId = null;
    roomCode = "";
    agendaNumber = 1;
    roomStatus = "collecting";
    memberCount = 0;
    submittedCount = 0;
    hasSubmitted = false;
    isOwner = false;
    verdict = null;
    verdictRunning = false;
    verdictError = null;
    verdictRetryAfter = null;
    roomError = null;
    isRecordSaved = false;
    finalizedAt = null;
    opinions = const [];
    notifyListeners();
  }

  void reset({bool clearDrafts = false}) {
    if (clearDrafts) _drafts.clear();
    groupName = DemoData.groupName;
    topic = DemoData.topic;
    memberLimit = 5;
    startAnotherDecision();
  }

  Future<bool> _runRoomAction(Future<void> Function(int) action) async {
    if (isRoomBusy) return false;
    final roomContext = _roomContext;
    _roomActionVersion++;
    isRoomBusy = true;
    roomError = null;
    notifyListeners();
    try {
      await action(roomContext);
      return roomContext == _roomContext;
    } on KingApiException catch (error) {
      if (roomContext == _roomContext) {
        roomError = error.displayKey ?? error.message;
      }
      return false;
    } catch (_) {
      if (roomContext == _roomContext) roomError = "ui:networkError";
      return false;
    } finally {
      if (roomContext == _roomContext) {
        isRoomBusy = false;
        notifyListeners();
      }
    }
  }

  void _apply(RoomSnapshot snapshot) {
    // Ignore a stale refresh or verdict response that raced with cancellation.
    if (isCancelled &&
        roomId == snapshot.id &&
        snapshot.status != "cancelled") {
      return;
    }
    if (roomId != snapshot.id) opinion = _drafts[snapshot.id] ?? "";
    if (snapshot.hasSubmitted || snapshot.status != "collecting") {
      _drafts.remove(snapshot.id);
    }
    kingPersonality = KingPersonality.fromId(snapshot.kingPersonality);
    finalizedAt = snapshot.finalizedAt;
    roomId = snapshot.id;
    roomCode = snapshot.code;
    agendaNumber = snapshot.agendaNumber;
    groupName = snapshot.groupName;
    topic = snapshot.topic;
    memberLimit = snapshot.memberLimit;
    memberCount = snapshot.memberCount;
    submittedCount = snapshot.submittedCount;
    roomStatus = snapshot.status;
    isOwner = snapshot.isOwner;
    hasSubmitted = snapshot.hasSubmitted;
    verdict = snapshot.verdict;
    verdictRunning = snapshot.verdictRunning;
    opinions = snapshot.opinions;
    isRecordSaved = snapshot.status == "finalized";
  }
}
