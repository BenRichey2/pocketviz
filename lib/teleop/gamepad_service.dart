import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gamepads/gamepads.dart';

/// Tracks connected gamepads and the latest value of every control.
///
/// Key names are platform/controller specific (e.g. Android "AXIS_Y",
/// iOS "leftThumbstick y"-style names), so the app never hard-codes them:
/// the user maps controls once via the "press the control" calibration flow.
class GamepadService extends ChangeNotifier {
  GamepadService() {
    _events = Gamepads.events.listen(_onEvent);
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
    _refresh();
  }

  late final StreamSubscription<GamepadEvent> _events;
  late final Timer _poll;

  List<GamepadController> controllers = [];
  String? activeId; // gamepad whose input we use (first that sends input)

  final Map<String, double> values = {};
  final Set<String> analogKeys = {};
  final Set<String> buttonKeys = {};

  /// Raw events, used by the calibration UI.
  final _raw = StreamController<GamepadEvent>.broadcast();
  Stream<GamepadEvent> get rawEvents => _raw.stream;

  bool get connected => controllers.isNotEmpty;
  String get activeName =>
      controllers.where((c) => c.id == activeId).map((c) => c.name).firstOrNull ??
      (controllers.firstOrNull?.name ?? 'None');

  void _onEvent(GamepadEvent e) {
    activeId ??= e.gamepadId;
    if (e.gamepadId != activeId) return;
    values[e.key] = e.value;
    (e.type == KeyType.analog ? analogKeys : buttonKeys).add(e.key);
    _raw.add(e);
    notifyListeners();
  }

  Future<void> _refresh() async {
    try {
      final list = await Gamepads.list();
      final changed = list.length != controllers.length ||
          !list.every((c) => controllers.any((o) => o.id == c.id));
      controllers = list;
      if (activeId != null && !list.any((c) => c.id == activeId)) {
        // Active controller vanished: drop its state so teleop sees neutral.
        activeId = null;
        values.clear();
      }
      if (changed) notifyListeners();
    } catch (e) {
      debugPrint('gamepad list failed: $e');
    }
  }

  double value(String? key) => key == null ? 0 : (values[key] ?? 0);
  bool pressed(String? key) => key != null && (values[key] ?? 0) > 0.5;

  @override
  void dispose() {
    _events.cancel();
    _poll.cancel();
    _raw.close();
    super.dispose();
  }
}
