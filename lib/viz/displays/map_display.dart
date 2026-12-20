import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:vector_math/vector_math_64.dart';

import '../../ros/messages.dart';
import '../display.dart';
import '../projector.dart';

/// nav_msgs/OccupancyGrid rendered as a texture on the ground plane.
class MapDisplay extends Display {
  MapDisplay(super.ctx, {super.topic = '/map'});

  OccupancyGrid? _grid;
  ui.Image? _image;
  double alpha = 0.7;

  @override
  String get kind => 'Map';
  @override
  String get rosType => 'nav_msgs/msg/OccupancyGrid';
  @override
  int get throttleMs => 1000;

  @override
  void onMessage(Map<String, dynamic> msg) {
    final g = OccupancyGrid.fromJson(msg);
    if (g.width == 0 || g.height == 0 || g.data.length < g.width * g.height) {
      status = 'Empty or truncated map';
      return;
    }
    _grid = g;
    final rgba = Uint8List(g.width * g.height * 4);
    final a = (alpha * 255).round();
    for (var i = 0; i < g.width * g.height; i++) {
      final v = g.data[i];
      final o = i * 4;
      if (v < 0) {
        // unknown
        rgba[o] = 0x40;
        rgba[o + 1] = 0x58;
        rgba[o + 2] = 0x58;
        rgba[o + 3] = a ~/ 2;
      } else {
        final shade = 255 - (v.clamp(0, 100) * 255 ~/ 100);
        rgba[o] = shade;
        rgba[o + 1] = shade;
        rgba[o + 2] = shade;
        rgba[o + 3] = a;
      }
    }
    ui.decodeImageFromPixels(rgba, g.width, g.height, ui.PixelFormat.rgba8888, (img) {
      _image?.dispose();
      _image = img;
      ctx.requestRepaint();
    });
  }

  @override
  void paint(ui.Canvas canvas, Projector p) {
    final g = _grid, img = _image;
    if (g == null || img == null) return;
    final m = resolve(g.frameId);
    if (m == null) return;
    final model = m.multiplied(g.origin)
      ..multiply(Matrix4.diagonal3Values(g.resolution, g.resolution, 1));
    // Canvas perspective breaks down when part of the plane is behind the eye.
    if (!p.planeVisible(model, g.width.toDouble(), g.height.toDouble())) return;
    canvas.save();
    canvas.transform(p.planeTransform(model));
    canvas.drawImage(img, ui.Offset.zero, ui.Paint()..filterQuality = ui.FilterQuality.none);
    canvas.restore();
  }

  @override
  void stop() {
    super.stop();
    _image?.dispose();
    _image = null;
    _grid = null;
  }
}
