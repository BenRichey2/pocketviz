import 'package:vector_math/vector_math_64.dart';

import 'messages.dart';

/// Latest-value TF tree. Each frame stores its transform to its parent.
/// No time interpolation (MVP): lookups use the most recent transforms.
class TfBuffer {
  final Map<String, StampedTransform> _toParent = {};
  int _version = 0;

  /// Bumps whenever the tree changes; viewers use it to repaint.
  int get version => _version;

  Iterable<String> get frames sync* {
    final seen = <String>{};
    for (final t in _toParent.values) {
      if (seen.add(t.child)) yield t.child;
      if (seen.add(t.parent)) yield t.parent;
    }
  }

  void addAll(Iterable<StampedTransform> ts) {
    for (final t in ts) {
      if (t.child.isEmpty || t.parent.isEmpty) continue;
      _toParent[t.child] = t;
    }
    _version++;
  }

  void clear() {
    _toParent.clear();
    _version++;
  }

  /// Chain from [frame] to its root: [frame -> parent, parent -> grandparent, ...]
  List<StampedTransform> _chain(String frame) {
    final out = <StampedTransform>[];
    var f = frame;
    final visited = <String>{};
    while (true) {
      final t = _toParent[f];
      if (t == null || !visited.add(f)) break;
      out.add(t);
      f = t.parent;
    }
    return out;
  }

  /// Transform that maps points in [source] into [target], or null if the
  /// frames are not connected.
  Matrix4? lookup(String target, String source) {
    if (target == source) return Matrix4.identity();
    final up = _chain(source);
    final down = _chain(target);

    // Frames along each chain (index i = frame before applying chain[i]).
    final upFrames = [source, for (final t in up) t.parent];
    final downFrames = [target, for (final t in down) t.parent];
    final downIndex = {for (var i = 0; i < downFrames.length; i++) downFrames[i]: i};

    for (var i = 0; i < upFrames.length; i++) {
      final j = downIndex[upFrames[i]];
      if (j == null) continue;
      // source -> common ancestor
      final srcToCommon = Matrix4.identity();
      for (var k = i - 1; k >= 0; k--) {
        srcToCommon.multiply(up[k].matrix);
      }
      // target -> common ancestor
      final tgtToCommon = Matrix4.identity();
      for (var k = j - 1; k >= 0; k--) {
        tgtToCommon.multiply(down[k].matrix);
      }
      return Matrix4.inverted(tgtToCommon)..multiply(srcToCommon);
    }
    return null;
  }

  /// Parent of [frame], if known (for drawing TF tree links).
  String? parentOf(String frame) => _toParent[frame]?.parent;
}
