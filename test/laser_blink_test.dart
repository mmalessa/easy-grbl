import 'package:flutter_test/flutter_test.dart';

import 'package:easy_grbl/machines/machine_mode.dart';
import 'package:easy_grbl/machines/machine_settings.dart';
import 'package:easy_grbl/services/grbl_mock_service.dart';

void main() {
  const lit = 'G1 F100 M3 S1'; // 0.1 % of the default S max 1000
  const dark = 'M5 S0';

  late GrblMockService grbl;
  List<String> sent() => [
        for (final e in grbl.commLog)
          if (!e.rx) e.text,
      ];

  // testWidgets gives a fake clock and fails on timers left running.
  void run(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      grbl = GrblMockService()
        ..connected = true
        ..setLaserBlink(true);
      await body(tester);
      grbl.dispose();
    });
  }

  const ms = Duration(milliseconds: 1);

  run('flashes for 10 ms every second until switched off', (tester) async {
    grbl.setLaserPower(2); // steady power must not matter
    expect(sent(), isEmpty);
    grbl.setLaserOn(true);
    await tester.pump(ms * 9);
    expect(sent(), [lit]);
    await tester.pump(ms);
    expect(sent(), [lit, dark]);
    await tester.pump(ms * 989);
    expect(sent(), [lit, dark]);
    await tester.pump(ms);
    expect(sent(), [lit, dark, lit]);

    grbl.setLaserOn(false); // in the middle of a flash
    await tester.pump(const Duration(seconds: 5));
    expect(sent(), [lit, dark, lit, dark]);
    expect(grbl.laserOn, isFalse);
  });

  run('is dark during a jog and resumes afterwards', (tester) async {
    grbl.setLaserOn(true);
    grbl.jog(100, 0, 0); // 2 s; the flash ends before the jog is sent
    expect(sent(), [lit, dark, startsWith(r'$J=')]);
    await tester.pump(ms * 1900);
    expect(sent(), hasLength(3));
    await tester.pump(const Duration(seconds: 2));
    expect(sent().skip(3).take(2), [lit, dark]);
    expect(grbl.laserOn, isTrue);

    grbl.jog(100, 0, 0);
    await tester.pump(ms * 500);
    grbl.setLaserOn(false);
    expect((grbl.laserOn, grbl.laserOffPending), (false, false));
    final count = sent().length;
    await tester.pump(const Duration(seconds: 5));
    expect(sent(), hasLength(count));
  });

  run('a run ends the flash and the blinking', (tester) async {
    grbl.setLaserOn(true);
    grbl.homeAll();
    expect(sent().where((c) => c == dark), hasLength(1));
    await tester.pump(const Duration(seconds: 5));
    expect(sent().where((c) => c == lit), hasLength(1));
    expect(grbl.laserOn, isFalse);
  });

  run('changing the mode or the machine leaves the laser off', (tester) async {
    grbl.setLaserOn(true);
    grbl.setLaserBlink(false);
    expect(grbl.laserOn, isFalse);
    expect(sent(), [lit, dark]);

    grbl.setLaserBlink(true);
    grbl.machineSettings =
        const MachineSettings(machineType: MachineType.mill);
    grbl.setLaserOn(true);
    await tester.pump(const Duration(seconds: 3));
    expect(sent(), [lit, dark]);
  });

  run('disconnecting stops blinking', (tester) async {
    grbl.setLaserOn(true);
    grbl.disconnect();
    await tester.pump(const Duration(seconds: 3));
    expect(sent(), [lit]);
  });
}
