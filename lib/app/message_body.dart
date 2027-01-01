import 'dart:async';
import 'dart:typed_data';

import 'package:design_system/design_system.dart';
import 'package:html/dom.dart' as dom;
import 'package:mail_client/app/designed_mail.dart';
import 'package:mail_client/app/mail_widgets.dart';
import 'package:mail_client/app/message_files.dart';
import 'package:mail_client/core/body_text.dart';
import 'package:material_ui/material_ui.dart';

// Empty lines, however many the sender left.
final _gap = RegExp(r'\n(?:[ \t]*\n)+');

/// Opens a page outside the app; false when nothing can.
typedef OpenLink = Future<bool> Function(Uri link);

/// The text of a message, with its pictures, and links that show where they
/// lead.
class MessageBody extends StatefulWidget {
  /// Shows the body of the message in [files].
  const new({
    required this.files,
    required this.openLink,
    required this.onOpenFile,
    super.key,
  });

  /// The message.
  final MessageFiles files;

  /// Opens links.
  final OpenLink openLink;

  /// Shows one file of the message by itself.
  final void Function(int index) onOpenFile;

  @override
  State<MessageBody> createState() => _MessageBodyState();
}

class _MessageBodyState extends State<MessageBody> {
  // An empty line half as high as one with text.
  static const _halfLine = TextSpan(
    text: '\n',
    style: TextStyle(fontSize: AppTextSize.body / 2),
  );

  late final List<InlineSpan Function(TextStyle link)> _spans = [
    for (final part in widget.files.parts)
      if (part.picture case final picture?)
        _picture(part, picture)
      else
        _text(part),
  ];

  InlineSpan Function(TextStyle) _text(TextPart part) {
    final link = part.link;
    if (link == null) {
      final blocks = part.text.split(_gap);
      return (_) => TextSpan(
        children: [
          for (final (index, block) in blocks.indexed) ...[
            if (index > 0) ...[const TextSpan(text: '\n'), _halfLine],
            TextSpan(text: block),
          ],
        ],
      );
    }
    // A widget, not a span with a recognizer: the keyboard reaches only that.
    return (style) => WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: MailLink(
        onTap: () => unawaited(_open(link)),
        // The place in the text grows its child, so this text does grow;
        // scaled here too, a link would grow twice.
        // wcag-ok: the WidgetSpan around it scales it with the text
        child: Text(part.text, style: style, textScaler: TextScaler.noScaling),
      ),
    );
  }

  InlineSpan Function(TextStyle) _picture(TextPart part, Picture picture) {
    final link = part.link;
    return (style) => WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: MailPicture(
        picture: picture,
        bytes: widget.files.pictureBytes(picture),
        standIn: Text(part.text, style: link == null ? null : style),
        label: part.text,
        onTap: _tapOn(picture, link),
      ),
    );
  }

  VoidCallback? _tapOn(Picture picture, Uri? link) {
    if (link != null) return () => unawaited(_open(link));
    final index = widget.files.indexOf(picture);
    return index == null ? null : () => widget.onOpenFile(index);
  }

  Widget _designedPicture(dom.Element img, TextStyle style) {
    final label = img.attributes['alt']?.trim() ?? '';
    final standIn = Text(label, style: style);
    final picture = pictureOf(img);
    if (picture == null) return standIn;
    dom.Element? around = img;
    while (around != null && around.localName != 'a') {
      around = around.parent;
    }
    return MailPicture(
      picture: picture,
      bytes: widget.files.pictureBytes(picture),
      standIn: standIn,
      label: label,
      onTap: _tapOn(picture, linkOf(around?.attributes['href'])),
      designed: true,
    );
  }

  // The label of a link can lie, so the real address is shown first.
  Future<void> _open(Uri link) async {
    final screen = Navigator.of(context).context;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.open_in_new),
        title: const Text('Open?'),
        content: SelectionArea(child: Text('$link')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Open'),
          ),
        ],
      ),
    );
    if (go != true || await widget.openLink(link)) return;
    if (!screen.mounted) return;
    showError(screen, 'Unsupported');
  }

  @override
  Widget build(BuildContext context) {
    if (widget.files.designed) {
      return DesignedMail(
        message: widget.files.message,
        picture: _designedPicture,
        onLink: (address) {
          if (linkOf(address) case final link?) unawaited(_open(link));
        },
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      child: _words(context),
    );
  }

  Widget _words(BuildContext context) {
    if (_spans.isEmpty) return const Text('(empty)');
    final link = TextStyle(
      color: Theme.of(context).colorScheme.primary,
      decoration: TextDecoration.underline,
    );
    return SelectionArea(
      child: Text.rich(
        TextSpan(children: [for (final span in _spans) span(link)]),
        style: const TextStyle(height: 1.25),
        // The least height of a line. By default, and with
        // StrutStyle.disabled too, an empty line is as high as one with text.
        strutStyle: const StrutStyle(fontSize: 1, height: 1),
      ),
    );
  }
}

/// A picture inside the text, never wider than the text.
class MailPicture extends StatelessWidget {
  /// Shows [bytes] the way [picture] asks for.
  const new({
    required this.picture,
    required this.bytes,
    required this.standIn,
    required this.label,
    this.onTap,
    this.designed = false,
    super.key,
  });

  /// The wanted size and background.
  final Picture picture;

  /// The content on its way; null when there is nothing to see in it.
  final Future<Uint8List?> bytes;

  /// Shown until the picture is there, and when it cannot be shown.
  final Widget standIn;

  /// What the picture says, for those who cannot see it.
  final String label;

  /// What a tap does; by default it shows the picture as holding it does: as
  /// large as the screen.
  final VoidCallback? onTap;

  /// Whether the size, the corners and what is behind it are the design's.
  final bool designed;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: bytes,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done ||
          snapshot.hasError) {
        return onTap == null ? standIn : AppTap(onTap: onTap, child: standIn);
      }
      final bytes = snapshot.data;
      if (bytes == null) return const SizedBox.shrink();
      final background = Color(picture.background);
      void show() => unawaited(showPicture(context, bytes, background));
      final Picture(:width, :height) = picture;
      final fixed = designed || (width != null && height != null);
      final image = Image.memory(
        bytes,
        // A photo takes 50 MB and more in its full size.
        cacheWidth: screenPixels(context),
        width: fixed ? null : width,
        height: fixed ? null : height,
        fit: fixed ? BoxFit.fill : BoxFit.contain,
        semanticLabel: label,
        errorBuilder: (_, _, _) => standIn,
      );
      if (designed) {
        return AppTap(onTap: onTap ?? show, onLongPress: show, child: image);
      }
      return AppPhoto(
        onTap: onTap ?? show,
        onLongPress: show,
        child: ColoredBox(
          color: background,
          child: width != null && height != null
              ? SizedBox(
                  width: width,
                  child: AspectRatio(aspectRatio: width / height, child: image),
                )
              : image,
        ),
      );
    },
  );
}

/// Shows a picture as large as the screen. The room around it lets a camera
/// find the edge of a code.
Future<void> showPicture(
  BuildContext context,
  Uint8List bytes, [
  Color background = Colors.white,
]) => showPhoto(
  context,
  child: ColoredBox(
    color: background,
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Image.memory(bytes),
    ),
  ),
);

/// How many pixels fit across the window.
int screenPixels(BuildContext context) =>
    (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context))
        .ceil();
