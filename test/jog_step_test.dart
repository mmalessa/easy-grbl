import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:easy_grbl/machines/common_settings.dart';
import 'package:easy_grbl/machines/machine_settings.dart';
import 'package:easy_grbl/services/grbl_mock_service.dart';
import 'package:easy_grbl/widgets/jog_panel.dart';

void main() {
  late GrblMockService grbl;

  Future<void> pump(WidgetTester tester, {ScrollController? scroll}) async {
    grbl = GrblMockService();
    addTearDown(grbl.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          controller: scroll,
          child: Column(children: [
            SizedBox(width: 290, child: JogPanel(service: grbl)),
            const SizedBox(height: 2000),
          ]),
        ),
      ),
    ));
  }

  testWidgets('+/- walk through the XY and Z steps and stop at the ends',
      (tester) async {
    await pump(tester);

    Future<List<double>> walk(
        Finder button, double Function() step, int taps) async {
      final seen = <double>[];
      for (var i = 0; i < taps; i++) {
        await tester.tap(button);
        await tester.pump();
        seen.add(step());
      }
      return seen;
    }

    final add = find.byIcon(Icons.add);
    final remove = find.byIcon(Icons.remove);
    expect(await walk(add.first, () => grbl.stepMm, 3), [20, 50, 50]);
    expect(await walk(remove.first, () => grbl.stepMm, 6),
        [20, 10, 1, 0.1, 0.01, 0.01]);
    expect(await walk(add.last, () => grbl.stepMmZ, 3), [1, 10, 10]);
    expect(await walk(remove.last, () => grbl.stepMmZ, 4), [1, 0.1, 0.01, 0.01]);
  });

  testWidgets('mouse wheel changes the step without scrolling the panel',
      (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await pump(tester, scroll: scroll);

    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    pointer.hover(tester.getCenter(find.text('10 mm')));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 50)));
    await tester.pump();
    expect(grbl.stepMm, 1);
    expect(scroll.offset, 0);

    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -50)));
    expect(grbl.stepMm, 10);
  });

  testWidgets('clicking the value opens the list', (tester) async {
    await pump(tester);
    await tester.tap(find.text('10 mm'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('50 mm'));
    await tester.pumpAndSettle();
    expect(grbl.stepMm, 50);
    expect(grbl.stepMmZ, 0.1);
  });

  testWidgets('jog speed comes from settings, not from the jog step',
      (tester) async {
    for (final step in [0.01, 50.0]) {
      final grbl = GrblMockService()
        ..connected = true
        ..machineSettings = const MachineSettings(
            common: CommonSettings(jogSpeedXy: 40, jogSpeedZ: 2.5))
        ..setStep(step);
      Future<String> sent(double dx, double dy, double dz) async {
        grbl.jog(dx, dy, dz);
        final cmd = grbl.commLog.lastWhere((e) => !e.rx).text;
        await tester.pump(const Duration(seconds: 3));
        return cmd;
      }

      expect(await sent(step, 0, 0), endsWith('F2400'));
      expect(await sent(0, 0, 1), r'$J=G91 G21 Z1.000 F150');
      expect(await sent(1, 0, 1), endsWith('F150'));
      grbl.dispose();
    }
  });
}
