import 'dart:ui';
import '../models/svg_document.dart';
import '../models/operation_type.dart';
import '../machines/gcode/gcode_strategy.dart';
import '../machines/machine_settings.dart';
import '../geometry/affine.dart';
import '../geometry/contour_sampler.dart';
import '../geometry/fill_batches.dart';
import '../geometry/fill_lines.dart';
import '../geometry/fill_toolpath.dart';
import '../geometry/negative_fill.dart';
import '../geometry/path_offset.dart';
import '../geometry/svg_node_walker.dart';

/// Extent of the planned work on [doc]: what [toolpath] burns or cuts or,
/// before any operation is assigned, all enabled objects of the drawing.
/// Null when the document has nothing to show.
JobExtent? computeJobExtent(SvgDocument doc, ToolpathData? toolpath) {
  final planned = toolpath?.extentIn(doc.viewBox);
  if (planned != null) return planned;
  final drawing = Path();
  walkSvgNodes(doc.roots, (node, transform, _, _) {
    final pathData = node.pathData;
    if (pathData == null) return;
    for (final pts in sampleContours(pathData,
        step: _step, minDistSq: 0.04, map: transform.apply)) {
      drawing.addPolygon(pts, false);
    }
  });
  return ToolpathData(
    rapidPath: Path(),
    feeds: {
      if (drawing.computeMetrics().isNotEmpty)
        OperationType.skip.color: drawing,
    },
  ).extentIn(doc.viewBox);
}

/// Extent of the planned work in machine coordinates (mm from home, Y up).
typedef JobExtent = ({double left, double right, double bottom, double top});

/// Pre-baked toolpath for canvas rendering. All coordinates are in SVG space.
class ToolpathData {
  /// Rapid (laser-off) moves — G0 transitions between contours.
  final Path rapidPath;

  /// Laser-on feed moves, keyed by operation colour.
  final Map<Color, Path> feeds;

  /// Beam-off run-ups at the ends of Fill scanlines; null when there are none.
  final Path? overscan;

  const ToolpathData(
      {required this.rapidPath, required this.feeds, this.overscan});

  bool get isEmpty => feeds.isEmpty;

  /// Bounding box of everything the tool will burn or cut, with the Fill
  /// run-ups the head needs room for (other rapid moves excluded), for a
  /// document with [viewBox]; null when there is nothing.
  JobExtent? extentIn(Rect viewBox) {
    if (isEmpty) return null;
    final b = [...feeds.values, ?overscan]
        .map((p) => p.getBounds())
        .reduce((a, b) => a.expandToInclude(b));
    return (
      left: b.left - viewBox.left,
      right: b.right - viewBox.left,
      bottom: viewBox.bottom - b.bottom,
      top: viewBox.bottom - b.top,
    );
  }
}

/// Computes a [ToolpathData] for [doc] in SVG coordinate space (no Y-flip).
/// Returns null when there are no active paths.
ToolpathData? computeToolpath(SvgDocument doc,
    [MachineSettings machineSettings = const MachineSettings()]) {
  final vb = doc.viewBox;
  final rapidPath = Path();
  final feedMap = <Color, Path>{};
  bool hasAny = false;
  final overscan = Path();
  var hasOverscan = false;

  // Machine origin (0,0) maps to this SVG position
  final origin = Offset(vb.left, vb.bottom);
  var lastPos = origin;

  void addContour(List<Offset> svgPts, Color color) {
    if (svgPts.isEmpty) return;
    hasAny = true;
    rapidPath.moveTo(lastPos.dx, lastPos.dy);
    rapidPath.lineTo(svgPts.first.dx, svgPts.first.dy);
    final p = feedMap.putIfAbsent(color, Path.new);
    p.moveTo(svgPts.first.dx, svgPts.first.dy);
    for (final pt in svgPts.skip(1)) {
      p.lineTo(pt.dx, pt.dy);
    }
    lastPos = svgPts.last;
  }

  final strategy = GcodeStrategy.of(machineSettings);

  void addFill(FillToolpath fill) {
    _addFill(fill, addContour);
    if (!strategy.continuousFill || strategy.fillOverscan <= 0) return;
    for (final row in groupFillRows(fill.lines)) {
      final (start, end) = fillRowEnds(row, strategy.fillOverscan);
      overscan.addPolygon([start, row.first.$1], false);
      overscan.addPolygon([row.last.$2, end], false);
      hasOverscan = true;
    }
  }

  final fillBatches = collectFillBatches(doc.roots);
  walkSvgNodes(doc.roots, (node, transform, effectiveOp, effectiveSettings) {
    if (isNegativeFillGroup(node)) {
      final s = node.settings;
      addFill(computeNegativeFillToolpath(
          vb, negativeFillObstacles(node, transform),
          direction: s.fillDirection,
          linesPerMm: s.linesPerMm,
          spotDiameter: strategy.fillSpotDiameter,
          outline: s.fillOutline));
      return;
    }
    if (!isActiveOp(node.pathData, effectiveOp) ||
        isCoveredByNegativeFill(node, effectiveOp, effectiveSettings)) {
      return;
    }
    final op = effectiveOp!;
    if (op == OperationType.fill) {
      final batch = fillBatches[node];
      if (batch != null) {
        addFill(batch.toolpath(strategy.fillSpotDiameter));
      }
    } else {
      final offsetDelta = op == OperationType.cut
          ? strategy.cutOffsetDelta(effectiveSettings)
          : 0.0;
      for (var pass = 0; pass < effectiveSettings.passes; pass++) {
        _samplePath(node.pathData!, transform, op.color, addContour,
            offsetDeltaMm: offsetDelta);
      }
    }
  });

  if (!hasAny) return null;

  rapidPath.moveTo(lastPos.dx, lastPos.dy);
  rapidPath.lineTo(origin.dx, origin.dy);

  return ToolpathData(
      rapidPath: rapidPath,
      feeds: feedMap,
      overscan: hasOverscan ? overscan : null);
}

// Sample spacing in mm — coarser than G-code generation for rendering speed.
const _step = 0.5;

void _samplePath(
  String pathData,
  SvgAffine xform,
  Color color,
  void Function(List<Offset>, Color) addContour, {
  double offsetDeltaMm = 0.0,
}) {
  for (var pts in sampleContours(pathData,
      step: _step, minDistSq: 0.04, map: xform.apply)) {
    if (offsetDeltaMm != 0) {
      pts = PathOffset.offsetClosedContour(pts, offsetDeltaMm);
    }
    addContour(pts, color);
  }
}

void _addFill(
  FillToolpath fill,
  void Function(List<Offset>, Color) addContour,
) {
  final color = OperationType.fill.color;
  for (final line in fill.lines) {
    addContour([line.$1, line.$2], color);
  }
  for (final contour in fill.outline) {
    addContour(contour, color);
  }
}
