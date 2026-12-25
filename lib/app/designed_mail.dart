import 'package:design_system/design_system.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:html/dom.dart' as dom;
import 'package:mail_client/app/mail_widgets.dart';
import 'package:mail_client/core/mail_design.dart';
import 'package:mail_client/core/models.dart';
import 'package:material_ui/material_ui.dart';

/// A mail the way its sender designed it, on a white sheet.
class DesignedMail extends StatefulWidget {
  /// Draws [message], which has a layout.
  const new({
    required this.message,
    required this.picture,
    required this.onLink,
    super.key,
  });

  /// The mail.
  final MailMessage message;

  /// Makes the widget for an `img`.
  final Widget Function(dom.Element img, TextStyle style) picture;

  /// Called with the address of a link.
  final void Function(String link) onLink;

  @override
  State<DesignedMail> createState() => _DesignedMailState();
}

class _DesignedMailState extends State<DesignedMail> {
  // Designs change with the width of the page, so they are made anew then.
  double _width = 0;
  String _html = '';

  @override
  void didUpdateWidget(DesignedMail old) {
    super.didUpdateWidget(old);
    if (old.message != widget.message) _width = 0;
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.white,
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          if (width != _width) {
            _width = width;
            _html = designOf(widget.message, width: width);
          }
          return FittedBox(
            fit: BoxFit.fitWidth,
            alignment: Alignment.topLeft,
            child: _Sheet(
              width: width,
              child: SelectionArea(
                child: HtmlWidget(
                  _html,
                  buildAsync: false,
                  factoryBuilder: () => MailWidgets(widget.picture),
                  onTapUrl: (link) {
                    widget.onLink(link);
                    return true;
                  },
                  textStyle: const TextStyle(
                    color: Color(0xff202124),
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

// As wide as the page, or wider when the content cannot be that narrow; the
// page then shows it smaller, but never so small that nobody can read it.
class _Sheet extends SingleChildRenderObjectWidget {
  const new({required this.width, required super.child});

  final double width;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSheet(width);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderSheet)
        ..width = width
        ..markNeedsLayout();
}

class _RenderSheet extends RenderProxyBox {
  new(this.width);

  double width;

  @override
  void performLayout() {
    final least = child!.getMinIntrinsicWidth(double.infinity);
    final wide = least.clamp(width, width / 0.6);
    child!.layout(BoxConstraints.tightFor(width: wide), parentUsesSize: true);
    size = child!.size;
  }
}
