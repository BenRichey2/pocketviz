import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../ros/image_messages.dart';
import '../display.dart';
import '../projector.dart';

/// sensor_msgs/Image or sensor_msgs/CompressedImage, shown in an image panel
/// beside the 3D view (as RViz does) rather than inside it.
class ImageDisplay extends Display {
  ImageDisplay(super.ctx, {String? topic, this.compressed = false})
      : super(topic: topic ?? (compressed ? '/camera/image_raw/compressed' : '/camera/image_raw'));

  final bool compressed;

  /// Latest decoded frame, or null before the first one.
  ui.Image? get image => _current;

  /// e.g. "320×240 rgb8" or "jpeg 18 KB".
  String info = '';

  ui.Image? _current, _previous;
  bool _busy = false;
  int _generation = 0; // bumps on stop(), so late decodes are dropped

  @override
  String get kind => compressed ? 'CompressedImage' : 'Image';
  @override
  String get rosType =>
      compressed ? 'sensor_msgs/msg/CompressedImage' : 'sensor_msgs/msg/Image';
  @override
  int get throttleMs => 100; // at most 10 fps over JSON

  @override
  void onMessage(Map<String, dynamic> msg) {
    if (_busy) return; // still decoding the previous frame: drop this one
    _busy = true;
    final gen = _generation;
    _decode(msg).then((img) {
      if (gen != _generation) {
        img.dispose();
        return;
      }
      // Keep the previous frame alive one more update: the panel may still
      // be painting it until it rebuilds with the new one.
      _previous?.dispose();
      _previous = _current;
      _current = img;
      status = null;
    }, onError: (Object e) {
      if (gen == _generation) status = e is UnsupportedError ? '${e.message}' : 'Decode failed: $e';
    }).whenComplete(() {
      _busy = false;
      ctx.requestRepaint();
    });
  }

  Future<ui.Image> _decode(Map<String, dynamic> msg) async {
    if (compressed) {
      final c = RosCompressedImage.fromJson(msg);
      info = '${c.format.isEmpty ? 'compressed' : c.format} ${(c.data.length / 1024).round()} KB';
      final codec = await ui.instantiateImageCodec(c.data);
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    }
    final r = RosImage.fromJson(msg);
    info = '${r.width}×${r.height} ${r.encoding}';
    final rgba = rawImageToRgba(r);
    return _fromPixels(rgba, r.width, r.height);
  }

  static Future<ui.Image> _fromPixels(Uint8List rgba, int w, int h) {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(rgba, w, h, ui.PixelFormat.rgba8888, done.complete);
    return done.future;
  }

  @override
  void paint(ui.Canvas canvas, Projector p) {} // drawn by ImagePanels

  @override
  void stop() {
    super.stop();
    _generation++;
    _busy = false;
    _previous?.dispose();
    _current?.dispose();
    _previous = _current = null;
    info = '';
  }
}
