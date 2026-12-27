import 'dart:ui';
import 'svg_node.dart';

class SvgDocument {
  final List<SvgNode> roots;

  /// The sheet, in millimetres. One document unit is always 1 mm: the parser
  /// converts the units of a loaded SVG through the root nodes' transforms.
  final Rect viewBox;

  const SvgDocument({
    required this.roots,
    required this.viewBox,
  });

  static SvgDocument empty() =>
      SvgDocument(roots: [], viewBox: Rect.fromLTWH(0, 0, 100, 100));
}
