import 'dart:ui';
import 'package:path_drawing/path_drawing.dart';
import '../models/layer_settings.dart';
import '../models/svg_node.dart';
import 'affine.dart';
import 'contour_sampler.dart';
import 'fill_lines.dart';
import 'fill_toolpath.dart';
import 'path_offset.dart';

const double _sampleStep = 0.1; // mm per sample along the objects' edges

/// The objects a negative fill of [group] must never touch, as paths in the
/// same space as [groupTransform] (the group's accumulated transform).
///
/// Rule: every visible path in the group's subtree, whatever its own
/// operation (a child set to e.g. Cut still blocks the fill and is burned
/// separately). Kept in this one function so the rule is easy to change.
List<Path> negativeFillObstacles(SvgNode group, SvgAffine groupTransform) {
  final out = <Path>[];
  void visit(SvgNode node, SvgAffine parent) {
    if (!node.enabled) return;
    final t = parent.multiply(SvgAffine.fromSvgString(node.transform));
    final data = node.pathData;
    if (data != null) {
      try {
        out.add(parseSvgPathData(data).transform(t.toFloat64()));
      } catch (_) {}
    }
    for (final c in node.children) {
      visit(c, t);
    }
  }

  for (final c in group.children) {
    visit(c, groupTransform);
  }
  return out;
}

/// Negative-fill toolpath: hatch (and optional outline) covering [area]
/// outside every one of [obstacles], burned with a spot of [spotDiameter].
/// The spot centre stays half a spot away from each obstacle and inside
/// [area], so the burn reaches the obstacles' edges but never enters them.
/// Gaps narrower than the spot stay unburned — there is no edge fallback as
/// in [computeFillToolpath], since that would burn onto an obstacle.
/// The outline runs only around the obstacles: along the edge of [area] the
/// hatch already ends cleanly, so the region's border there is left out.
FillToolpath computeNegativeFillToolpath(
  Rect area,
  List<Path> obstacles, {
  required FillDirection direction,
  required double linesPerMm,
  required double spotDiameter,
  required bool outline,
}) {
  final region = PathOffset.regionAroundObjects(
    area,
    [
      for (final p in obstacles)
        samplePathContours(p, step: _sampleStep, minDistSq: 1e-6),
    ],
    spotDiameter / 2,
  );
  if (region.isEmpty) return const FillToolpath(lines: [], outline: []);

  return FillToolpath(
    lines: computeFillLinesForRegions(
        [(contours: region, inset: 0.0)], direction, linesPerMm),
    outline: outline
        ? _withoutFrameEdges(region, area.deflate(spotDiameter / 2))
        : const [],
  );
}

/// [contours] (closed) with every segment lying on an edge of [frame] cut
/// out: a contour that is all frame disappears, one that runs partly along
/// the frame (an obstacle touching the area's edge) becomes open runs.
List<List<Offset>> _withoutFrameEdges(List<List<Offset>> contours, Rect frame) {
  const eps = 2e-3; // above clipper's 0.001 mm rounding
  bool on(double v, double edge) => (v - edge).abs() < eps;
  bool onFrame(Offset a, Offset b) =>
      (on(a.dx, frame.left) && on(b.dx, frame.left)) ||
      (on(a.dx, frame.right) && on(b.dx, frame.right)) ||
      (on(a.dy, frame.top) && on(b.dy, frame.top)) ||
      (on(a.dy, frame.bottom) && on(b.dy, frame.bottom));

  final out = <List<Offset>>[];
  for (final c in contours) {
    final n = c.length - 1; // segments; c[n] repeats c[0]
    var start = -1;
    for (var i = 0; i < n; i++) {
      if (onFrame(c[i], c[i + 1])) {
        start = i;
        break;
      }
    }
    if (start < 0) {
      out.add(c);
      continue;
    }
    // Walk once round from just after a frame segment, so no run wraps.
    var run = <Offset>[];
    for (var k = 1; k <= n; k++) {
      final i = (start + k) % n;
      if (onFrame(c[i], c[i + 1])) {
        if (run.length >= 2) out.add(run);
        run = <Offset>[];
      } else {
        if (run.isEmpty) run.add(c[i]);
        run.add(c[i + 1]);
      }
    }
  }
  return out;
}
