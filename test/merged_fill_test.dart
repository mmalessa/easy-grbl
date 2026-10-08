import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:easy_grbl/geometry/fill_toolpath.dart';
import 'package:easy_grbl/machines/gcode/gcode_generator.dart';
import 'package:easy_grbl/machines/machine_mode.dart';
import 'package:easy_grbl/machines/machine_settings.dart';
import 'package:easy_grbl/models/layer_settings.dart';
import 'package:easy_grbl/models/operation_type.dart';
import 'package:easy_grbl/models/svg_document.dart';
import 'package:easy_grbl/models/svg_node.dart';
import 'package:easy_grbl/models/svg_node_type.dart';
import 'package:easy_grbl/services/job_step_counter.dart';

const _spot = 0.4;

FillToolpath _merged(List<Rect> rects, {bool outline = true}) =>
    computeMergedFillToolpath([for (final r in rects) Path()..addRect(r)],
        direction: FillDirection.horizontal,
        linesPerMm: 1,
        spotDiameter: _spot,
        outline: outline);

SvgNode _path(String id, String d, [LayerSettings? s]) => SvgNode(
    id: id,
    label: id,
    type: SvgNodeType.path,
    pathData: d,
    settings: s ?? LayerSettings());

/// A Fill layer with two squares side by side (3 mm gap) and a third object
/// with its own Fill settings.
SvgDocument _doc() => SvgDocument(
      viewBox: const Rect.fromLTWH(0, 0, 40, 20),
      roots: [
        SvgNode(
          id: 'layer',
          label: 'Layer',
          type: SvgNodeType.group,
          settings: LayerSettings(
              operationType: OperationType.fill,
              linesPerMm: 1,
              fillOutline: false),
          children: [
            _path('a', 'M 2,2 L 10,2 L 10,10 L 2,10 Z'),
            _path('b', 'M 13,2 L 21,2 L 21,10 L 13,10 Z'),
            _path('own', 'M 30,2 L 38,2 L 38,10 L 30,10 Z',
                LayerSettings(operationType: OperationType.fill, linesPerMm: 1)),
          ],
        ),
      ],
    );

void main() {
  group('computeMergedFillToolpath', () {
    test('separate shapes share scanlines, all running one way per row', () {
      final tp = _merged([
        const Rect.fromLTWH(0, 0, 10, 10),
        const Rect.fromLTWH(15, 0, 10, 10),
      ], outline: false);
      // 10 scanlines, two segments each.
      expect(tp.lines, hasLength(20));
      final ys = tp.lines.map((l) => l.$1.dy).toSet();
      expect(ys, hasLength(10));
      for (var i = 0; i < tp.lines.length; i += 2) {
        final (a, b) = (tp.lines[i], tp.lines[i + 1]);
        expect(a.$1.dy, b.$1.dy);
        final forward = a.$1.dx < a.$2.dx;
        expect(b.$1.dx < b.$2.dx, forward);
        // The second segment continues past the first, no turning back.
        expect(forward ? b.$1.dx > a.$2.dx : b.$1.dx < a.$2.dx, isTrue);
        // Rows alternate direction.
        if (i >= 2) {
          expect(forward, isNot(tp.lines[i - 2].$1.dx < tp.lines[i - 2].$2.dx));
        }
      }
    });

    test('overlapping shapes burn once, outlined along their union', () {
      final tp = _merged([
        const Rect.fromLTWH(0, 0, 10, 10),
        const Rect.fromLTWH(5, 5, 10, 10),
      ]);
      // No two hatch segments on the same scanline overlap.
      final byRow = <double, List<(double, double)>>{};
      for (final (a, b) in tp.lines) {
        final lo = a.dx < b.dx ? a.dx : b.dx;
        final hi = a.dx < b.dx ? b.dx : a.dx;
        byRow.putIfAbsent(a.dy, () => []).add((lo, hi));
      }
      for (final spans in byRow.values) {
        expect(spans, hasLength(1));
      }
      // A row crossing both squares is one span from 0.2 to 14.8.
      final y = byRow.keys.firstWhere((y) => y > 5.5 && y < 9.5);
      final (lo, hi) = byRow[y]!.single;
      expect(lo, closeTo(0.2, 0.01));
      expect(hi, closeTo(14.8, 0.01));
      // One outline around the union, not one per square.
      expect(tp.outline, hasLength(1));
    });

    test("a hole stays filled where another shape covers it", () {
      final ring = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(const Rect.fromLTWH(0, 0, 20, 20))
        ..addRect(const Rect.fromLTWH(5, 5, 10, 10));
      final plug = Path()..addRect(const Rect.fromLTWH(4, 4, 12, 12));
      final tp = computeMergedFillToolpath([ring, plug],
          direction: FillDirection.vertical,
          linesPerMm: 1,
          spotDiameter: _spot,
          outline: true);
      // Every vertical scanline is one span from top to bottom.
      expect(tp.lines, hasLength(20));
      expect(tp.outline, hasLength(1));
    });
  });

  group('G-code', () {
    final gcode = GcodeGenerator.generate(_doc(), 'm.svg', const MachineSettings());

    test('a layer\'s objects burn as one fill, an own-settings object apart',
        () {
      expect(RegExp(r'; --- Layer \[Fill\]  objects:2 ').allMatches(gcode),
          hasLength(1));
      expect(RegExp(r'; --- own \[Fill\] ').allMatches(gcode), hasLength(1));
    });

    test('a short gap on a scanline is crossed at S0 (laser)', () {
      expect(gcode, contains(RegExp(r'G1 X\d+\.\d+ Y\d+\.\d+ S0\nG1 X')));
    });

    test('a mill never crosses a gap with the spindle at S0', () {
      final mill = GcodeGenerator.generate(_doc(), 'm.svg',
          const MachineSettings(machineType: MachineType.mill));
      expect(mill, isNot(contains(RegExp(r'^G1 .* S0$', multiLine: true))));
    });

    test('job summary counts each fill batch once', () {
      expect(countJobSteps(_doc().roots), (paths: 2, passes: 2));
    });
  });
}
