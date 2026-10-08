import 'dart:ui';
import 'package:path_drawing/path_drawing.dart';
import '../models/layer_settings.dart';
import '../models/operation_type.dart';
import '../models/svg_node.dart';
import 'fill_toolpath.dart';
import 'svg_node_walker.dart';

/// Fill objects burned together as one raster (see
/// [computeMergedFillToolpath]): every object that takes its Fill settings
/// from the same layer/group, or a single object with its own Fill.
class FillBatch {
  /// Label of the node the settings come from (the layer, or the object).
  final String label;
  final LayerSettings settings;

  /// The objects' shapes, transformed into document (SVG) space.
  final List<Path> shapes = [];

  FillBatch(this.label, this.settings);

  FillToolpath toolpath(double spotDiameter) =>
      computeMergedFillToolpath(shapes,
          direction: settings.fillDirection,
          linesPerMm: settings.linesPerMm,
          spotDiameter: spotDiameter,
          outline: settings.fillOutline);
}

/// Groups the plain (not negative) Fill objects of [roots] into batches,
/// keyed by each batch's first object in walk order: a walk burns the whole
/// batch there and skips its other objects.
Map<SvgNode, FillBatch> collectFillBatches(List<SvgNode> roots) {
  final owners = Map<LayerSettings, String>.identity();
  final bySettings = Map<LayerSettings, FillBatch>.identity();
  final byFirst = Map<SvgNode, FillBatch>.identity();

  walkSvgNodes(roots, (node, transform, effectiveOp, effectiveSettings) {
    if (identical(node.settings, effectiveSettings)) {
      owners[effectiveSettings] ??= node.label;
    }
    if (!isPlainFill(node, effectiveOp, effectiveSettings)) return;
    final Path shape;
    try {
      shape = parseSvgPathData(node.pathData!).transform(transform.toFloat64());
    } catch (_) {
      return;
    }
    final batch = bySettings.putIfAbsent(effectiveSettings, () {
      final b = FillBatch(
          owners[effectiveSettings] ?? node.label, effectiveSettings);
      byFirst[node] = b;
      return b;
    });
    batch.shapes.add(shape);
  });
  return byFirst;
}

/// True iff [node] is an object filled through a [FillBatch]: an active
/// Fill that is neither a negative-Fill group nor covered by one.
bool isPlainFill(SvgNode node, OperationType? effectiveOp,
        LayerSettings effectiveSettings) =>
    effectiveOp == OperationType.fill &&
    isActiveOp(node.pathData, effectiveOp) &&
    !isNegativeFillGroup(node) &&
    !isCoveredByNegativeFill(node, effectiveOp, effectiveSettings);
