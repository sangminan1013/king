import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:king/src/screens/room_screen.dart';
import 'package:king/src/screens/create_room_screen.dart';
import 'package:king/src/models/king_personality.dart';
import 'package:king/src/widgets/royal_widgets.dart';

import '../tool/agenda_preview.dart';

void main() {
  for (final automatic in [false, true]) {
    testWidgets('a host starts another agenda and a participant follows it in the same council (automatic: $automatic)',
        (tester) async {
      tester.view.physicalSize = const Size(420, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const AgendaPreview());
      await tester.pumpAndSettle();
      final start = find.widgetWithText(RoyalButton, '다음 안건 시작');
      await tester.scrollUntilVisible(start, 160);
      await tester.tap(start);
      await tester.pumpAndSettle();
      expect(find.byType(CreateRoomScreen), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.widget<KingPicker>(find.byType(KingPicker)).selected,
          KingPersonality.wise);
      await tester.enterText(find.byType(TextField), '발표 순서');
      await tester.pumpAndSettle();
      final iron = find.byKey(const ValueKey(KingPersonality.iron));
      await tester.ensureVisible(iron);
      await tester.tap(iron);
      await tester.pumpAndSettle();
      expect(tester.widget<KingPicker>(find.byType(KingPicker)).selected,
          KingPersonality.iron);
      final confirm = find.widgetWithText(RoyalButton, '다음 안건 시작');
      await tester.scrollUntilVisible(
        confirm,
        180,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ).first,
      );
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(find.byType(RoomScreen), findsOneWidget);
      expect(find.textContaining('안건 2'), findsWidgets);
      expect(find.text('발표 순서'), findsOneWidget);
      expect(tester.widget<RoomScreen>(find.byType(RoomScreen)).controller.kingPersonality, KingPersonality.iron);

      await tester.tap(find.widgetWithText(ChoiceChip, '참가자'));
      await tester.pumpAndSettle();
      final entry = find.widgetWithText(RoyalButton, '다음 안건 확인');
      final resultList = find.byType(ListView);
      final initialPosition = tester.getTopLeft(entry);
      expect(initialPosition.dy, greaterThanOrEqualTo(tester.getBottomLeft(resultList).dy));
      await tester.drag(resultList, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(entry), initialPosition);
      if (automatic) {
        await tester.pump(const Duration(seconds: 6));
      } else {
        await tester.tap(entry);
      }
      await tester.pumpAndSettle();
      expect(find.byType(RoomScreen), findsOneWidget);
      expect(find.text('발표 순서'), findsOneWidget);
      expect(tester.widget<RoomScreen>(find.byType(RoomScreen)).controller.kingPersonality, KingPersonality.iron);
      expect(find.text('ab7x'), findsOneWidget);
      expect(entry, findsNothing);

      await tester.tap(find.text('회의 기록 열기'));
      await tester.pumpAndSettle();
      expect(find.textContaining('점심 메뉴'), findsOneWidget);
      expect(find.textContaining('발표 순서'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
