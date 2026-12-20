import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

enum TeleopOutput { twist, twistStamped, joy }

/// User-configurable controller mapping and output settings (per robot later).
class TeleopMapping {
  String? linearAxis, angularAxis, strafeAxis, deadmanButton, turboButton;
  bool invertLinear = false, invertAngular = false, invertStrafe = false;

  double maxLinear = 0.5; // m/s
  double maxAngular = 1.0; // rad/s
  double turboFactor = 2.0;
  double deadzone = 0.1;
  bool requireDeadman = true;
  double rateHz = 20;

  TeleopOutput output = TeleopOutput.twist;
  String twistTopic = '/cmd_vel';
  String joyTopic = '/joy';
  String frameId = 'base_link';

  /// sensor_msgs/Joy index order. Filled automatically as keys are seen.
  List<String> joyAxes = [];
  List<String> joyButtons = [];

  bool get isMapped => linearAxis != null && angularAxis != null;

  Map<String, dynamic> toJson() => {
        'linearAxis': linearAxis,
        'angularAxis': angularAxis,
        'strafeAxis': strafeAxis,
        'deadmanButton': deadmanButton,
        'turboButton': turboButton,
        'invertLinear': invertLinear,
        'invertAngular': invertAngular,
        'invertStrafe': invertStrafe,
        'maxLinear': maxLinear,
        'maxAngular': maxAngular,
        'turboFactor': turboFactor,
        'deadzone': deadzone,
        'requireDeadman': requireDeadman,
        'rateHz': rateHz,
        'output': output.name,
        'twistTopic': twistTopic,
        'joyTopic': joyTopic,
        'frameId': frameId,
        'joyAxes': joyAxes,
        'joyButtons': joyButtons,
      };

  static TeleopMapping fromJson(Map<String, dynamic> j) {
    final m = TeleopMapping();
    T v<T>(String k, T d) => j[k] is T ? j[k] as T : d;
    double n(String k, double d) => (j[k] as num?)?.toDouble() ?? d;
    m
      ..linearAxis = j['linearAxis'] as String?
      ..angularAxis = j['angularAxis'] as String?
      ..strafeAxis = j['strafeAxis'] as String?
      ..deadmanButton = j['deadmanButton'] as String?
      ..turboButton = j['turboButton'] as String?
      ..invertLinear = v('invertLinear', false)
      ..invertAngular = v('invertAngular', false)
      ..invertStrafe = v('invertStrafe', false)
      ..maxLinear = n('maxLinear', 0.5)
      ..maxAngular = n('maxAngular', 1.0)
      ..turboFactor = n('turboFactor', 2.0)
      ..deadzone = n('deadzone', 0.1)
      ..requireDeadman = v('requireDeadman', true)
      ..rateHz = n('rateHz', 20)
      ..output = TeleopOutput.values
          .firstWhere((o) => o.name == j['output'], orElse: () => TeleopOutput.twist)
      ..twistTopic = v('twistTopic', '/cmd_vel')
      ..joyTopic = v('joyTopic', '/joy')
      ..frameId = v('frameId', 'base_link')
      ..joyAxes = ((j['joyAxes'] as List?) ?? []).cast<String>()
      ..joyButtons = ((j['joyButtons'] as List?) ?? []).cast<String>();
    return m;
  }

  static const _prefsKey = 'teleop_mapping_v1';

  static Future<TeleopMapping> load() async {
    final prefs = await SharedPreferences.getInstance();
    final s = prefs.getString(_prefsKey);
    if (s == null) return TeleopMapping();
    try {
      return fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return TeleopMapping();
    }
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(toJson()));
  }
}
