// Decoders for the rosbridge JSON encoding of common ROS 2 messages.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:vector_math/vector_math_64.dart';

double _d(dynamic v) => v == null ? 0.0 : (v as num).toDouble();

Map<String, dynamic> _m(dynamic v) =>
    v is Map ? v.cast<String, dynamic>() : const <String, dynamic>{};

String frameIdOf(Map<String, dynamic> msg) =>
    _stripSlash((_m(msg['header'])['frame_id'] as String?) ?? '');

String _stripSlash(String f) => f.startsWith('/') ? f.substring(1) : f;

Vector3 vec3(dynamic j) {
  final m = _m(j);
  return Vector3(_d(m['x']), _d(m['y']), _d(m['z']));
}

Quaternion quat(dynamic j) {
  final m = _m(j);
  if (m.isEmpty) return Quaternion.identity();
  return Quaternion(_d(m['x']), _d(m['y']), _d(m['z']), _d(m['w']));
}

/// geometry_msgs/Pose -> 4x4
Matrix4 poseToMatrix(dynamic pose) {
  final p = _m(pose);
  return Matrix4.compose(vec3(p['position']), quat(p['orientation']), Vector3.all(1));
}

/// geometry_msgs/Transform -> 4x4
Matrix4 transformToMatrix(dynamic t) {
  final m = _m(t);
  return Matrix4.compose(vec3(m['translation']), quat(m['rotation']), Vector3.all(1));
}

/// rosbridge sends uint8[] as base64 strings; tolerate plain lists too.
Uint8List decodeBytes(dynamic data) {
  if (data is String) return base64Decode(data);
  if (data is List) return Uint8List.fromList(data.cast<int>());
  return Uint8List(0);
}

class StampedTransform {
  StampedTransform(this.parent, this.child, this.matrix, {this.isStatic = false});
  final String parent;
  final String child;
  final Matrix4 matrix; // child -> parent
  final bool isStatic;
}

/// tf2_msgs/TFMessage
List<StampedTransform> parseTfMessage(Map<String, dynamic> msg, {bool isStatic = false}) {
  final list = (msg['transforms'] as List?) ?? const [];
  return [
    for (final t in list)
      StampedTransform(
        frameIdOf(_m(t)),
        _stripSlash((_m(t)['child_frame_id'] as String?) ?? ''),
        transformToMatrix(_m(t)['transform']),
        isStatic: isStatic,
      ),
  ];
}

class LaserScan {
  LaserScan(this.frameId, this.points);
  final String frameId;
  final Float32List points; // xyz triples in sensor frame

  factory LaserScan.fromJson(Map<String, dynamic> m) {
    final ranges = (m['ranges'] as List?) ?? const [];
    final a0 = _d(m['angle_min']);
    final inc = _d(m['angle_increment']);
    final rmin = _d(m['range_min']);
    final rmax = _d(m['range_max']);
    final out = Float32List(ranges.length * 3);
    var n = 0;
    for (var i = 0; i < ranges.length; i++) {
      final rv = ranges[i];
      if (rv is! num) continue; // null encodes NaN/inf in JSON
      final r = rv.toDouble();
      if (!r.isFinite || r < rmin || r > rmax) continue;
      final a = a0 + inc * i;
      out[n++] = r * math.cos(a);
      out[n++] = r * math.sin(a);
      out[n++] = 0;
    }
    return LaserScan(frameIdOf(m), Float32List.sublistView(out, 0, n));
  }
}

class OccupancyGrid {
  OccupancyGrid(this.frameId, this.width, this.height, this.resolution, this.origin, this.data);
  final String frameId;
  final int width, height;
  final double resolution;
  final Matrix4 origin;
  final Int8List data;

  factory OccupancyGrid.fromJson(Map<String, dynamic> m) {
    final info = _m(m['info']);
    final raw = m['data'];
    final Int8List data;
    if (raw is String) {
      data = Int8List.sublistView(base64Decode(raw));
    } else {
      data = Int8List.fromList(((raw as List?) ?? const []).cast<int>());
    }
    return OccupancyGrid(
      frameIdOf(m),
      (info['width'] as num?)?.toInt() ?? 0,
      (info['height'] as num?)?.toInt() ?? 0,
      _d(info['resolution']),
      poseToMatrix(info['origin']),
      data,
    );
  }
}

class PathMsg {
  PathMsg(this.frameId, this.poses);
  final String frameId;
  final List<Matrix4> poses;

  factory PathMsg.fromJson(Map<String, dynamic> m) => PathMsg(
        frameIdOf(m),
        [for (final p in (m['poses'] as List?) ?? const []) poseToMatrix(_m(p)['pose'])],
      );
}

class OdometryMsg {
  OdometryMsg(this.frameId, this.pose);
  final String frameId;
  final Matrix4 pose;

  factory OdometryMsg.fromJson(Map<String, dynamic> m) =>
      OdometryMsg(frameIdOf(m), poseToMatrix(_m(m['pose'])['pose']));
}

class PointCloud {
  PointCloud(this.frameId, this.xyz, this.scalar);
  final String frameId;
  final Float32List xyz;
  final Float32List? scalar; // intensity, or null (colour by z)

  /// sensor_msgs/PointCloud2. Supports FLOAT32 / FLOAT64 x, y, z and
  /// optional intensity. Points with NaN coordinates are dropped.
  factory PointCloud.fromJson(Map<String, dynamic> m, {int maxPoints = 100000}) {
    final fields = <String, Map<String, dynamic>>{
      for (final f in (m['fields'] as List?) ?? const []) _m(f)['name'] as String: _m(f),
    };
    final bytes = decodeBytes(m['data']);
    final bd = ByteData.sublistView(bytes);
    final endian = (m['is_bigendian'] == true) ? Endian.big : Endian.little;
    final step = (m['point_step'] as num?)?.toInt() ?? 0;
    final total = step == 0 ? 0 : bytes.length ~/ step;
    if (!fields.containsKey('x') || total == 0) {
      return PointCloud(frameIdOf(m), Float32List(0), null);
    }

    double Function(int base) reader(Map<String, dynamic> f) {
      final off = (f['offset'] as num).toInt();
      switch ((f['datatype'] as num).toInt()) {
        case 8:
          return (b) => bd.getFloat64(b + off, endian);
        case 7:
          return (b) => bd.getFloat32(b + off, endian);
        case 2:
          return (b) => bd.getUint8(b + off).toDouble();
        case 4:
          return (b) => bd.getUint16(b + off, endian).toDouble();
        case 6:
          return (b) => bd.getUint32(b + off, endian).toDouble();
        default:
          return (b) => bd.getFloat32(b + off, endian);
      }
    }

    final rx = reader(fields['x']!), ry = reader(fields['y']!), rz = reader(fields['z']!);
    final ri = fields.containsKey('intensity') ? reader(fields['intensity']!) : null;

    final stride = total > maxPoints ? (total / maxPoints).ceil() : 1;
    final cap = (total / stride).ceil();
    final xyz = Float32List(cap * 3);
    final sc = ri == null ? null : Float32List(cap);
    var n = 0;
    for (var i = 0; i < total; i += stride) {
      final b = i * step;
      final x = rx(b), y = ry(b), z = rz(b);
      if (x.isNaN || y.isNaN || z.isNaN) continue;
      xyz[n * 3] = x;
      xyz[n * 3 + 1] = y;
      xyz[n * 3 + 2] = z;
      if (sc != null) sc[n] = ri!(b);
      n++;
    }
    return PointCloud(
      frameIdOf(m),
      Float32List.sublistView(xyz, 0, n * 3),
      sc == null ? null : Float32List.sublistView(sc, 0, n),
    );
  }
}

class RosColor {
  const RosColor(this.r, this.g, this.b, this.a);
  final double r, g, b, a;
  factory RosColor.fromJson(dynamic j) {
    final m = _m(j);
    return RosColor(_d(m['r']), _d(m['g']), _d(m['b']), m.containsKey('a') ? _d(m['a']) : 1);
  }
  int get argb =>
      ((a * 255).round().clamp(0, 255) << 24) |
      ((r * 255).round().clamp(0, 255) << 16) |
      ((g * 255).round().clamp(0, 255) << 8) |
      (b * 255).round().clamp(0, 255);
}

class MarkerMsg {
  MarkerMsg({
    required this.frameId,
    required this.ns,
    required this.id,
    required this.type,
    required this.action,
    required this.pose,
    required this.scale,
    required this.color,
    required this.points,
    required this.colors,
    required this.text,
  });
  final String frameId, ns, text;
  final int id, type, action;
  final Matrix4 pose;
  final Vector3 scale;
  final RosColor color;
  final List<Vector3> points;
  final List<RosColor> colors;

  String get key => '$ns/$id';

  static const arrow = 0, cube = 1, sphere = 2, cylinder = 3, lineStrip = 4,
      lineList = 5, cubeList = 6, sphereList = 7, pointsType = 8, textViewFacing = 9;
  static const add = 0, delete = 2, deleteAll = 3;

  factory MarkerMsg.fromJson(Map<String, dynamic> m) => MarkerMsg(
        frameId: frameIdOf(m),
        ns: (m['ns'] as String?) ?? '',
        id: (m['id'] as num?)?.toInt() ?? 0,
        type: (m['type'] as num?)?.toInt() ?? 0,
        action: (m['action'] as num?)?.toInt() ?? 0,
        pose: poseToMatrix(m['pose']),
        scale: vec3(m['scale']),
        color: RosColor.fromJson(m['color']),
        points: [for (final p in (m['points'] as List?) ?? const []) vec3(p)],
        colors: [for (final c in (m['colors'] as List?) ?? const []) RosColor.fromJson(c)],
        text: (m['text'] as String?) ?? '',
      );
}
