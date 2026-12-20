import 'dart:ui';

import 'package:vector_math/vector_math_64.dart';

import '../../ros/messages.dart';
import '../display.dart';
import '../projector.dart';
import 'basic_displays.dart';

/// visualization_msgs/Marker and MarkerArray (basic shapes, lines, points, text).
class MarkerDisplay extends Display {
  MarkerDisplay(super.ctx, {super.topic = '/visualization_marker_array', this.isArray = true});

  final bool isArray;
  final Map<String, MarkerMsg> _markers = {};

  @override
  String get kind => isArray ? 'MarkerArray' : 'Marker';
  @override
  String get rosType =>
      isArray ? 'visualization_msgs/msg/MarkerArray' : 'visualization_msgs/msg/Marker';
  @override
  int get throttleMs => 100;

  @override
  void onMessage(Map<String, dynamic> msg) {
    if (isArray) {
      for (final m in (msg['markers'] as List?) ?? const []) {
        _apply(MarkerMsg.fromJson((m as Map).cast<String, dynamic>()));
      }
    } else {
      _apply(MarkerMsg.fromJson(msg));
    }
  }

  void _apply(MarkerMsg m) {
    switch (m.action) {
      case MarkerMsg.deleteAll:
        _markers.clear();
      case MarkerMsg.delete:
        _markers.remove(m.key);
      default:
        _markers[m.key] = m;
    }
  }

  @override
  void paint(Canvas canvas, Projector p) {
    for (final m in _markers.values) {
      final f = resolve(m.frameId);
      if (f == null) continue;
      final pose = f.multiplied(m.pose);
      final color = Color(m.color.argb);
      final stroke = Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke;
      switch (m.type) {
        case MarkerMsg.arrow:
          if (m.points.length >= 2) {
            drawSegment(canvas, p, pose.transformed3(m.points[0]),
                pose.transformed3(m.points[1]), stroke);
          } else {
            drawArrow(canvas, p, pose, m.scale.x, stroke);
          }
        case MarkerMsg.cube:
        case MarkerMsg.cylinder:
        case MarkerMsg.sphere:
          _wireBox(canvas, p, pose, m.scale, stroke);
        case MarkerMsg.lineStrip:
          for (var i = 0; i + 1 < m.points.length; i++) {
            drawSegment(canvas, p, pose.transformed3(m.points[i]),
                pose.transformed3(m.points[i + 1]), _colored(m, i, stroke));
          }
        case MarkerMsg.lineList:
          for (var i = 0; i + 1 < m.points.length; i += 2) {
            drawSegment(canvas, p, pose.transformed3(m.points[i]),
                pose.transformed3(m.points[i + 1]), _colored(m, i, stroke));
          }
        case MarkerMsg.cubeList:
        case MarkerMsg.sphereList:
        case MarkerMsg.pointsType:
          final dot = Paint()
            ..strokeWidth = 4
            ..strokeCap = StrokeCap.round;
          for (var i = 0; i < m.points.length; i++) {
            final s = p.project(pose.transformed3(m.points[i]));
            if (s == null) continue;
            dot.color = i < m.colors.length ? Color(m.colors[i].argb) : color;
            canvas.drawPoints(PointMode.points, [s], dot);
          }
        case MarkerMsg.textViewFacing:
          final s = p.project(pose.transformed3(Vector3.zero()));
          if (s != null) drawLabel(canvas, s, m.text, color: color);
      }
    }
  }

  Paint _colored(MarkerMsg m, int i, Paint base) => i < m.colors.length
      ? (Paint()
        ..color = Color(m.colors[i].argb)
        ..strokeWidth = base.strokeWidth)
      : base;

  void _wireBox(Canvas c, Projector p, Matrix4 pose, Vector3 s, Paint paint) {
    final h = s * 0.5;
    final corners = [
      for (final x in [-h.x, h.x])
        for (final y in [-h.y, h.y])
          for (final z in [-h.z, h.z]) pose.transformed3(Vector3(x, y, z)),
    ];
    const edges = [
      [0, 1], [2, 3], [4, 5], [6, 7], // z edges
      [0, 2], [1, 3], [4, 6], [5, 7], // y edges
      [0, 4], [1, 5], [2, 6], [3, 7], // x edges
    ];
    for (final e in edges) {
      drawSegment(c, p, corners[e[0]], corners[e[1]], paint);
    }
  }

  @override
  void stop() {
    super.stop();
    _markers.clear();
  }
}
