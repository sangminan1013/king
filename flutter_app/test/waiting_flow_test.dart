import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:king/l10n/generated/king_localizations.dart';
import 'package:king/src/controller/king_controller.dart';
import 'package:king/src/models/ai_verdict.dart';
import 'package:king/src/screens/room_screen.dart';
import 'package:king/src/screens/create_room_screen.dart';
import 'package:king/src/screens/home_screen.dart';
import 'package:king/src/screens/join_room_screen.dart';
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
  bool verdictRunning = false;
  bool failRefresh = false;
  bool failVerdict = false;
  bool capacityBusy = false;
  int verdictRequests = 0;
  int createRequests = 0;
  String? joinedCode;
  bool isOwner = false;
  bool cancelled = false;

  RoomSnapshot get current => RoomSnapshot(
        id: 'room',
        code: 'ab7x',
        groupName: '팀 회의',
        topic: '점심 메뉴',
        memberLimit: 2,
        memberCount: members,
        submittedCount: submitted,
        status: cancelled ? 'cancelled' : 'collecting',
        isOwner: isOwner,
        hasSubmitted: hasSubmitted,
        opinions: stored ? ['첫 번째 의견', '두 번째 의견'] : [],
        verdictRunning: verdictRunning,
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
      String kingPersonality = "wise",
      String languageCode = "ko"}) async {
    createRequests++;
    return current;
  }

  @override
  Future<RoomSnapshot> joinRoom(String code) async {
    joinedCode = code;
    return current;
  }

  @override
  Future<RoomSnapshot> cancelRoom(String roomId) async {
    cancelled = true;
    return current;
  }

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
    if (capacityBusy) {
      throw const KingApiException('temporary capacity',
          displayKey: 'server:VERDICT_BUSY', retryAfter: Duration(seconds: 3));
    }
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
  testWidgets('creating a room replaces the form and back returns home',
      (tester) async {
    final api = WaitingApi()
      ..submitted = 0
      ..hasSubmitted = false;
    final controller = KingController(api: api);
    await show(tester, HomeScreen(controller: controller, onSignOut: () async {}));
    final create = find.widgetWithText(RoyalButton, '어전 개설');
    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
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
    expect(controller.roomCode, 'ab7x');
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('뒤로 가기'));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(CreateRoomScreen, skipOffstage: false), findsNothing);
    expect(api.createRequests, 1);
  });

  testWidgets('joining with a four-character code replaces the form',
      (tester) async {
    final api = WaitingApi()
      ..submitted = 0
      ..hasSubmitted = false;
    final controller = KingController(api: api);
    await show(tester, HomeScreen(controller: controller, onSignOut: () async {}));
    final join = find.widgetWithText(RoyalButton, '어전 입장');
    await tester.ensureVisible(join);
    await tester.tap(join);
    await tester.pumpAndSettle();

    final field = find.byType(TextField);
    await tester.enterText(field, 'AB7');
    await tester.pump();
    expect(tester.widget<RoyalButton>(join).onPressed, isNull);
    await tester.enterText(field, 'AB7X');
    await tester.pump();
    await tester.tap(join);
    await tester.pumpAndSettle();
    expect(api.joinedCode, 'ab7x');
    expect(find.byType(RoomScreen), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(JoinRoomScreen, skipOffstage: false), findsNothing);
  });

  testWidgets('host can end a council while waiting for a submission',
      (tester) async {
    final api = WaitingApi()..isOwner = true;
    final controller = KingController(api: api);
    await controller.openRoom('room');
    await show(tester, WaitingScreen(controller: controller));
    final cancel = find.text('안건 강제 종료');
    await tester.scrollUntilVisible(cancel, 160);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '안건 강제 종료'));
    await tester.pumpAndSettle();
    expect(api.cancelled, isTrue);
    expect(find.text('방장이 이 안건을 강제로 종료했습니다.'), findsOneWidget);
    expect(find.text('제출 현황 확인'), findsNothing);
    expect(api.verdictRequests, 0);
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
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.decoration?.helperText, '상소문을 10자 이상 입력해 주세요.');
    expect(field.decoration?.helperStyle?.color, KingTheme.light.colorScheme.error);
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

  testWidgets('a running verdict is polled without submitting another job',
      (tester) async {
    final api = WaitingApi()
      ..submitted = 2
      ..verdictRunning = true;
    final controller = KingController(api: api);
    await controller.openRoom('room');
    await show(tester, WaitingScreen(controller: controller));
    expect(api.verdictRequests, 0);
    expect(find.byType(ResultScreen), findsNothing);

    api.verdictRunning = false;
    api.stored = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byType(ResultScreen), findsOneWidget);
    expect(api.verdictRequests, 0);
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

  testWidgets('capacity is shown as waiting and automatically retried',
      (tester) async {
    final api = WaitingApi()
      ..submitted = 2
      ..capacityBusy = true;
    final controller = KingController(api: api);
    await controller.openRoom('room');
    await show(tester, WaitingScreen(controller: controller));
    expect(controller.verdictError, isNull);
    expect(find.text('평결 요청이 많아 기다리고 있습니다. 제출한 상소문은 저장되었습니다.'),
        findsOneWidget);
    expect(find.text('이 화면을 열어 두면 자동으로 다시 확인합니다.'), findsOneWidget);
    final button = find.widgetWithText(RoyalButton, '제출 현황 확인');
    expect(tester.widget<RoyalButton>(button).onPressed, isNull);
    api.capacityBusy = false;
    await tester.pump(const Duration(seconds: 2));
    expect(api.verdictRequests, 1);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(api.verdictRequests, 2);
    expect(find.byType(ResultScreen), findsOneWidget);
  });

  testWidgets('leaving cancels the scheduled capacity retry', (tester) async {
    final api = WaitingApi()
      ..submitted = 2
      ..capacityBusy = true;
    final controller = KingController(api: api);
    await controller.openRoom('room');
    await show(tester, WaitingScreen(controller: controller));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 8));
    expect(api.verdictRequests, 1);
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
