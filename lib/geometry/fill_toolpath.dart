import 'dart:ui';
import '../models/layer_settings.dart';
import 'contour_sampler.dart';
import 'fill_lines.dart';
import 'path_offset.dart';

const double _sampleStep = 0.1; // mm per sample along the shape's edges

/// What a Fill layer burns for one shape: scanline hatch plus the optional
/// outline contours, all in the same space as the input path.
class FillToolpath {
  final List<(Offset, Offset)> lines;
  final List<List<Offset>> outline;

  const FillToolpath({required this.lines, required this.outline});
}

/// Fill toolpath for [path] (already transformed, units of mm) burned with a
/// spot/tool of [spotDiameter]. Both the hatch and the outline run on the
/// shape shrunk by half the spot (holes grow by the same amount), so the
/// burned area matches the filled shape exactly instead of spilling half a
/// spot past its edge.
///
/// A shape narrower than the spot everywhere can't hold it; it falls back to
/// running on the original edge, with the hatch inset by half a spot when an
/// outline is burned.
FillToolpath computeFillToolpath(
  Path path, {
  required FillDirection direction,
  required double linesPerMm,
  required double spotDiameter,
  required bool outline,
}) =>
    computeMergedFillToolpath([path],
        direction: direction,
        linesPerMm: linesPerMm,
        spotDiameter: spotDiameter,
        outline: outline);

/// [computeFillToolpath] for several [shapes] burned as one raster: each
/// scanline crosses all of them, and where shapes overlap the area — and the
/// outline, which follows the union's edge — burns once. All hatching comes
/// first, the outline after it.
FillToolpath computeMergedFillToolpath(
  List<Path> shapes, {
  required FillDirection direction,
  required double linesPerMm,
  required double spotDiameter,
  required bool outline,
}) {
  final inners = <List<List<Offset>>>[];
  final thin = <FillRegion>[];
  final thinEdges = <List<Offset>>[];
  for (final shape in shapes) {
    final edge = samplePathContours(shape, step: _sampleStep, minDistSq: 1e-6);
    if (edge.isEmpty) continue;
    final inner = PathOffset.insetFilledRegion(edge, spotDiameter / 2);
    if (inner.isNotEmpty) {
      inners.add(inner);
    } else {
      thin.add((contours: edge, inset: outline ? spotDiameter / 2 : 0.0));
      if (outline) thinEdges.addAll(edge);
    }
  }

  final region = inners.length == 1
      ? inners.single
      : PathOffset.unionRegions(inners);
  return FillToolpath(
    lines: computeFillLinesForRegions([
      if (region.isNotEmpty) (contours: region, inset: 0.0),
      ...thin,
    ], direction, linesPerMm),
    outline: outline ? [...region, ...thinEdges] : const [],
  );
}
