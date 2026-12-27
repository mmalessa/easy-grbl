import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:easy_grbl/geometry/svg_node_walker.dart';
import 'package:easy_grbl/machines/gcode/gcode_generator.dart';
import 'package:easy_grbl/machines/machine_settings.dart';
import 'package:easy_grbl/models/operation_type.dart';
import 'package:easy_grbl/models/svg_document.dart';
import 'package:easy_grbl/services/svg_tree_parser.dart';
import 'package:easy_grbl/services/toolpath.dart';

SvgDocument _parse(String attrs, String body) => SvgTreeParser.parse(
    '<svg xmlns="http://www.w3.org/2000/svg" $attrs>$body</svg>');

/// Where the origin and (100,100) of every path node end up on the sheet.
List<(Offset, Offset)> _placed(SvgDocument doc) {
  final out = <(Offset, Offset)>[];
  walkSvgNodes(doc.roots, (node, t, _, _) {
    if (node.pathData == null) return;
    out.add((t.apply(Offset.zero), t.apply(const Offset(100, 100))));
  });
  return out;
}

void _expectOffset(Offset actual, double x, double y) {
  expect(actual.dx, closeTo(x, 1e-6));
  expect(actual.dy, closeTo(y, 1e-6));
}

void main() {
  const line = '<path d="M 0,0 L 100,100"/>';

  test('physical size scales the viewBox to millimetres', () {
    final doc = _parse('width="90mm" height="90mm" viewBox="0 0 450 450"', line);
    expect(doc.viewBox, const Rect.fromLTWH(0, 0, 90, 90));
    _expectOffset(_placed(doc).single.$2, 20, 20);
  });

  test('the scale is applied once, outside the nodes own transforms', () {
    final doc = _parse(
        'width="50mm" height="50mm" viewBox="0 0 100 100"',
        '<g transform="translate(10,20)"><g transform="scale(2)">$line</g></g>');
    final (origin, end) = _placed(doc).single;
    _expectOffset(origin, 5, 10);
    _expectOffset(end, 105, 110);
  });

  test('viewBox origin moves to the sheet corner', () {
    final doc =
        _parse('width="50mm" height="50mm" viewBox="-20 100 100 100"', line);
    expect(doc.viewBox, const Rect.fromLTWH(0, 0, 50, 50));
    _expectOffset(_placed(doc).single.$1, 10, -50);
  });

  test('different proportions: fitted and centred on the sheet', () {
    final doc =
        _parse('width="80mm" height="50mm" viewBox="0 0 100 100"', line);
    expect(doc.viewBox, const Rect.fromLTWH(0, 0, 80, 50));
    final (origin, end) = _placed(doc).single;
    _expectOffset(origin, 15, 0);
    _expectOffset(end, 65, 50);
  });

  test('one physical dimension is enough', () {
    final doc = _parse('height="50mm" viewBox="0 0 200 100"', line);
    expect(doc.viewBox, const Rect.fromLTWH(0, 0, 100, 50));
  });

  test('pixels are 1/96 inch, with and without a viewBox', () {
    for (final vb in ['viewBox="0 0 96 96"', '']) {
      final doc = _parse('width="96px" height="96px" $vb', line);
      expect(doc.viewBox.width, closeTo(25.4, 1e-9));
      _expectOffset(_placed(doc).single.$2, 25.4 * 100 / 96, 25.4 * 100 / 96);
    }
  });

  test('mm size without a viewBox: sheet in mm, content in pixels', () {
    final doc = _parse('width="90mm" height="90mm"', line);
    expect(doc.viewBox.width, closeTo(90, 1e-9));
    _expectOffset(_placed(doc).single.$2, 25.4 * 100 / 96, 25.4 * 100 / 96);
  });

  test('no physical size, or 1 unit = 1 mm: nothing is transformed', () {
    for (final size in ['', 'width="100" height="60"', 'width="100mm" height="60mm"']) {
      final doc = _parse('$size viewBox="0 0 100 60"', line);
      expect(doc.viewBox, const Rect.fromLTWH(0, 0, 100, 60));
      expect(doc.roots.single.transform, isNull);
    }
  });

  group('the same drawing in other units gives', () {
    SvgDocument square(double unitsPerMm) {
      final u = unitsPerMm;
      final doc = _parse(
          'width="50mm" height="50mm" viewBox="0 0 ${50 * u} ${50 * u}"',
          '<rect x="${10 * u}" y="${5 * u}" width="${20 * u}" height="${20 * u}"/>');
      doc.roots.single.settings.operationType = OperationType.engrave;
      return doc;
    }

    List<Offset> feeds(double unitsPerMm) {
      final gcode = GcodeGenerator.generate(
          square(unitsPerMm), 'x.svg', MachineSettings());
      return [
        for (final m
            in RegExp(r'^G1 X(\S+) Y(\S+)', multiLine: true).allMatches(gcode))
          Offset(double.parse(m.group(1)!), double.parse(m.group(2)!)),
      ];
    }

    test('G-code of the same size and point spacing', () {
      // 80 mm of outline sampled every 0.1 mm, whatever the units.
      for (final u in [1.0, 5.0, 1 / 25.4]) {
        final pts = feeds(u);
        expect(pts.length, closeTo(800, 3), reason: '$u units per mm');
        final box = pts.fold(Rect.fromPoints(pts.first, pts.first),
            (r, p) => r.expandToInclude(Rect.fromPoints(p, p)));
        expect(box.left, closeTo(10, 0.01));
        expect(box.right, closeTo(30, 0.01));
        expect(box.top, closeTo(25, 0.01));
        expect(box.bottom, closeTo(45, 0.01));
      }
    });

    test('the same job extent', () {
      final e = computeJobExtent(square(5), null)!;
      expect(e.left, closeTo(10, 0.01));
      expect(e.right, closeTo(30, 0.01));
      expect(e.bottom, closeTo(25, 0.01));
      expect(e.top, closeTo(45, 0.01));
    });
  });
}
