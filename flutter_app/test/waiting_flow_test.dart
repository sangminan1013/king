import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:king/l10n/generated/king_localizations.dart';
import 'package:king/src/controller/king_controller.dart';
import 'package:king/src/models/ai_verdict.dart';
import 'package:king/src/screens/room_screen.dart';
import 'package:king/src/screens/create_room_screen.dart';
import 'package:king/src/screens/waiting_screen.dart';
import 'package:king/src/screens/result_screen.dart';
import 'package:king/src/services/king_api_service.dart';
import 'package:king/src/widgets/royal_widgets.dart';
import 'package:king/src/theme/king_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class WaitingApi extends KingApiService {
  WaitingApi()
      : super(
            supabase: SupabaseClient('http://localhost', 'test',
                authOptions: const AuthClientOptions(autoRefreshToken: false)));
  int submitted = 1;
  int members = 2;
  bool hasSubmitted = true;
  bool stored = false;
  bool failRefresh = false;
  bool failVerdict = false;
  int verdictRequests = 0;

  RoomSnapshot get current => RoomSnapshot(
        id: 'room',
        code: 'KING-ABC',
        groupName: '팀 회의',
        topic: '점심 메뉴',
        memberLimit: 2,
        memberCount: members,
        submittedCount: submitted,
        status: 'collecting',
        isOwner: false,
        hasSubmitted: hasSubmitted,
        opinions: stored ? ['첫 번째 의견', '두 번째 의견'] : [],
        verdict: stored
            ? const AiVerdict(
                title: '함께 정한 메뉴',
                summary: '두 의견 모두 반영',
                fitScore: 80,
                reasons: [])
            : null,
      );

  @override
  Future<RoomSnapshot> createRoom(
          {required String groupName,
          required String topic,
          required int memberLimit,
          String kingPersonality = "wise"}) async =>
      current;

  @override
  Future<RoomSnapshot> getRoom(String roomId) async {
    if (failRefresh) throw const KingApiException('현황 조회 실패');
    return current;
  }

  @override
  Future<RoomSnapshot> submitOpinion(String roomId, String content) async {
    submitted++;
    hasSubmitted = true;
    return current;
  }

  @override
  Future<RoomSnapshot> generateVerdict(String roomId) async {
    verdictRequests++;
    if (submitted != 2 || members != 2) throw StateError('Premature AI call');
    if (failVerdict) throw const KingApiException('AI 생성 실패');
    stored = true;
    return current;
  }
}

Future<void> show(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(420, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
      localizationsDelegates: KingLocalizations.localizationsDelegates,
      supportedLocales: KingLocalizations.supportedLocales,
      locale: const Locale('ko'),
      theme: KingTheme.light,
      home: screen));
  await tester.pumpAndSettle();
}

Future<void> check(WidgetTester tester) async {
  await tester.ensureVisible(find.text('제출 현황 확인'));
  await tester.tap(find.text('제출 현황 확인'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('entering room from create screen does not notify during build',
      (tester) async {
    final api = WaitingApi()
      ..submitted = 0
      ..hasSubmitted = false;
    final controller = KingController(api: api);
    await controller.openRoom('room');
    await show(tester, CreateRoomScreen(controller: controller));
    final create = find.widgetWithText(RoyalButton, '어전 개설');
    await tester.enterText(find.byType(TextField).first, '  ');
    await tester.enterText(find.byType(TextField).last, '  ');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.scrollUntilVisible(create, 200,
        scrollable: find.byType(Scrollable).first);
    final errors = find.text('이름을 입력해 주세요.\n안건을 입력해 주세요.');
    expect(errors, findsOneWidget);
    expect(tester.widget<RoyalButton>(create).onPressed, isNull);
    expect(find.byType(RoomScreen), findsNothing);

    await tester.fling(find.byType(ListView), const Offset(0, 650), 3500);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '제');
    await tester.enterText(find.byType(TextField).last, ' 안 ');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.scrollUntilVisible(create, 200,
        scrollable: find.byType(Scrollable).first);
    expect(errors, findsNothing);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.byType(RoomScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reentering a submitted room opens waiting and its ready result',
      (tester) async {
    final api = WaitingApi()..submitted = 2;
    final controller = KingController(api: api);
    await controller.openRoom('room');
    await show(tester, RoomScreen(controller: controller));
    expect(find.byType(ResultScreen), findsOneWidget);
    expect(api.verdictRequests, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('submission navigates to waiting and never exposes preview',
      (tester) async {
    final api = WaitingApi()
      ..submitted = 0
      ..hasSubmitted = false;
    final controller = KingController(api: api);
    await controller.openRoom('room');
    await show(tester, RoomScreen(controller: controller));
    await tester.enterText(find.byType(TextField), ' 123456789 ');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.scrollUntilVisible(find.text('상소문 올리기'), 180,
        scrollable: find.byType(Scrollable).first);
    final submit = find.widgetWithText(RoyalButton, '상소문 올리기');
    final minimumHint = find.text('상소문을 10자 이상 입력해 주세요.');
    expect(minimumHint, findsOneWidget);
    expect(tester.widget<RoyalButton>(submit).onPressed, isNull);

    await tester.enterText(find.byType(TextField), ' 1234567890 ');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.ensureVisible(submit);
    expect(minimumHint, findsNothing);
    expect(tester.widget<RoyalButton>(submit).onPressed, isNotNull);
    await tester.tap(find.text('상소문 올리기'));
    await tester.pumpAndSettle();
    expect(find.byType(WaitingScreen), findsOneWidget);
    expect(find.text('AI 평결 미리보기'), findsNothing);
    expect(find.text('상소문 접수 1 / 2명'), findsOneWidget);
    expect(api.verdictRequests, 0);
  });

  testWidgets(
      'checking incomplete submissions stays waiting without generating',
      (tester) async {
    final api = WaitingApi();
    final controller = KingController(api: api);
    await controller.openRoom('room');
    await show(tester, WaitingScreen(controller: controller));
    await check(tester);
    expect(find.byType(WaitingScreen), findsOneWidget);
    expect(api.verdictRequests, 0);
  });

  testWidgets('all submissions generate once then navigate to result',
      (tester) async {
    final api = WaitingApi();
    final controller = KingController(api: api);
    await controller.openRoom('room');
    await show(tester, WaitingScreen(controller: controller));
    api.submitted = 2;
    await check(tester);
    expect(find.byType(ResultScreen), findsOneWidget);
    expect(find.text('함께 정한 메뉴'), findsOneWidget);
    expect(api.verdictRequests, 1);
  });

  testWidgets('saved result is opened without requesting another verdict',
      (tester) async {
    final api = WaitingApi()
      ..submitted = 2
      ..stored = true;
    final controller = KingController(api: api);
    await controller.openRoom('room');
    await show(tester, WaitingScreen(controller: controller));
    expect(find.byType(ResultScreen), findsOneWidget);
    expect(api.verdictRequests, 0);
  });

  testWidgets('refresh failure cannot use stale ready state to generate',
      (tester) async {
    final api = WaitingApi()..submitted = 2;
    final controller = KingController(api: api);
    await controller.openRoom('room');
    api.failRefresh = true;
    await show(tester, WaitingScreen(controller: controller));
    expect(find.text('현황 조회 실패'), findsOneWidget);
    expect(api.verdictRequests, 0);
    api.failRefresh = false;
    await check(tester);
    expect(find.byType(ResultScreen), findsOneWidget);
    expect(api.verdictRequests, 1);
  });

  testWidgets('AI failure stays waiting and can be retried', (tester) async {
    final api = WaitingApi()
      ..submitted = 2
      ..failVerdict = true;
    final controller = KingController(api: api);
    await controller.openRoom('room');
    await show(tester, WaitingScreen(controller: controller));
    expect(find.text('AI 생성 실패'), findsOneWidget);
    expect(find.byType(ResultScreen), findsNothing);
    api.failVerdict = false;
    await check(tester);
    expect(find.byType(ResultScreen), findsOneWidget);
  });

  testWidgets('opening result directly never triggers AI or crashes on null',
      (tester) async {
    final api = WaitingApi();
    await show(tester, ResultScreen(controller: KingController(api: api)));
    expect(api.verdictRequests, 0);
    expect(tester.takeException(), isNull);
  });

  test('controller rejects direct generation with incomplete or unfilled room',
      () async {
    final api = WaitingApi();
    final controller = KingController(api: api);
    await controller.openRoom('room');
    expect(await controller.generateVerdict(), isFalse);
    api.submitted = 2;
    api.members = 1;
    expect(await controller.generateVerdict(), isFalse);
    expect(api.verdictRequests, 0);
  });
}
