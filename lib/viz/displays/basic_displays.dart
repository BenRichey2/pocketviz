import 'dart:typed_data';
import 'dart:ui' hide TextStyle;

import 'package:flutter/painting.dart' show TextPainter, TextSpan, TextStyle, TextDirection;
import 'package:vector_math/vector_math_64.dart';

import '../../ros/messages.dart';
import '../colors.dart';
import '../display.dart';
import '../projector.dart';

Paint _stroke(Color c, [double w = 1.5]) => Paint()
  ..color = c
  ..strokeWidth = w
  ..strokeCap = StrokeCap.round
  ..style = PaintingStyle.stroke;

void drawSegment(Canvas c, Projector p, Vector3 a, Vector3 b, Paint paint) {
  final sa = p.project(a), sb = p.project(b);
  if (sa != null && sb != null) c.drawLine(sa, sb, paint);
}

void drawLabel(Canvas c, Offset at, String text, {Color color = const Color(0xFFFFFFFF)}) {
  final tp = TextPainter(
    text: TextSpan(text: text, style: TextStyle(color: color, fontSize: 11)),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(c, at + const Offset(4, -14));
}

/// Draws a polyline of model-frame xyz triples, as a strip.
void drawStrip(Canvas c, Projector p, Matrix4 model, Float32List xyz, Paint paint) {
  Offset? prev;
  for (var i = 0; i < xyz.length; i += 3) {
    final s = p.project(model.transformed3(Vector3(xyz[i], xyz[i + 1], xyz[i + 2])));
    if (s != null && prev != null) c.drawLine(prev, s, paint);
    prev = s;
  }
}

/// Colours points into buckets and draws each bucket with one call.
void drawColoredPoints(Canvas c, Projector p, Matrix4 model, Float32List xyz,
    Float32List? scalar, double pointSize) {
  const buckets = 12;
  final colors = rainbow(buckets);
  final proj = p.projectAll(xyz, model);
  final n = proj.index.length;
  if (n == 0) return;

  // Scalar per point: intensity if present, else fixed-frame height.
  final vals = Float32List(n);
  final mz = model.storage; // row 2 gives world z
  for (var k = 0; k < n; k++) {
    final i = proj.index[k];
    vals[k] = scalar != null
        ? scalar[i]
        : mz[2] * xyz[i * 3] + mz[6] * xyz[i * 3 + 1] + mz[10] * xyz[i * 3 + 2] + mz[14];
  }
  var lo = double.infinity, hi = double.negativeInfinity;
  for (final v in vals) {
    if (v < lo) lo = v;
    if (v > hi) hi = v;
  }
  final range = (hi - lo).abs() < 1e-6 ? 1.0 : hi - lo;

  final counts = Int32List(buckets);
  final bucketOf = Int32List(n);
  for (var k = 0; k < n; k++) {
    final b = (((vals[k] - lo) / range) * (buckets - 1)).round().clamp(0, buckets - 1);
    bucketOf[k] = b;
    counts[b]++;
  }
  final lists = [for (final cnt in counts) Float32List(cnt * 2)];
  final fill = Int32List(buckets);
  for (var k = 0; k < n; k++) {
    final b = bucketOf[k];
    final o = fill[b]++ * 2;
    lists[b][o] = proj.xy[k * 2];
    lists[b][o + 1] = proj.xy[k * 2 + 1];
  }
  final paint = Paint()
    ..strokeWidth = pointSize
    ..strokeCap = StrokeCap.round;
  for (var b = 0; b < buckets; b++) {
    if (lists[b].isEmpty) continue;
    paint.color = colors[b];
    c.drawRawPoints(PointMode.points, lists[b], paint);
  }
}

// ---------------------------------------------------------------------------

class GridDisplay extends Display {
  GridDisplay(super.ctx);
  int cells = 20;
  double cellSize = 1.0;

  @override
  String get kind => 'Grid';
  @override
  String? get rosType => null;

  @override
  void paint(Canvas canvas, Projector p) {
    final paint = _stroke(const Color(0x66A0A0A4), 1);
    final h = cells * cellSize / 2;
    for (var i = 0; i <= cells; i++) {
      final t = -h + i * cellSize;
      drawSegment(canvas, p, Vector3(t, -h, 0), Vector3(t, h, 0), paint);
      drawSegment(canvas, p, Vector3(-h, t, 0), Vector3(h, t, 0), paint);
    }
  }
}

class TfDisplay extends Display {
  TfDisplay(super.ctx);
  double axisLength = 0.3;
  bool showNames = true;

  @override
  String get kind => 'TF';
  @override
  String? get rosType => null; // TF is fed by AppState into the shared buffer.

  @override
  void paint(Canvas canvas, Projector p) {
    final red = _stroke(const Color(0xFFFF3B30), 2);
    final green = _stroke(const Color(0xFF34C759), 2);
    final blue = _stroke(const Color(0xFF0A84FF), 2);
    final link = _stroke(const Color(0x99FFD60A), 1);
    var any = false;
    for (final f in ctx.tf.frames) {
      final m = ctx.toFixed(f);
      if (m == null) continue;
      any = true;
      final o = m.transformed3(Vector3.zero());
      drawSegment(canvas, p, o, m.transformed3(Vector3(axisLength, 0, 0)), red);
      drawSegment(canvas, p, o, m.transformed3(Vector3(0, axisLength, 0)), green);
      drawSegment(canvas, p, o, m.transformed3(Vector3(0, 0, axisLength)), blue);
      final parent = ctx.tf.parentOf(f);
      if (parent != null) {
        final pm = ctx.toFixed(parent);
        if (pm != null) drawSegment(canvas, p, o, pm.transformed3(Vector3.zero()), link);
      }
      if (showNames) {
        final s = p.project(o);
        if (s != null) drawLabel(canvas, s, f);
      }
    }
    status = any ? null : 'No frames connected to "${ctx.fixedFrame}"';
  }
}

class LaserScanDisplay extends Display {
  LaserScanDisplay(super.ctx, {super.topic = '/scan'});
  LaserScan? _last;
  double pointSize = 3;

  @override
  String get kind => 'LaserScan';
  @override
  String get rosType => 'sensor_msgs/msg/LaserScan';

  @override
  void onMessage(Map<String, dynamic> msg) => _last = LaserScan.fromJson(msg);

  @override
  void paint(Canvas canvas, Projector p) {
    final s = _last;
    if (s == null) return;
    final m = resolve(s.frameId);
    if (m == null) return;
    final proj = p.projectAll(s.points, m);
    canvas.drawRawPoints(
        PointMode.points,
        proj.xy,
        Paint()
          ..color = const Color(0xFFFF453A)
          ..strokeWidth = pointSize
          ..strokeCap = StrokeCap.round);
  }
}

class PointCloud2Display extends Display {
  PointCloud2Display(super.ctx, {super.topic = '/points'});
  PointCloud? _last;
  double pointSize = 2;
  int maxPoints = 80000;

  @override
  String get kind => 'PointCloud2';
  @override
  String get rosType => 'sensor_msgs/msg/PointCloud2';
  @override
  int get throttleMs => 150; // clouds are heavy over JSON

  @override
  void onMessage(Map<String, dynamic> msg) =>
      _last = PointCloud.fromJson(msg, maxPoints: maxPoints);

  @override
  void paint(Canvas canvas, Projector p) {
    final c = _last;
    if (c == null) return;
    final m = resolve(c.frameId);
    if (m == null) return;
    drawColoredPoints(canvas, p, m, c.xyz, c.scalar, pointSize);
  }
}

class PathDisplay extends Display {
  PathDisplay(super.ctx, {super.topic = '/plan'});
  PathMsg? _last;
  Color color = const Color(0xFF30D158);

  @override
  String get kind => 'Path';
  @override
  String get rosType => 'nav_msgs/msg/Path';

  @override
  void onMessage(Map<String, dynamic> msg) => _last = PathMsg.fromJson(msg);

  @override
  void paint(Canvas canvas, Projector p) {
    final path = _last;
    if (path == null || path.poses.isEmpty) return;
    final m = resolve(path.frameId);
    if (m == null) return;
    final xyz = Float32List(path.poses.length * 3);
    for (var i = 0; i < path.poses.length; i++) {
      final t = path.poses[i].getTranslation();
      xyz[i * 3] = t.x;
      xyz[i * 3 + 1] = t.y;
      xyz[i * 3 + 2] = t.z;
    }
    drawStrip(canvas, p, m, xyz, _stroke(color, 2.5));
  }
}

class OdometryDisplay extends Display {
  OdometryDisplay(super.ctx, {super.topic = '/odom'});
  final List<(String, Matrix4)> _history = [];
  int keep = 20;
  double arrowLength = 0.5;

  @override
  String get kind => 'Odometry';
  @override
  String get rosType => 'nav_msgs/msg/Odometry';
  @override
  int get throttleMs => 200;

  @override
  void onMessage(Map<String, dynamic> msg) {
    final o = OdometryMsg.fromJson(msg);
    _history.add((o.frameId, o.pose));
    if (_history.length > keep) _history.removeAt(0);
  }

  @override
  void paint(Canvas canvas, Projector p) {
    final paint = _stroke(const Color(0xFFFF9F0A), 2);
    for (final (frame, pose) in _history) {
      final m = resolve(frame);
      if (m == null) return;
      final w = m.multiplied(pose);
      drawArrow(canvas, p, w, arrowLength, paint);
    }
  }
}

/// Arrow along +X of [pose].
void drawArrow(Canvas c, Projector p, Matrix4 pose, double len, Paint paint) {
  final o = pose.transformed3(Vector3.zero());
  final tip = pose.transformed3(Vector3(len, 0, 0));
  drawSegment(c, p, o, tip, paint);
  drawSegment(c, p, tip, pose.transformed3(Vector3(len * 0.75, len * 0.12, 0)), paint);
  drawSegment(c, p, tip, pose.transformed3(Vector3(len * 0.75, -len * 0.12, 0)), paint);
}
