import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:vector_math/vector_math_64.dart';

import '../ros/rosbridge_client.dart';
import '../ros/tf_buffer.dart';
import 'projector.dart';

/// Shared state that every display renders against.
class VizContext extends ChangeNotifier {
  VizContext(this.ros, this.tf);
  final RosbridgeClient ros;
  final TfBuffer tf;

  String _fixedFrame = 'map';
  String get fixedFrame => _fixedFrame;
  set fixedFrame(String f) {
    _fixedFrame = f;
    notifyListeners();
  }

  /// Ask the viewport to repaint (new data arrived).
  void requestRepaint() => notifyListeners();

  Matrix4? toFixed(String frame) =>
      tf.lookup(_fixedFrame, frame.isEmpty ? _fixedFrame : frame);
}

/// Base class for an RViz-style display plugin.
abstract class Display {
  Display(this.ctx, {this.topic = ''});

  final VizContext ctx;
  String topic;
  bool enabled = true;

  /// Human-readable problem shown in the displays panel (like RViz's status).
  String? status;

  /// Display kind label, e.g. "LaserScan".
  String get kind;

  /// ROS message type to subscribe with, or null for displays with no topic.
  String? get rosType;

  /// Rate limit requested from rosbridge, in ms.
  int get throttleMs => 50;

  RosSubscription? _sub;

  void start() {
    stop();
    final t = rosType;
    if (!enabled || t == null || topic.isEmpty) return;
    _sub = ctx.ros.subscribe(topic, t, (m) {
      try {
        onMessage(m);
        status = null;
      } catch (e) {
        status = 'Bad message: $e';
        debugPrint('$kind $topic: $e');
      }
      ctx.requestRepaint();
    }, throttleMs: throttleMs);
  }

  void stop() {
    _sub?.cancel();
    _sub = null;
  }

  void onMessage(Map<String, dynamic> msg) {}

  void paint(Canvas canvas, Projector p);

  /// Resolve a message frame to the fixed frame, updating [status] on failure.
  Matrix4? resolve(String frame) {
    final m = ctx.toFixed(frame);
    if (m == null) {
      status = 'No transform from "$frame" to "${ctx.fixedFrame}"';
    }
    return m;
  }
}
