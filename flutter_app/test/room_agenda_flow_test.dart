import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:king/src/screens/room_screen.dart';
import 'package:king/src/widgets/royal_widgets.dart';

import '../tool/agenda_preview.dart';

void main() {
  testWidgets('a host starts another agenda and a participant opens it in the same council',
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
    final confirm = find.widgetWithText(FilledButton, '다음 안건 시작');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(find.byType(TextField), '발표 순서');
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.byType(RoomScreen), findsOneWidget);
    expect(find.textContaining('안건 2'), findsWidgets);
    expect(find.text('발표 순서'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, '참가자'));
    await tester.pumpAndSettle();
    final check = find.widgetWithText(RoyalButton, '다음 안건 확인');
    await tester.scrollUntilVisible(check, 160);
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(find.byType(RoomScreen), findsOneWidget);
    expect(find.text('발표 순서'), findsOneWidget);
    expect(find.text('ab7x'), findsOneWidget);

    await tester.tap(find.text('회의 기록 열기'));
    await tester.pumpAndSettle();
    expect(find.textContaining('점심 메뉴'), findsOneWidget);
    expect(find.textContaining('발표 순서'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
