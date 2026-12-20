import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ros/rosbridge_client.dart';
import 'gamepad_service.dart';
import 'teleop_mapping.dart';

/// Turns gamepad (or on-screen joystick) input into ROS commands.
///
/// Safety behaviour:
///  * Twist output is only sent while the deadman is held (if required).
///  * One zero command is sent when the deadman is released, teleop is
///    disabled, the gamepad disconnects, or [emergencyStop] is called.
///  * The robot should still run its own cmd_vel timeout.
class TeleopController extends ChangeNotifier {
  TeleopController(this.ros, this.pad, this.mapping) {
    pad.addListener(_trackJoyKeys);
  }

  final RosbridgeClient ros;
  final GamepadService pad;
  TeleopMapping mapping;

  bool _enabled = false;
  bool get enabled => _enabled;
  Timer? _timer;
  bool _wasMoving = false;

  /// Last command, for the HUD.
  double linear = 0, angular = 0, strafe = 0;
  bool deadmanHeld = false;

  // On-screen joystick input, normalised -1..1 (forward, left).
  double? _virtualFwd, _virtualLeft;
  void setVirtual(double? fwd, double? left) {
    _virtualFwd = fwd;
    _virtualLeft = left;
  }

  String get _topic =>
      mapping.output == TeleopOutput.joy ? mapping.joyTopic : mapping.twistTopic;

  String get _type => switch (mapping.output) {
        TeleopOutput.twist => 'geometry_msgs/msg/Twist',
        TeleopOutput.twistStamped => 'geometry_msgs/msg/TwistStamped',
        TeleopOutput.joy => 'sensor_msgs/msg/Joy',
      };

  void setEnabled(bool on) {
    if (on == _enabled) return;
    _enabled = on;
    _timer?.cancel();
    if (on) {
      _advertise();
      _timer = Timer.periodic(
          Duration(milliseconds: (1000 / mapping.rateHz.clamp(1, 100)).round()), (_) => _tick());
    } else {
      _stop();
    }
    notifyListeners();
  }

  String? _advTopic;

  void _advertise() {
    if (_advTopic != null && _advTopic != _topic) ros.unadvertise(_advTopic!);
    _advTopic = _topic;
    ros.advertise(_topic, _type);
  }

  /// Call after editing the mapping. Speeds/axes apply live; a topic or
  /// message-type change stops the robot and re-advertises.
  void applyMapping(TeleopMapping m) {
    mapping = m;
    if (_enabled && _advTopic != _topic) {
      setEnabled(false);
      setEnabled(true);
    } else if (_enabled) {
      ros.advertise(_topic, _type); // no-op unless the type changed
    }
    notifyListeners();
  }

  void emergencyStop() {
    _stop();
    if (_enabled) {
      _enabled = false;
      _timer?.cancel();
      notifyListeners();
    }
  }

  double _axis(String? key, bool invert) {
    var v = pad.value(key);
    if (v.abs() < mapping.deadzone) return 0;
    // Rescale so output starts at 0 just outside the deadzone.
    v = (v - v.sign * mapping.deadzone) / (1 - mapping.deadzone);
    return (invert ? -v : v).clamp(-1.0, 1.0);
  }

  void _tick() {
    if (!ros.isConnected) return;

    if (mapping.output == TeleopOutput.joy) {
      // Raw Joy streams continuously; the robot-side node owns the deadman.
      ros.publish(_topic, _joyMsg());
      return;
    }

    final virtualActive = _virtualFwd != null;
    double fwd, left, side = 0;
    if (virtualActive) {
      fwd = _virtualFwd!;
      left = _virtualLeft ?? 0;
      deadmanHeld = true; // touching the on-screen stick is the deadman
    } else {
      fwd = _axis(mapping.linearAxis, mapping.invertLinear);
      left = _axis(mapping.angularAxis, mapping.invertAngular);
      side = _axis(mapping.strafeAxis, mapping.invertStrafe);
      deadmanHeld = !mapping.requireDeadman || pad.pressed(mapping.deadmanButton);
    }

    if (!deadmanHeld || (!virtualActive && !pad.connected)) {
      if (_wasMoving) _stop();
      return;
    }

    final turbo = pad.pressed(mapping.turboButton) ? mapping.turboFactor : 1.0;
    linear = fwd * mapping.maxLinear * turbo;
    strafe = side * mapping.maxLinear * turbo;
    angular = left * mapping.maxAngular * turbo;
    _publishTwist(linear, strafe, angular);
    _wasMoving = true;
    notifyListeners();
  }

  void _stop() {
    linear = angular = strafe = 0;
    if (_wasMoving && ros.isConnected && mapping.output != TeleopOutput.joy) {
      _publishTwist(0, 0, 0);
    }
    _wasMoving = false;
    deadmanHeld = false;
    notifyListeners();
  }

  void _publishTwist(double vx, double vy, double wz) {
    final twist = {
      'linear': {'x': vx, 'y': vy, 'z': 0.0},
      'angular': {'x': 0.0, 'y': 0.0, 'z': wz},
    };
    ros.publish(
        _topic,
        mapping.output == TeleopOutput.twistStamped
            ? {'header': _header(), 'twist': twist}
            : twist);
  }

  Map<String, dynamic> _header() {
    // Phone clock; sync it with the robot (NTP) if the robot checks stamps.
    final us = DateTime.now().microsecondsSinceEpoch;
    return {
      'stamp': {'sec': us ~/ 1000000, 'nanosec': (us % 1000000) * 1000},
      'frame_id': mapping.frameId,
    };
  }

  Map<String, dynamic> _joyMsg() => {
        'header': _header(),
        'axes': [for (final k in mapping.joyAxes) pad.value(k)],
        'buttons': [for (final k in mapping.joyButtons) pad.pressed(k) ? 1 : 0],
      };

  void _trackJoyKeys() {
    var changed = false;
    for (final k in pad.analogKeys) {
      if (!mapping.joyAxes.contains(k)) {
        mapping.joyAxes.add(k);
        changed = true;
      }
    }
    for (final k in pad.buttonKeys) {
      if (!mapping.joyButtons.contains(k)) {
        mapping.joyButtons.add(k);
        changed = true;
      }
    }
    if (changed) mapping.save();
    if (!pad.connected && _wasMoving && _virtualFwd == null) _stop();
  }

  @override
  void dispose() {
    pad.removeListener(_trackJoyKeys);
    _timer?.cancel();
    super.dispose();
  }
}
