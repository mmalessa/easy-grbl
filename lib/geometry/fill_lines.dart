import 'dart:ui';
import '../models/layer_settings.dart';

const double _sampleStep = 0.1; // mm per sample along contour edges

/// One region for [computeFillLinesForRegions]: closed [contours] bounding a
/// filled area (even-odd), whose hatch is shortened by [inset] at both ends
/// and kept [inset] inside the region's band across the scan direction.
typedef FillRegion = ({List<List<Offset>> contours, double inset});

/// Computes fill line segments in SVG space using scanline intersection.
/// Returns pairs (start, end) in alternating directions (boustrophedon).
/// Handles compound paths (e.g. shapes with holes) correctly via even-odd rule.
///
/// [inset] shrinks each line segment by this amount on both ends and narrows
/// the scanline band accordingly — use spotSize/2 to avoid double-burning
/// when an outline pass is also generated.
List<(Offset, Offset)> computeFillLines(
  Path path,
  FillDirection direction,
  double linesPerMm, {
  double inset = 0.0,
}) {
  // Build one closed polygon per contour — do NOT connect contours to each
  // other.  A naïve single boundary list would create spurious segments
  // between subpaths (e.g. the closing point of an outer circle joined to
  // the first point of the inner hole), producing wrong crossings and
  // filling areas that should remain empty.
  final contours = <List<Offset>>[];
  for (final metric in path.computeMetrics()) {
    if (metric.length < 0.001) continue;
    final pts = <Offset>[];
    var d = 0.0;
    while (d <= metric.length) {
      final t = metric.getTangentForOffset(d);
      if (t != null) pts.add(t.position);
      d += _sampleStep;
    }
    if (pts.length >= 2) contours.add(pts);
  }
  return computeFillLinesForRegions(
      [(contours: contours, inset: inset)], direction, linesPerMm);
}

/// Hatches all [regions] together as one raster: every scanline runs across
/// the whole set and burns only where it is over a region, so separate
/// objects share lines instead of being filled one after another. Where
/// regions overlap the line burns once. Within a scanline all segments run
/// the same way (in order, so the gaps between them can be crossed without
/// turning back); the direction alternates from one scanline to the next.
List<(Offset, Offset)> computeFillLinesForRegions(
  List<FillRegion> regions,
  FillDirection direction,
  double linesPerMm,
) {
  // Vertical hatching is horizontal hatching with X and Y swapped.
  final vertical = direction == FillDirection.vertical;
  Offset swap(Offset p) => vertical ? Offset(p.dy, p.dx) : p;

  final scan = <_ScanRegion>[];
  for (final r in regions) {
    final contours = <List<Offset>>[];
    var top = double.infinity, bottom = double.negativeInfinity;
    for (final c in r.contours) {
      if (c.length < 2) continue;
      final pts = [for (final p in c) swap(p)];
      if (pts.first != pts.last) pts.add(pts.first); // close back to start
      for (final p in pts) {
        if (p.dy < top) top = p.dy;
        if (p.dy > bottom) bottom = p.dy;
      }
      contours.add(pts);
    }
    if (contours.isEmpty || bottom <= top) continue;
    scan.add(_ScanRegion(contours, top, bottom, r.inset < 0 ? 0.0 : r.inset));
  }
  if (scan.isEmpty) return const [];

  final step = 1.0 / linesPerMm;
  final result = <(Offset, Offset)>[];
  final first = scan
      .map((r) => r.top + (r.inset > step * 0.5 ? r.inset : step * 0.5))
      .reduce((a, b) => a < b ? a : b);
  final last = scan.map((r) => r.bottom - r.inset).reduce((a, b) => a > b ? a : b);

  var forward = true;
  for (var i = 0;; i++) {
    final y = first + i * step;
    if (y >= last) break;

    final spans = <(double, double)>[];
    for (final r in scan) {
      if (y < r.top + r.inset || y >= r.bottom - r.inset) continue;
      final xs = _crossingsX(r.contours, y);
      for (var k = 0; k + 1 < xs.length; k += 2) {
        final a = xs[k] + r.inset;
        final b = xs[k + 1] - r.inset;
        if (a < b) spans.add((a, b));
      }
    }
    if (spans.isEmpty) continue;

    // Merge overlapping spans so shared areas burn once.
    spans.sort((p, q) => p.$1.compareTo(q.$1));
    final merged = <(double, double)>[spans.first];
    for (final s in spans.skip(1)) {
      final m = merged.last;
      if (s.$1 <= m.$2) {
        if (s.$2 > m.$2) merged.last = (m.$1, s.$2);
      } else {
        merged.add(s);
      }
    }

    final row = forward ? merged : merged.reversed;
    for (final (a, b) in row) {
      result.add(forward
          ? (swap(Offset(a, y)), swap(Offset(b, y)))
          : (swap(Offset(b, y)), swap(Offset(a, y))));
    }
    forward = !forward;
  }

  return result;
}

/// Splits the result of [computeFillLinesForRegions] into scanlines: each row
/// holds the segments burned in one pass, all running the same way.
List<List<(Offset, Offset)>> groupFillRows(List<(Offset, Offset)> lines) {
  final rows = <List<(Offset, Offset)>>[];
  for (final line in lines) {
    if (rows.isNotEmpty && _sameRow(rows.last.last, line)) {
      rows.last.add(line);
    } else {
      rows.add([line]);
    }
  }
  return rows;
}

// [b] carries on from [a] along the same straight line, in its direction.
bool _sameRow((Offset, Offset) a, (Offset, Offset) b) {
  final along = a.$2 - a.$1, gap = b.$1 - a.$2;
  if (a.$1.dy == a.$2.dy && b.$1.dy == b.$2.dy && a.$2.dy == b.$1.dy) {
    return along.dx * gap.dx >= 0;
  }
  if (a.$1.dx == a.$2.dx && b.$1.dx == b.$2.dx && a.$2.dx == b.$1.dx) {
    return along.dy * gap.dy >= 0;
  }
  return false;
}

/// Where the head starts and ends a pass over [row]: [overscan] mm before its
/// first and after its last segment.
(Offset, Offset) fillRowEnds(List<(Offset, Offset)> row, double overscan) {
  final (a, b) = (row.first.$1, row.last.$2);
  final length = (b - a).distance;
  if (overscan <= 0 || length == 0) return (a, b);
  final lead = (b - a) * (overscan / length);
  return (a - lead, b + lead);
}

class _ScanRegion {
  final List<List<Offset>> contours;
  final double top, bottom, inset;

  _ScanRegion(this.contours, this.top, this.bottom, this.inset);
}

/// Finds all X intersections of a horizontal scanline at [y] with [contours].
List<double> _crossingsX(List<List<Offset>> contours, double y) {
  final xs = <double>[];
  for (final boundary in contours) {
    for (var i = 0; i < boundary.length - 1; i++) {
      final p1 = boundary[i], p2 = boundary[i + 1];
      if ((p1.dy <= y && p2.dy > y) || (p2.dy <= y && p1.dy > y)) {
        final t = (y - p1.dy) / (p2.dy - p1.dy);
        xs.add(p1.dx + t * (p2.dx - p1.dx));
      }
    }
  }
  xs.sort();
  return xs;
}
