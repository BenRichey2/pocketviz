import 'package:material_ui/material_ui.dart';

import 'camera.dart';
import 'display.dart';
import 'projector.dart';

/// 3D view with RViz-like touch controls:
/// one finger = orbit, two fingers = pan + pinch zoom, double-tap = top-down.
class VizViewport extends StatefulWidget {
  const VizViewport({super.key, required this.ctx, required this.displays, required this.camera});
  final VizContext ctx;
  final List<Display> displays;
  final OrbitCamera camera;

  @override
  State<VizViewport> createState() => _ViewportState();
}

class _ViewportState extends State<VizViewport> {
  double _lastScale = 1;
  Offset _lastFocal = Offset.zero;
  int _pointers = 0;

  @override
  Widget build(BuildContext context) {
    final cam = widget.camera;
    return GestureDetector(
      onDoubleTap: () => setState(cam.topDown),
      onScaleStart: (d) {
        _lastScale = 1;
        _lastFocal = d.focalPoint;
        _pointers = d.pointerCount;
      },
      onScaleUpdate: (d) {
        final delta = d.focalPoint - _lastFocal;
        _lastFocal = d.focalPoint;
        setState(() {
          if (d.pointerCount != _pointers) {
            _pointers = d.pointerCount; // avoid a jump when a finger lifts/lands
            _lastScale = d.scale;
            return;
          }
          if (d.pointerCount >= 2) {
            cam.pan(delta.dx, delta.dy);
            cam.zoom(d.scale / _lastScale);
            _lastScale = d.scale;
          } else {
            cam.orbit(delta.dx, delta.dy);
          }
        });
      },
      child: ClipRect(
        child: CustomPaint(
          painter: _VizPainter(widget.ctx, widget.displays, cam),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _VizPainter extends CustomPainter {
  _VizPainter(this.ctx, this.displays, this.cam) : super(repaint: ctx);
  final VizContext ctx;
  final List<Display> displays;
  final OrbitCamera cam;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF303030));
    if (size.isEmpty) return;
    final p = Projector(cam, size);
    for (final d in displays) {
      if (d.enabled) d.paint(canvas, p);
    }
  }

  // Camera mutations come through setState, which rebuilds with a new painter.
  @override
  bool shouldRepaint(covariant CustomPainter old) => true;
}
