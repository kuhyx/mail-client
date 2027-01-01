import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:design_system/design_system.dart';
import 'package:mail_client/app/message_body.dart';
import 'package:mail_client/core/file_kind.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:printing/printing.dart';

const _sorry = Column(
  mainAxisSize: MainAxisSize.min,
  children: [Icon(Icons.visibility_off_outlined, size: 48), Text('Unreadable')],
);

// Not on the white behind a picture: the words of the dark theme are light.
Widget _broken(BuildContext context, Object _, StackTrace? _) =>
    ColoredBox(color: Theme.of(context).colorScheme.surface, child: _sorry);

// More would hold up the screen for seconds.
const _mostCharacters = 100000;

/// A file by itself, as large as the window.
class FilePage extends StatelessWidget {
  /// Shows [file], called [name].
  const new({
    required this.name,
    required this.kind,
    required this.file,
    required this.onSave,
    super.key,
  });

  /// The name to show.
  final String name;

  /// What is inside.
  final FileKind kind;

  /// The file on its way.
  final Future<AttachedFile> file;

  /// Lets the user keep the file.
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) => AppPage(
    name: name,
    actions: [
      IconButton(
        onPressed: onSave,
        tooltip: 'Save',
        icon: const Icon(Icons.save_alt),
      ),
    ],
    body: Column(
      children: [
        Expanded(child: _content()),
        // The name, beside the floating buttons and not under them.
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md,
              // Two buttons: Save, and Back where the system has none.
              kMinInteractiveDimension * 2 + AppSpacing.md * 2,
              AppSpacing.md,
            ),
            child: SizedBox(
              height: kMinInteractiveDimension,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _content() => _Loaded(
    file: file,
    builder: (bytes) => switch (kind) {
      FileKind.picture => _Zoom(
        child: ColoredBox(
          color: Colors.white,
          child: Image.memory(bytes, errorBuilder: _broken),
        ),
      ),
      FileKind.pdf => _PdfPages(bytes),
      FileKind.text => SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: SelectionArea(child: Text(_words(bytes, _mostCharacters))),
      ),
    },
  );
}

/// The beginning of a file, below the text of its message.
class FilePreview extends StatelessWidget {
  /// Shows [file], called [name].
  const new({
    required this.name,
    required this.kind,
    required this.file,
    required this.onOpen,
    super.key,
  });

  /// The name to show.
  final String name;

  /// What is inside.
  final FileKind kind;

  /// The file on its way.
  final Future<AttachedFile> file;

  /// Shows all of the file.
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => AppCard(
    onTap: onOpen,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(name, style: Theme.of(context).textTheme.labelLarge),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 640),
          child: _Loaded(
            file: file,
            builder: (bytes) => switch (kind) {
              FileKind.picture => AppTap(
                onTap: onOpen,
                onLongPress: () => unawaited(showPicture(context, bytes)),
                child: ColoredBox(
                  color: Colors.white,
                  child: Image.memory(
                    bytes,
                    cacheWidth: screenPixels(context),
                    errorBuilder: _broken,
                  ),
                ),
              ),
              FileKind.pdf => _PdfPage(bytes, 0),
              FileKind.text => Text(
                _words(bytes, 2000),
                maxLines: 12,
                overflow: TextOverflow.ellipsis,
              ),
            },
          ),
        ),
      ],
    ),
  );
}

String _words(Uint8List bytes, int most) {
  final text = utf8.decode(bytes, allowMalformed: true);
  if (text.length <= most) return text;
  return '${text.substring(0, most)}\n\n✂ (truncated)';
}

class _Loaded extends StatelessWidget {
  const new({required this.file, required this.builder});

  final Future<AttachedFile> file;
  final Widget Function(Uint8List bytes) builder;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: file,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator();
      }
      final file = snapshot.data;
      return file == null
          ? Text(problemText(snapshot.error!))
          : builder(file.bytes);
    },
  );
}

class _Zoom extends StatelessWidget {
  const new({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      InteractiveViewer(maxScale: 8, child: Center(child: child));
}

// All pages below each other. How many there are shows only at the end.
class _PdfPages extends StatefulWidget {
  const new(this.bytes);

  final Uint8List bytes;

  @override
  State<_PdfPages> createState() => _PdfPagesState();
}

class _PdfPagesState extends State<_PdfPages> {
  // Of every page seen so far. A page keeps its place while it is drawn again;
  // the list would jump otherwise.
  final _ratios = <double>[];
  bool _complete = false;

  void _onPage(int page, double? ratio) {
    if (_complete || page != _ratios.length) return;
    setState(() => ratio == null ? _complete = true : _ratios.add(ratio));
  }

  void _zoom(int page) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (context) => AppPage(
        name: 'Page ${page + 1}',
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: _Zoom(child: _PdfPage(widget.bytes, page, width: 2480)),
              ),
              Padding(
                padding: const EdgeInsets.all(AppSpacing.sm),
                child: Text('Page ${page + 1}'),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListView.separated(
    padding: const EdgeInsets.all(8),
    itemCount: max(1, _ratios.length + (_complete ? 0 : 1)),
    separatorBuilder: (_, _) => const SizedBox(height: 8),
    itemBuilder: (_, page) => Center(
      key: ValueKey(page),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: AppTap(
          label: 'Page ${page + 1}',
          onTap: () => _zoom(page),
          child: _PdfPage(
            widget.bytes,
            page,
            ratio: _ratios.elementAtOrNull(page),
            onDone: (ratio) => _onPage(page, ratio),
          ),
        ),
      ),
    ),
  );
}

class _PdfPage extends StatefulWidget {
  const new(
    this.bytes,
    this.page, {
    this.width = 1240,
    this.ratio,
    this.onDone,
  });

  final Uint8List bytes;
  final int page;

  // In pixels; the default is A4 at 150 dots per inch.
  final double width;

  // Width by height, when known.
  final double? ratio;

  // Called with the ratio, or null when there is no such page.
  final void Function(double? ratio)? onDone;

  @override
  State<_PdfPage> createState() => _PdfPageState();
}

class _PdfPageState extends State<_PdfPage> {
  late final Future<PdfRaster?> _image = _draw();

  Future<PdfRaster?> _draw() async {
    final image = await _pdfPage(widget.bytes, widget.page, widget.width);
    if (mounted) widget.onDone?.call(image == null ? null : _ratio(image));
    return image;
  }

  static double _ratio(PdfRaster image) => image.width / image.height;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _image,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        const busy = Center(child: AppProgress());
        final ratio = widget.ratio;
        return ratio == null
            ? const SizedBox(height: 100, child: busy)
            : AspectRatio(aspectRatio: ratio, child: busy);
      }
      final image = snapshot.data;
      if (image == null) return _sorry;
      return AspectRatio(
        aspectRatio: _ratio(image),
        child: ColoredBox(
          color: Colors.white,
          child: Image(image: PdfRasterImage(image), fit: BoxFit.fill),
        ),
      );
    },
  );
}

// Draws a page [width] pixels wide, or gives null when it cannot: a page after
// the last one is an error on Android and nothing at all on Linux.
Future<PdfRaster?> _pdfPage(Uint8List bytes, int page, double width) async {
  Future<PdfRaster?> draw(double dpi) async {
    await for (final image in Printing.raster(bytes, pages: [page], dpi: dpi)) {
      return image;
    }
    return null;
  }

  // A small drawing tells the size: posters would fill the memory otherwise.
  const rough = 18.0;
  try {
    final small = await draw(rough);
    if (small == null) return null;
    final scale = min(width / small.width, 4 * width / small.height);
    return await draw(rough * scale);
  } on Object {
    return null;
  }
}
