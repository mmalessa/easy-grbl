import 'dart:ui';
import 'package:clipper2/clipper2.dart';

/// Offsets closed cut-path contours by a tool-radius amount (kerf
/// compensation), backed by the clipper2 polygon-offsetting engine — a
/// hand-rolled per-vertex normal offset would self-intersect on concave
/// corners, which is a correctness problem for a tool that removes real
/// material.
class PathOffset {
  static const double _scale = 1000.0; // mm -> clipper integer micro-units
  static const double _closeToleranceMm = 0.01;

  static bool isClosed(List<Offset> pts) =>
      pts.length >= 3 && (pts.first - pts.last).distance < _closeToleranceMm;

  /// Offsets a closed contour by [deltaMm] (positive grows the shape
  /// outward, negative shrinks it inward — clipper2's ClipperOffset
  /// normalizes this internally regardless of the input contour's winding
  /// direction). Returns [pts] unchanged if the offset is negligible, the
  /// contour isn't closed (open paths have no "inside"), or the offset
  /// consumes the whole shape (falls back rather than vanishing the cut).
  static List<Offset> offsetClosedContour(List<Offset> pts, double deltaMm) {
    if (deltaMm.abs() < 1e-6 || !isClosed(pts)) return pts;

    final coords = <double>[];
    for (final p in pts) {
      coords.add(p.dx);
      coords.add(p.dy);
    }
    final path64 = PathDExt.from(coords).scaledPath64(_scale);

    final offsetter = ClipperOffset()
      ..addPath(path64, joinType: JoinType.round, endType: EndType.polygon);
    final result = offsetter.execute(delta: deltaMm * _scale);
    if (result.isEmpty) return pts;

    result.sort((a, b) => b.area.abs().compareTo(a.area.abs()));
    final out = result.first
        .scaledPathD(1 / _scale)
        .map((p) => Offset(p.x, p.y))
        .toList();
    if (out.isNotEmpty &&
        (out.first - out.last).distance > _closeToleranceMm) {
      out.add(out.first);
    }
    return out;
  }

  /// Shrinks the filled region bounded by [contours] (even-odd, like an SVG
  /// fill) by [deltaMm]: outer edges move inward and holes grow, so a tool of
  /// radius [deltaMm] running on the result never leaves the region. Every
  /// returned contour is closed (first point repeated last). Returns an empty
  /// list when the region is narrower than 2×[deltaMm] everywhere.
  static List<List<Offset>> insetFilledRegion(
      List<List<Offset>> contours, double deltaMm) {
    final paths = <Path64>[
      for (final c in contours)
        if (c.length >= 3)
          PathDExt.from([for (final p in c) ...[p.dx, p.dy]])
              .scaledPath64(_scale),
    ];
    if (paths.isEmpty) return const [];

    // Normalise to non-overlapping polygons with holes oriented opposite to
    // their outers — ClipperOffset tells holes apart by orientation only.
    final region = Clipper.union(subject: paths, fillRule: FillRule.evenOdd);
    final offsetter = ClipperOffset()
      ..addPaths(region, joinType: JoinType.round, endType: EndType.polygon);
    final result = offsetter.execute(delta: -deltaMm * _scale);

    return _closedContours(result);
  }

  /// The region a tool of radius [deltaMm] may run in while staying inside
  /// [area] and never touching any of [objects]: [area] shrunk by [deltaMm]
  /// minus every object grown by [deltaMm]. Each object is a list of
  /// contours — closed ones bound its filled region (even-odd, like an SVG
  /// fill), open ones are lines the tool keeps [deltaMm] away from. Every
  /// returned contour is closed (first point repeated last); the list is
  /// empty when no room is left.
  static List<List<Offset>> regionAroundObjects(
      Rect area, List<List<List<Offset>>> objects, double deltaMm) {
    final delta = deltaMm * _scale;
    final grown = <Path64>[];
    for (final contours in objects) {
      final closed = <Path64>[];
      final open = <Path64>[];
      for (final c in contours) {
        if (isClosed(c)) {
          closed.add(_toPath64(c));
        } else if (c.length >= 2) {
          open.add(_toPath64(c));
        }
      }
      if (closed.isNotEmpty) {
        final region =
            Clipper.union(subject: closed, fillRule: FillRule.evenOdd);
        grown.addAll((ClipperOffset()
              ..addPaths(region,
                  joinType: JoinType.round, endType: EndType.polygon))
            .execute(delta: delta));
      }
      if (open.isNotEmpty) {
        grown.addAll((ClipperOffset()
              ..addPaths(open, joinType: JoinType.round, endType: EndType.round))
            .execute(delta: delta));
      }
    }

    final frame = (ClipperOffset()
          ..addPath(
              _toPath64([
                area.topLeft, area.topRight, area.bottomRight, area.bottomLeft,
              ]),
              joinType: JoinType.miter,
              endType: EndType.polygon))
        .execute(delta: -delta);
    if (frame.isEmpty) return const [];

    // Offset outputs share one orientation convention (outers vs. holes), so
    // non-zero treats overlapping grown objects as one solid obstacle.
    return _closedContours(Clipper.difference(
        subject: frame, clip: grown, fillRule: FillRule.nonZero));
  }

  /// Union of [regions], each a list of closed contours as returned by
  /// [insetFilledRegion] (outers and holes in opposite orientations). A hole
  /// of one region stays filled where another region covers it. Every
  /// returned contour is closed (first point repeated last).
  static List<List<Offset>> unionRegions(List<List<List<Offset>>> regions) {
    Paths64? acc;
    for (final r in regions) {
      final paths = <Path64>[
        for (final c in r)
          if (c.length >= 3) _toPath64(c),
      ];
      if (paths.isEmpty) continue;
      // Non-zero is applied to subject and clip separately, so each region's
      // holes cancel against its own outer only.
      acc = acc == null
          ? Clipper.union(subject: paths, fillRule: FillRule.nonZero)
          : Clipper.union(
              subject: acc, clip: paths, fillRule: FillRule.nonZero);
    }
    return acc == null ? const [] : _closedContours(acc);
  }

  static Path64 _toPath64(List<Offset> pts) =>
      PathDExt.from([for (final p in pts) ...[p.dx, p.dy]])
          .scaledPath64(_scale);

  static List<List<Offset>> _closedContours(Paths64 paths) => [
        for (final p in paths)
          if (p.length >= 3)
            [
              for (final q in p.scaledPathD(1 / _scale)) Offset(q.x, q.y),
              Offset(p.first.x / _scale, p.first.y / _scale),
            ],
      ];
}
