import 'dart:math' as math;

import 'package:vector_math/vector_math_64.dart';

/// RViz-style orbit camera (Z up).
class OrbitCamera {
  double yaw = math.pi * 0.75; // around Z
  double pitch = 0.7; // elevation, radians
  double distance = 10;
  Vector3 focus = Vector3.zero();
  double fovY = 60 * math.pi / 180;

  Vector3 get eye {
    final cp = math.cos(pitch);
    return focus +
        Vector3(distance * cp * math.cos(yaw), distance * cp * math.sin(yaw),
            distance * math.sin(pitch));
  }

  void orbit(double dx, double dy) {
    yaw -= dx * 0.01;
    pitch = (pitch + dy * 0.01).clamp(-1.55, 1.55);
  }

  void zoom(double factor) {
    distance = (distance / factor).clamp(0.2, 500.0);
  }

  /// Pan the focal point in the ground plane, scaled by distance.
  void pan(double dx, double dy) {
    final s = distance * 0.0015;
    final right = Vector3(-math.sin(yaw), math.cos(yaw), 0);
    final fwd = Vector3(-math.cos(yaw), -math.sin(yaw), 0);
    focus += right * (-dx * s) + fwd * (dy * s);
  }

  /// Top-down view, like RViz's TopDownOrtho (perspective approximation).
  void topDown() {
    pitch = 1.55;
    yaw = -math.pi / 2;
  }
}
