import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('net.nfet.printing');

/// Stands in for the system's PDF drawing. The first byte of a file says how
/// many pages it has; 255 makes a file that cannot be read.
class FakePdf {
  /// Takes the place of the real drawing until the test is over.
  new(WidgetTester tester)
    : _messenger = tester.binding.defaultBinaryMessenger {
    _messenger.setMockMethodCallHandler(_channel, (call) async {
      await _draw(call.arguments as Map<Object?, Object?>);
      return null;
    });
    addTearDown(() => _messenger.setMockMethodCallHandler(_channel, null));
  }

  final TestDefaultBinaryMessenger _messenger;

  /// Every drawing as (page, width in pixels).
  final drawn = <(int, int)>[];

  /// The size of the pages in points.
  Size size = const Size(595, 842);

  Future<void> _draw(Map<Object?, Object?> wish) async {
    final pages = (wish['doc']! as Uint8List).first;
    final page = (wish['pages']! as List<Object?>).single! as int;
    final scale = wish['scale']! as double;
    final job = wish['job'];
    if (pages < 255 && page < pages) {
      final width = (size.width * scale).round();
      final height = (size.height * scale).round();
      drawn.add((page, width));
      await _tell('onPageRasterized', {
        'job': job,
        'width': width,
        'height': height,
        'image': Uint8List(width * height * 4),
      });
    }
    await _tell('onPageRasterEnd', {
      'job': job,
      'error': pages == 255 ? 'broken' : null,
    });
  }

  Future<void> _tell(String method, Map<String, Object?> news) =>
      _messenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(MethodCall(method, news)),
        (_) {},
      );
}
