import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:mail_client/core/table_columns.dart';

/// What does not get smaller while a [MailTable] has room to spare.
abstract interface class KeepsWidth {
  /// The width that keeps it whole, or 0.
  double get keptWidth;
}

double _kept(RenderObject box) {
  if (box is KeepsWidth) return (box as KeepsWidth).keptWidth;
  var kept = 0.0;
  box.visitChildren((child) => kept = max(kept, _kept(child)));
  return kept > 0 && box is RenderPadding
      ? kept + box.padding.horizontal
      : kept;
}

/// Where a cell of a [MailTable] is and how large the sender wants it.
class MailCell extends ParentDataWidget<_Place> {
  /// Puts [child] at [row] and [column].
  const new({
    required this.row,
    required this.column,
    required super.child,
    this.rows = 1,
    this.columns = 1,
    this.pixels,
    this.share,
    this.height = 0,
    super.key,
  });

  /// The first row, counted from 0.
  final int row;

  /// The first column, counted from 0.
  final int column;

  /// How many rows it covers.
  final int rows;

  /// How many columns it covers.
  final int columns;

  /// The wanted width.
  final double? pixels;

  /// The wanted width as a part of the table.
  final double? share;

  /// The least height.
  final double height;

  @override
  void applyParentData(RenderObject renderObject) {
    (renderObject.parentData! as _Place).cell = this;
    renderObject.parent!.markNeedsLayout();
  }

  @override
  Type get debugTypicalAncestorWidgetClass => MailTable;
}

/// A table of a mail. Its columns get their widths the way browsers do it, but
/// the table never gets wider than the room it has.
class MailTable extends MultiChildRenderObjectWidget {
  /// Lays out [children], which are [MailCell]s.
  const new({
    required super.children,
    this.spacing = 0,
    this.width = 0,
    super.key,
  });

  /// The room around each cell.
  final double spacing;

  /// The width the sender wrote down, or 0.
  final double width;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTable(spacing, width);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderTable)
        ..spacing = spacing
        ..width = width
        ..markNeedsLayout();
}

class _Place extends ContainerBoxParentData<RenderBox> {
  late MailCell cell;
}

typedef _Grid = ({List<double> columns, List<double> rows, Size size});

class _RenderTable extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Place>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Place>
    implements KeepsWidth {
  new(this.spacing, this.width);

  double spacing;
  double width;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Place) child.parentData = _Place();
  }

  // Cells that cover less come first: the others only add what is missing.
  List<(MailCell, RenderBox)> _cells(int Function(MailCell cell) covers) => [
    for (final child in getChildrenAsList())
      ((child.parentData! as _Place).cell, child),
  ]..sort((a, b) => covers(a.$1).compareTo(covers(b.$1)));

  List<ColumnWish> _wishes() {
    final wishes = <ColumnWish>[];
    for (final (cell, child) in _cells((cell) => cell.columns)) {
      while (wishes.length < cell.column + cell.columns) {
        wishes.add(ColumnWish());
      }
      final own = wishes.sublist(cell.column, cell.column + cell.columns);
      final least = child.getMinIntrinsicWidth(double.infinity);
      final most = max(
        cell.pixels ?? 0,
        child.getMaxIntrinsicWidth(double.infinity),
      );
      if (own.length == 1) {
        final wish = own.single;
        wish
          ..least = max(wish.least, least)
          ..most = max(wish.most, most)
          ..kept = max(wish.kept, _kept(child))
          ..pixels = _larger(wish.pixels, cell.pixels)
          ..share = _larger(wish.share, cell.share);
        continue;
      }
      final gaps = spacing * (own.length - 1);
      final lack = least - gaps - own.fold(0, (sum, wish) => sum + wish.least);
      final more = most - gaps - own.fold(0, (sum, wish) => sum + wish.most);
      for (final wish in own) {
        wish
          ..least += max(0, lack) / own.length
          ..most += max(0, more) / own.length;
      }
    }
    return wishes;
  }

  static double? _larger(double? a, double? b) =>
      a == null || b == null ? a ?? b : max(a, b);

  _Grid _grid(BoxConstraints constraints) {
    final wishes = _wishes();
    final gaps = spacing * (wishes.length + 1);
    final room = max<double>(0, constraints.maxWidth - gaps);
    final inner = min(
      room,
      max(tableWidth(wishes, room), max(constraints.minWidth, width) - gaps),
    );
    final columns = columnWidths(wishes, inner);
    final rows = <double>[];
    for (final (cell, child) in _cells((cell) => cell.rows)) {
      while (rows.length < cell.row + cell.rows) {
        rows.add(0);
      }
      final wide = _span(columns, cell.column, cell.columns);
      final size = child.getDryLayout(BoxConstraints.tightFor(width: wide));
      final lack =
          max(size.height, cell.height) - _span(rows, cell.row, cell.rows);
      if (lack > 0) rows[cell.row + cell.rows - 1] += lack;
    }
    double total(List<double> parts) => _span(parts, 0, parts.length);
    final high = rows.isEmpty ? 0.0 : total(rows) + 2 * spacing;
    if (rows.isNotEmpty) rows.last += max(0, constraints.minHeight - high);
    final size = Size(inner + gaps, max(high, constraints.minHeight));
    return (columns: columns, rows: rows, size: constraints.constrain(size));
  }

  double _span(List<double> parts, int first, int count) =>
      parts.skip(first).take(count).fold<double>(0, (sum, part) => sum + part) +
      spacing * (count - 1);

  @override
  double get keptWidth {
    final wishes = _wishes();
    if (wishes.every((wish) => wish.kept == 0)) return 0;
    return wishes.fold(
      spacing * (wishes.length + 1),
      (sum, wish) => sum + max(wish.least, wish.kept),
    );
  }

  @override
  double computeMinIntrinsicWidth(double height) {
    final wishes = _wishes();
    return wishes.fold(
      spacing * (wishes.length + 1),
      (sum, wish) => sum + wish.least,
    );
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    final wishes = _wishes();
    final gaps = spacing * (wishes.length + 1);
    return max(width, gaps + wishes.fold(0, (sum, wish) => sum + wish.most));
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      computeDryLayout(BoxConstraints(maxWidth: width)).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) => _grid(constraints).size;

  @override
  double? computeDryBaseline(BoxConstraints constraints, TextBaseline _) =>
      null;

  @override
  void performLayout() {
    final (:columns, :rows, :size) = _grid(constraints);
    this.size = size;
    for (final (cell, child) in _cells((cell) => cell.rows)) {
      child.layout(
        BoxConstraints.tightFor(
          width: _span(columns, cell.column, cell.columns),
          height: _span(rows, cell.row, cell.rows),
        ),
      );
      (child.parentData! as _Place).offset = Offset(
        _span(columns, 0, cell.column) + 2 * spacing,
        _span(rows, 0, cell.row) + 2 * spacing,
      );
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
