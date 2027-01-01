import 'dart:async';
import 'dart:math';

import 'package:design_system/design_system.dart' show AppPage, AppTap;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/dom.dart' as dom;
import 'package:mail_client/app/mail_table.dart';
import 'package:mail_client/core/mail_design.dart';

/// Builds the widgets of a mail that went through [designOf].
class MailWidgets extends WidgetFactory {
  /// Shows pictures with [picture].
  new(this.picture);

  /// Makes the widget for an `img`.
  final Widget Function(dom.Element img, TextStyle style) picture;

  // A link is a widget of its own, which the keyboard reaches; the
  // recognizer a span would get cannot be reached by it.
  @override
  GestureRecognizer? buildGestureRecognizer(
    BuildTree tree, {
    GestureTapCallback? onTap,
  }) => null;

  @override
  void parse(BuildTree tree) {
    super.parse(tree);
    final element = tree.element;
    final href = element.attributes['href'];
    // A linked picture is a target already: see [picture].
    if (element.localName != 'a' ||
        href == null ||
        element.text.trim().isEmpty ||
        element.querySelector('img') != null) {
      return;
    }
    tree.register(
      BuildOp.inline(
        onRenderInlineBlock: (_, child) =>
            MailLink(onTap: () => unawaited(onTapUrl(href)), child: child),
      ),
    );
  }

  @override
  void parseStyleDisplay(BuildTree tree, String? value) => value == 'table'
      ? tree.register(_table())
      : super.parseStyleDisplay(tree, value);

  static BuildOp _table() {
    final cells = <dom.Element, Widget>{};
    return BuildOp(
      debugLabel: 'mail table',
      onVisitChild: (table, inside) {
        final element = inside.element;
        if (element.localName != 'td' && element.localName != 'th') return;
        if (tableAround(element) != table.element) return;
        inside.register(
          BuildOp(
            alwaysRenderBlock: true,
            onRenderedBlock: (_, block) => cells[element] = block,
          ),
        );
      },
      onRenderBlock: (table, _) => _grid(table.element, cells),
      priority: 0,
    );
  }

  static Widget _grid(dom.Element table, Map<dom.Element, Widget> built) {
    int count(dom.Element cell, String name) =>
        max(1, int.tryParse(cell.attributes[name] ?? '') ?? 1);
    final rows = rowsOf(table);
    final taken = <(int, int)>{};
    final cells = <MailCell>[];
    for (final (row, line) in rows.indexed) {
      var column = 0;
      for (final cell in line.children) {
        while (taken.contains((row, column))) {
          column++;
        }
        final wide = count(cell, 'colspan');
        final high = min(count(cell, 'rowspan'), rows.length - row);
        for (var i = 0; i < wide * high; i++) {
          taken.add((row + i ~/ wide, column + i % wide));
        }
        final (pixels, share) = _size(cell, 'data-width');
        cells.add(
          MailCell(
            row: row,
            column: column,
            rows: high,
            columns: wide,
            pixels: pixels,
            share: share,
            height: _size(cell, 'data-height').$1 ?? 0,
            child: built[cell] ?? const SizedBox.shrink(),
          ),
        );
        column += wide;
      }
    }
    return MailTable(
      spacing: _size(table, 'data-spacing').$1 ?? 0,
      width: _size(table, 'data-width').$1 ?? 0,
      children: cells,
    );
  }

  // The package's own does not tell a table how wide it wants to be.
  @override
  Widget? buildFlex(
    BuildTree tree,
    List<Widget> children, {
    required Axis direction,
    CrossAxisAlignment crossAxisAlignment = CrossAxisAlignment.center,
    MainAxisAlignment mainAxisAlignment = MainAxisAlignment.start,
    double spacing = 0.0,
    TextBaseline textBaseline = TextBaseline.alphabetic,
    TextDirection textDirection = TextDirection.ltr,
  }) => SizedBox(
    width: double.infinity,
    child: Wrap(
      direction: direction,
      alignment: WrapAlignment.values.byName(mainAxisAlignment.name),
      crossAxisAlignment: crossAxisAlignment == CrossAxisAlignment.center
          ? WrapCrossAlignment.center
          : WrapCrossAlignment.start,
      spacing: spacing,
      children: [
        for (final child in children)
          // By itself a block is as wide as it can be.
          if (direction == Axis.horizontal)
            IntrinsicWidth(child: child)
          else
            child,
      ],
    ),
  );

  // It would fetch the picture by itself. Mails also name a plain colour.
  @override
  DecorationImage? buildDecorationImage(
    BuildTree tree,
    String? url, {
    AlignmentGeometry alignment = Alignment.topLeft,
    BoxFit fit = BoxFit.scaleDown,
    ImageRepeat repeat = ImageRepeat.noRepeat,
  }) => null;

  @override
  Widget? buildImageWidget(BuildTree tree, ImageSource src) {
    final img = tree.element;
    final (width, share) = _size(img, 'data-width');
    final height = _size(img, 'data-height').$1;
    // Such a small one makes room, or tells the sender that the mail is open.
    final speck = (width ?? 9) <= 2 || (height ?? 9) <= 2;
    return Builder(
      builder: (context) {
        final around = tree.inheritanceResolvers.resolve(context);
        return Align(
          alignment: switch (around.get<TextAlign>()) {
            TextAlign.center => Alignment.center,
            TextAlign.right || TextAlign.end => Alignment.centerRight,
            _ => Alignment.centerLeft,
          },
          widthFactor: 1,
          heightFactor: 1,
          child: PictureSize(
            width: width,
            share: share,
            height: height,
            most: _size(img, 'data-most').$1 ?? double.infinity,
            child: speck
                ? const SizedBox.shrink()
                : picture(img, around.prepareTextStyle()),
          ),
        );
      },
    );
  }
}

// Pixels, or a part of what is around.
(double?, double?) _size(dom.Element element, String name) {
  final text = element.attributes[name] ?? '';
  return text.endsWith('%')
      ? (null, double.parse(text.substring(0, text.length - 1)) / 100)
      : (double.tryParse(text), null);
}

/// Gives a picture the size its mail asks for, or less when that is too wide.
class PictureSize extends SingleChildRenderObjectWidget {
  /// Sizes [child]; what stays open follows from its own size.
  const new({
    required super.child,
    this.width,
    this.share,
    this.height,
    this.most = double.infinity,
    super.key,
  });

  /// In pixels.
  final double? width;

  /// The width as a part of what is around.
  final double? share;

  /// In pixels.
  final double? height;

  /// The largest width.
  final double most;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderPicture(this);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderPicture)
        ..wish = this
        ..markNeedsLayout();
}

class _RenderPicture extends RenderProxyBox implements KeepsWidth {
  new(this.wish);

  PictureSize wish;

  // Pictures up to this size are signs, not to be made smaller.
  static const double _sign = 64;

  @override
  double get keptWidth =>
      wish.share != null ? 0 : min(wish.most, wish.width ?? 0);

  @override
  double computeMaxIntrinsicWidth(double height) => min(
    wish.most,
    wish.width ?? child!.getMaxIntrinsicWidth(wish.height ?? double.infinity),
  );

  @override
  double computeMinIntrinsicWidth(double height) => wish.share != null
      ? 0
      : min(_sign, getMaxIntrinsicWidth(double.infinity));

  @override
  double computeMinIntrinsicHeight(double width) =>
      _fit(BoxConstraints(maxWidth: width)).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  Size _fit(BoxConstraints constraints) {
    final PictureSize(:share, :width, :height, :most) = wish;
    final room = constraints.maxWidth;
    final wanted = share != null && room.isFinite
        ? min(most, share * room)
        : getMaxIntrinsicWidth(double.infinity);
    final wide = min(room, wanted);
    final high = width != null && width > 0 && height != null
        ? height * wide / width
        // The least height of a picture is 0.
        : child!.getMaxIntrinsicHeight(wide);
    return constraints.constrain(Size(wide, high));
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => _fit(constraints);

  @override
  double? computeDryBaseline(BoxConstraints constraints, TextBaseline _) =>
      _fit(constraints).height;

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => size.height;

  @override
  void performLayout() {
    size = _fit(constraints);
    child!.layout(BoxConstraints.tight(size));
  }
}

/// Room under a list for the floating back button: only a system with no way
/// back of its own (a window, a web page) gets one.
EdgeInsets backRoom() =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android
    ? EdgeInsets.zero
    : AppPage.room;

/// A link in the text of a mail.
class MailLink extends StatelessWidget {
  /// Makes [child] a link.
  const new({required this.onTap, required this.child, super.key});

  /// Opens the link.
  final VoidCallback onTap;

  /// The words of the link.
  final Widget child;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      link: true,
      child: AppTap(onTap: onTap, child: child),
    ),
  );
}
