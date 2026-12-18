import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:easy_grbl/machines/common_settings.dart';
import 'package:easy_grbl/machines/machine_mode.dart';
import 'package:easy_grbl/machines/machine_settings.dart';
import 'package:easy_grbl/services/grbl_mock_service.dart';
import 'package:easy_grbl/services/grbl_service.dart';
import 'package:easy_grbl/services/toolpath.dart';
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

  group('job corners', () {
    const extent = (left: 5.0, right: 45.0, bottom: 10.0, top: 30.0);

    Future<void> pumpPanel(WidgetTester tester, JobExtent? extent) =>
        tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: SizedBox(
                width: 290, child: JogPanel(service: grbl, jobExtent: extent)),
          ),
        ));

    testWidgets('are shown only with a job and home set', (tester) async {
      grbl = GrblMockService()..connected = true;
      addTearDown(grbl.dispose);
      final corner = find.byIcon(Icons.north_west);

      await pumpPanel(tester, extent);
      expect(corner, findsNothing);
      grbl.setOrigin();
      await tester.pump();
      expect(corner, findsOneWidget);

      await pumpPanel(tester, null);
      expect(corner, findsNothing);
      await pumpPanel(tester, extent);
      expect(corner, findsOneWidget);

      grbl.setMachineStatus(MachineStatus.alarm);
      grbl.setMachineStatus(MachineStatus.idle);
      await tester.pump();
      expect(corner, findsNothing);

      grbl.setOrigin();
      grbl.disconnect();
      grbl.connected = true;
      expect(grbl.homeSet, isFalse);
    });

    for (final type in MachineType.values) {
      testWidgets('move the tool there (${type.name})', (tester) async {
        grbl = GrblMockService()
          ..connected = true
          ..machineSettings = MachineSettings(machineType: type)
          ..setOrigin();
        addTearDown(grbl.dispose);
        await pumpPanel(tester, extent);
        for (final (icon, x, y) in [
          (Icons.north_west, 5.0, 30.0),
          (Icons.north_east, 45.0, 30.0),
          (Icons.south_east, 45.0, 10.0),
          (Icons.south_west, 5.0, 10.0),
        ]) {
          await tester.tap(find.byIcon(icon));
          await tester.pump(const Duration(seconds: 3));
          await tester.pump();
          expect((grbl.x, grbl.y), (x, y));
          expect(grbl.z, type == MachineType.mill ? 5 : 0);
        }
        // Only the mill is raised, once, before the first XY move.
        final sent = [
          for (final e in grbl.commLog)
            if (e.text.startsWith(r'$J')) e.text,
        ];
        expect(sent.take(type == MachineType.mill ? 2 : 1), [
          if (type == MachineType.mill) r'$J=G90 G21 Z5.000 F300',
          r'$J=G90 G21 X5.000 Y30.000 F3000',
        ]);
        expect(sent, hasLength(type == MachineType.mill ? 5 : 4));
      });
    }

    test('extent covers the feeds only, in machine coordinates', () {
      final data = ToolpathData(
        rapidPath: Path()..lineTo(500, 500),
        feeds: {
          Colors.red: Path()..addRect(const Rect.fromLTRB(15, 30, 40, 50)),
          Colors.blue: Path()
            ..moveTo(20, 60)
            ..lineTo(55, 60),
        },
      );
      expect(data.extentIn(const Rect.fromLTWH(10, 20, 100, 50)),
          (left: 5.0, right: 45.0, bottom: 10.0, top: 40.0));
    });
  });

  testWidgets('laser switched off during a jog goes off when it ends',
      (tester) async {
    await pump(tester);
    grbl.connected = true;
    grbl.setLaserOn(true);
    grbl.jog(50, 0, 0);
    await tester.pump(const Duration(milliseconds: 300));

    int m5Count() => grbl.commLog.where((e) => e.text == 'M5 S0').length;
    grbl.setLaserOn(false);
    expect(m5Count(), 0);
    expect((grbl.laserOn, grbl.laserOffPending), (true, true));

    await tester.pump(const Duration(seconds: 2));
    expect(grbl.x, 50);
    expect(m5Count(), 1);
    expect((grbl.laserOn, grbl.laserOffPending), (false, false));

    // The request is spent: the next jog leaves the laser alone.
    grbl.setLaserOn(true);
    grbl.jog(1, 0, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(grbl.laserOn, isTrue);
  });

  testWidgets('a jog switches off everything but the laser pointer',
      (tester) async {
    await pump(tester);
    grbl.connected = true;
    Future<int> m5ForJog() async {
      final before = grbl.commLog.where((e) => e.text == 'M5 S0').length;
      grbl.jog(1, 0, 0);
      await tester.pump(const Duration(seconds: 1));
      return grbl.commLog.where((e) => e.text == 'M5 S0').length - before;
    }

    expect(await m5ForJog(), 1); // state unknown after connecting
    expect(await m5ForJog(), 0); // known to be off
    grbl.homeAll(); // any run makes it unknown again
    await tester.pump(const Duration(seconds: 1));
    expect(await m5ForJog(), 1);

    grbl.setLaserOn(true);
    expect(await m5ForJog(), 0);
    expect(grbl.laserOn, isTrue);

    grbl.machineSettings =
        const MachineSettings(machineType: MachineType.mill);
    expect(await m5ForJog(), 1);
    expect(grbl.laserOn, isFalse);
  });

  group('STOP', () {
    final stop = find.text('STOP');

    Future<void> start(WidgetTester tester, double step) async {
      await pump(tester);
      grbl.connected = true;
      grbl.setOrigin();
      grbl.setStep(step);
      await tester.pump();
    }

    testWidgets('replaces the pads during a long jog and cancels it',
        (tester) async {
      await start(tester, 50); // 1 s at the default 50 mm/s
      grbl.setLaserOn(true);
      final panel = tester.getSize(find.byType(JogPanel));
      await tester.tap(find.byIcon(Icons.keyboard_arrow_right));
      await tester.pump(const Duration(milliseconds: 100));
      expect(stop, findsNothing);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(stop, findsOneWidget);
      expect(grbl.laserOn, isTrue);
      expect(find.byIcon(Icons.keyboard_arrow_right).hitTestable(),
          findsNothing);
      expect(tester.getSize(find.byType(JogPanel)), panel);

      await tester.tap(stop);
      await tester.pump();
      expect(grbl.isIdle, isTrue);
      expect(grbl.homeSet, isTrue);
      expect(grbl.laserOn, isFalse);
      expect([for (final e in grbl.commLog) if (!e.rx) e.text].reversed.take(2),
          ['M5 S0', '0x85 ; jog cancel']);
      final stoppedAt = grbl.x;
      expect(stoppedAt, inExclusiveRange(0, 50));

      // A second, late click still hits STOP rather than an arrow.
      expect(stop, findsOneWidget);
      await tester.tap(stop);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(grbl.x, stoppedAt);
      expect(stop, findsNothing);
      expect(find.byIcon(Icons.keyboard_arrow_right).hitTestable(),
          findsOneWidget);
    });

    testWidgets('does not flash for short steps', (tester) async {
      await start(tester, 1);
      await tester.tap(find.byIcon(Icons.keyboard_arrow_right));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(stop, findsNothing);
      }
      expect(grbl.x, 1);
    });

    testWidgets('stops a move home', (tester) async {
      await start(tester, 50);
      grbl.x = 80;
      await tester.tap(find.text('Go Home'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.tap(stop);
      await tester.pump(const Duration(seconds: 2));
      expect(grbl.isIdle, isTrue);
      expect(grbl.x, inExclusiveRange(0, 80));
    });
  });
}
