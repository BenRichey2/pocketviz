import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketviz/ros/messages.dart';
import 'package:pocketviz/ros/tf_buffer.dart';
import 'package:vector_math/vector_math_64.dart';

Map<String, dynamic> tf(String parent, String child, List<double> xyz, {double yaw = 0}) => {
      'header': {'frame_id': parent},
      'child_frame_id': child,
      'transform': {
        'translation': {'x': xyz[0], 'y': xyz[1], 'z': xyz[2]},
        'rotation': {'x': 0, 'y': 0, 'z': math.sin(yaw / 2), 'w': math.cos(yaw / 2)},
      },
    };

void main() {
  test('chains through a common ancestor', () {
    final b = TfBuffer()
      ..addAll(parseTfMessage({
        'transforms': [
          tf('map', 'odom', [1, 0, 0]),
          tf('odom', 'base_link', [0, 2, 0], yaw: math.pi / 2),
          tf('base_link', 'laser', [0.5, 0, 0.2]),
          tf('map', 'camera_map', [0, 0, 3]),
        ]
      }));

    // laser origin in map: odom(1,0,0) + base(0,2,0) + yaw90 * (0.5,0,0) = (1,2.5,0.2)
    final m = b.lookup('map', 'laser')!;
    final p = m.transformed3(Vector3.zero());
    expect(p.x, closeTo(1, 1e-9));
    expect(p.y, closeTo(2.5, 1e-9));
    expect(p.z, closeTo(0.2, 1e-9));

    // sibling branch: laser expressed in camera_map
    final q = b.lookup('camera_map', 'laser')!.transformed3(Vector3.zero());
    expect(q.z, closeTo(-2.8, 1e-9));

    expect(b.lookup('map', 'unknown'), isNull);
    expect(b.lookup('laser', 'laser'), Matrix4.identity());
  });

  test('LaserScan drops invalid ranges', () {
    final s = LaserScan.fromJson({
      'header': {'frame_id': '/laser'},
      'angle_min': 0.0,
      'angle_increment': math.pi / 2,
      'range_min': 0.1,
      'range_max': 10.0,
      'ranges': [1.0, null, 0.05, 2.0],
    });
    expect(s.frameId, 'laser');
    expect(s.points.length, 6); // two valid points
    expect(s.points[0], closeTo(1, 1e-6));
    expect(s.points[3], closeTo(0, 1e-6)); // index 3: angle = 3*pi/2
    expect(s.points[4], closeTo(-2, 1e-6));
  });
}
