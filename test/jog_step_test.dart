import 'package:flutter_test/flutter_test.dart';

import 'package:easy_grbl/machines/common_settings.dart';
import 'package:easy_grbl/machines/machine_settings.dart';
import 'package:easy_grbl/services/grbl_mock_service.dart';

void main() {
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
