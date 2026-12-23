import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:easy_grbl/app/easy_grbl.dart';

void main() {
  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(EasyGrbl(key: UniqueKey()));
    await tester.pumpAndSettle();
  }

  testWidgets('laser power and blink mode survive a restart', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pumpApp(tester);
    final slider = find.byType(Slider);
    expect(tester.widget<Slider>(slider).value, 1.0);
    expect(find.byIcon(Icons.flash_off), findsOneWidget);
    // The toggle sits to the right of the slider.
    expect(tester.getTopLeft(find.byIcon(Icons.flash_off)).dx,
        greaterThan(tester.getTopRight(slider).dx));

    await tester.drag(slider, const Offset(500, 0));
    await tester.pumpAndSettle();
    expect(find.text('2.0%'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.flash_off));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble('laser_pointer_power'), 2.0);
    expect(prefs.getBool('laser_pointer_blink'), isTrue);

    await pumpApp(tester); // a new HomeScreen loads everything again
    expect(find.byIcon(Icons.flash_on), findsOneWidget);
    expect(find.text('0.1%'), findsOneWidget);
    expect(tester.widget<Slider>(slider).onChanged, isNull);

    await tester.tap(find.byIcon(Icons.flash_on));
    await tester.pumpAndSettle();
    expect(find.text('2.0%'), findsOneWidget);
    expect(prefs.getBool('laser_pointer_blink'), isFalse);
  });
}
