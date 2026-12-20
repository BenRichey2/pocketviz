import 'dart:typed_data';
import 'dart:ui';

import 'package:vector_math/vector_math_64.dart';

import 'camera.dart';

/// World (fixed frame) -> screen projection for one frame of rendering.
class Projector {
  Projector(OrbitCamera cam, this.size) {
    view = makeViewMatrix(cam.eye, cam.focus, Vector3(0, 0, 1));
    proj = makePerspectiveMatrix(cam.fovY, size.width / size.height, 0.05, 1000);
    // Column-major: NDC -> pixels.
    viewport = Matrix4(size.width / 2, 0, 0, 0, 0, -size.height / 2, 0, 0, 0, 0, 1, 0,
        size.width / 2, size.height / 2, 0, 1);
    viewProj = proj.multiplied(view);
  }

  final Size size;
  late final Matrix4 view, proj, viewport, viewProj;

  /// Projects [p] to screen; returns null if behind the camera.
  Offset? project(Vector3 p) {
    final v = viewProj.transform(Vector4(p.x, p.y, p.z, 1));
    if (v.w <= 0.05) return null;
    return Offset((v.x / v.w + 1) * 0.5 * size.width, (1 - v.y / v.w) * 0.5 * size.height);
  }

  /// Projects xyz triples (in a frame given by [model]) into screen points.
  /// Returns parallel arrays: screen xy pairs and the source point index.
  ({Float32List xy, Int32List index}) projectAll(Float32List xyz, Matrix4 model) {
    final m = viewProj.multiplied(model);
    final s = m.storage;
    final n = xyz.length ~/ 3;
    final xy = Float32List(n * 2);
    final idx = Int32List(n);
    final hw = size.width * 0.5, hh = size.height * 0.5;
    var k = 0;
    for (var i = 0; i < n; i++) {
      final x = xyz[i * 3], y = xyz[i * 3 + 1], z = xyz[i * 3 + 2];
      final w = s[3] * x + s[7] * y + s[11] * z + s[15];
      if (w <= 0.05) continue;
      final cx = s[0] * x + s[4] * y + s[8] * z + s[12];
      final cy = s[1] * x + s[5] * y + s[9] * z + s[13];
      xy[k * 2] = (cx / w + 1) * hw;
      xy[k * 2 + 1] = (1 - cy / w) * hh;
      idx[k] = i;
      k++;
    }
    return (xy: Float32List.sublistView(xy, 0, k * 2), index: Int32List.sublistView(idx, 0, k));
  }

  /// Canvas transform that draws the z=0 plane of [model] in perspective.
  /// Used for flat images such as occupancy grids.
  Float64List planeTransform(Matrix4 model) {
    final m = viewport.multiplied(viewProj)..multiply(model);
    // Drop z so Skia/Impeller don't depth-clip; keep perspective in w.
    m.setRow(2, Vector4(0, 0, 0, 0));
    return m.storage;
  }

  /// True if every corner of [model]'s plane rectangle is in front of the camera.
  bool planeVisible(Matrix4 model, double w, double h) {
    for (final c in [Vector3(0, 0, 0), Vector3(w, 0, 0), Vector3(0, h, 0), Vector3(w, h, 0)]) {
      final p = model.transformed3(c);
      final v = viewProj.transform(Vector4(p.x, p.y, p.z, 1));
      if (v.w <= 0.05) return false;
    }
    return true;
  }
}
