import "package:flutter/material.dart";
import "package:king/l10n/generated/king_localizations.dart";
import "package:king/src/controller/king_controller.dart";
import "package:king/src/models/ai_verdict.dart";
import "package:king/src/models/room_list_entry.dart";
import "package:king/src/screens/room_history_screen.dart";
import "package:king/src/screens/summary_screen.dart";
import "package:king/src/services/king_api_service.dart";
import "package:king/src/theme/king_theme.dart";
import "package:supabase_flutter/supabase_flutter.dart";

void main() => runApp(const AgendaPreview());

class AgendaPreview extends StatefulWidget {
  const AgendaPreview({super.key});

  @override
  State<AgendaPreview> createState() => _AgendaPreviewState();
}

class _AgendaPreviewState extends State<AgendaPreview> {
  final _agendas = [
    _Agenda(1, "점심 메뉴", status: "finalized", verdict: _demoVerdict),
  ];
  late final _hostController = KingController(api: _PreviewApi(_agendas, true));
  late final _guestController = KingController(api: _PreviewApi(_agendas, false));
  bool _host = true;
  bool _history = false;
  int _session = 0;

  void _switch({required bool host, bool history = false}) {
    setState(() {
      _host = host;
      _history = history;
      _session++;
    });
  }

  @override
  void dispose() {
    _hostController.dispose();
    _guestController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        key: ValueKey(_session),
        title: "KING 연속 안건 체험",
        debugShowCheckedModeBanner: false,
        theme: KingTheme.light,
        locale: const Locale("ko"),
        supportedLocales: KingLocalizations.supportedLocales,
        localizationsDelegates: KingLocalizations.localizationsDelegates,
        builder: (context, child) => Column(
          children: [
            Material(
              color: KingColors.paperDeep,
              child: SafeArea(
                bottom: false,
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.center,
                  children: [
                    const Text("체험판 · 방 코드 ab7x"),
                    ChoiceChip(
                      label: const Text("방장"),
                      selected: _host,
                      onSelected: (_) => _switch(host: true),
                    ),
                    ChoiceChip(
                      label: const Text("참가자"),
                      selected: !_host,
                      onSelected: (_) => _switch(host: false),
                    ),
                    TextButton(
                      onPressed: () => _switch(host: _host, history: true),
                      child: const Text("회의 기록 열기"),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(child: child!),
          ],
        ),
        home: _PreviewEntry(
          controller: _host ? _hostController : _guestController,
          history: _history,
        ),
      );
}

class _PreviewEntry extends StatefulWidget {
  const _PreviewEntry({required this.controller, required this.history});

  final KingController controller;
  final bool history;

  @override
  State<_PreviewEntry> createState() => _PreviewEntryState();
}

class _PreviewEntryState extends State<_PreviewEntry> {
  late final controller = widget.controller;
  late final opened = controller.openRoom("1");

  @override
  Widget build(BuildContext context) => widget.history
      ? RoomHistoryScreen(controller: controller)
      : FutureBuilder<bool>(
          future: opened,
          builder: (context, snapshot) => snapshot.data == true
              ? SummaryScreen(controller: controller)
              : const Scaffold(body: Center(child: CircularProgressIndicator())),
        );
}

const _demoVerdict = AiVerdict(
  title: "체험용 평결",
  summary: "짐이 정하였노라. 제출한 의견을 검토한 뒤 이 안건을 마무리한다.",
  fitScore: 85,
  reasons: [VerdictReason(title: "검토 완료", detail: "체험용 결과입니다.")],
);

class _Agenda {
  _Agenda(this.number, this.topic, {this.status = "collecting", this.verdict});

  final int number;
  final String topic;
  String kingPersonality = "wise";
  String status;
  AiVerdict? verdict;
  final submissions = <bool>{};

  String get id => number.toString();
}

class _PreviewApi extends KingApiService {
  _PreviewApi(this.agendas, this.host)
      : super(supabase: SupabaseClient("http://localhost", "preview",
            authOptions: const AuthClientOptions(autoRefreshToken: false)));

  final List<_Agenda> agendas;
  final bool host;

  _Agenda _agenda(String id) => agendas.firstWhere((item) => item.id == id);

  RoomSnapshot _snapshot(_Agenda item) => RoomSnapshot(
        id: item.id,
        code: "ab7x",
        groupName: "팀 회의",
        topic: item.topic,
        memberLimit: 2,
        memberCount: 2,
        submittedCount: item.submissions.length,
        status: item.status,
        isOwner: host,
        hasSubmitted: item.submissions.contains(host),
        opinions: const [],
        agendaNumber: item.number,
        kingPersonality: item.kingPersonality,
        verdict: item.verdict,
      );

  @override
  Future<RoomSnapshot> getRoom(String roomId) async => _snapshot(_agenda(roomId));

  @override
  Future<RoomSnapshot> getCurrentAgenda(String roomId) async => _snapshot(agendas.last);

  @override
  Future<RoomSnapshot> startNextAgenda(String roomId, String topic, {String? kingPersonality}) async {
    if (!host || agendas.last.id != roomId || agendas.last.status == "collecting") {
      throw const KingApiException("server:AGENDA_NOT_AVAILABLE");
    }
    final next = _Agenda(agendas.length + 1, topic)
      ..kingPersonality = kingPersonality ?? agendas.last.kingPersonality;
    agendas.add(next);
    return _snapshot(next);
  }

  @override
  Future<RoomSnapshot> submitOpinion(String roomId, String content) async {
    final item = _agenda(roomId)..submissions.add(host);
    return _snapshot(item);
  }

  @override
  Future<RoomSnapshot> generateVerdict(String roomId) async {
    final item = _agenda(roomId)..verdict = _demoVerdict;
    return _snapshot(item);
  }

  @override
  Future<RoomSnapshot> finalizeRoom(String roomId) async {
    final item = _agenda(roomId)..status = "finalized";
    return _snapshot(item);
  }

  @override
  Future<RoomSnapshot> cancelRoom(String roomId) async {
    final item = _agenda(roomId)..status = "cancelled";
    return _snapshot(item);
  }

  @override
  Future<List<RoomListEntry>> listMyRooms({int offset = 0}) async => agendas.reversed
      .skip(offset)
      .map((item) => RoomListEntry(
            id: item.id,
            code: "ab7x",
            groupName: "팀 회의",
            topic: item.topic,
            status: item.status,
            isOwner: host,
            createdAt: DateTime(2026, 12, 8, 12, item.number),
            agendaNumber: item.number,
          ))
      .toList();
}
