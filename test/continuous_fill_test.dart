import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:easy_grbl/machines/gcode/gcode_generator.dart';
import 'package:easy_grbl/machines/laser/laser_settings.dart';
import 'package:easy_grbl/machines/machine_mode.dart';
import 'package:easy_grbl/machines/machine_settings.dart';
import 'package:easy_grbl/models/layer_settings.dart';
import 'package:easy_grbl/models/operation_type.dart';
import 'package:easy_grbl/models/svg_document.dart';
import 'package:easy_grbl/models/svg_node.dart';
import 'package:easy_grbl/models/svg_node_type.dart';
import 'package:easy_grbl/services/toolpath.dart';

/// Three 2 mm wide, 2 mm high tracks: a 2 mm gap, then a 14 mm one.
SvgDocument _doc(FillDirection direction) {
  final vertical = direction == FillDirection.vertical;
  String rect(double a) => vertical
      ? 'M 10,$a L 12,$a L 12,${a + 2} L 10,${a + 2} Z '
      : 'M $a,10 L ${a + 2},10 L ${a + 2},12 L $a,12 Z ';
  return SvgDocument(viewBox: const Rect.fromLTWH(0, 0, 40, 40), roots: [
    SvgNode(
      id: 't',
      label: 't',
      type: SvgNodeType.path,
      pathData: rect(10) + rect(14) + rect(30),
      settings: LayerSettings(
          operationType: OperationType.fill,
          fillDirection: direction,
          linesPerMm: 1,
          speedMmS: 50,
          fillOutline: false),
    ),
  ]);
}

MachineSettings _laser({double overscan = 0}) =>
    MachineSettings(laser: LaserSettings(fillOverscan: overscan));

/// The fill's own lines, from its comment to the blank line after it.
List<String> _fill(SvgDocument doc, MachineSettings s) {
  final lines = GcodeGenerator.generate(doc, 'x', s).split('\n');
  final start = lines.indexWhere((l) => l.contains('[Fill]')) + 1;
  return lines.sublist(start, lines.indexOf('', start));
}

void main() {
  test('a laser fill is one M4 run switched by S alone', () {
    expect(_fill(_doc(FillDirection.horizontal), _laser()), [
      'M5 S0',
      'G0 X10.050 Y29.450',
      'M4 S0',
      'G1 X11.950 Y29.450 S800 F3000',
      'G1 X14.050 Y29.450 S0', // short gap: constant speed
      'G1 X15.950 Y29.450 S800',
      'G0 X30.050 Y29.450 S0', // long gap: rapid
      'G1 X31.950 Y29.450 S800',
      'G1 X31.950 Y28.450 S0', // next scanline, the other way
      'G1 X30.050 Y28.450 S800',
      'G0 X15.950 Y28.450 S0',
      'G1 X14.050 Y28.450 S800',
      'G1 X11.950 Y28.450 S0',
      'G1 X10.050 Y28.450 S800',
      'M5 S0',
    ]);
  });

  test('overscan extends both ends of every scanline with the beam off', () {
    final fill = _fill(_doc(FillDirection.horizontal), _laser(overscan: 3));
    expect(fill.sublist(1, 5), [
      'G0 X7.050 Y29.450',
      'M4 S0',
      'G1 X10.050 Y29.450 S0 F3000',
      'G1 X11.950 Y29.450 S800',
    ]);
    expect(fill.sublist(8, 12), [
      'G1 X31.950 Y29.450 S800',
      'G1 X34.950 Y29.450 S0',
      'G1 X34.950 Y28.450 S0',
      'G1 X31.950 Y28.450 S0',
    ]);
    expect(fill.sublist(fill.length - 2), ['G1 X7.050 Y28.450 S0', 'M5 S0']);
  });

  test('overscan follows the scan direction and is part of the job extent', () {
    for (final (direction, dx, dy) in [
      (FillDirection.horizontal, 3.0, 0.0),
      (FillDirection.vertical, 0.0, 3.0),
    ]) {
      final doc = _doc(direction);
      final plain = computeJobExtent(doc, computeToolpath(doc, _laser()))!;
      final over =
          computeJobExtent(doc, computeToolpath(doc, _laser(overscan: 3)))!;
      expect(plain.left - over.left, closeTo(dx, 1e-3));
      expect(over.right - plain.right, closeTo(dx, 1e-3));
      expect(plain.bottom - over.bottom, closeTo(dy, 1e-3));
      expect(over.top - plain.top, closeTo(dy, 1e-3));
    }
  });

  test('a mill ignores overscan and keeps switching per segment', () {
    final doc = _doc(FillDirection.horizontal);
    MachineSettings mill(double overscan) => MachineSettings(
        machineType: MachineType.mill,
        laser: LaserSettings(fillOverscan: overscan));
    expect(_fill(doc, mill(3)), _fill(doc, mill(0)));
    expect(computeToolpath(doc, mill(3))?.overscan, isNull);
  });
}
