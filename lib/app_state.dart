import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ros/messages.dart';
import 'ros/rosbridge_client.dart';
import 'ros/tf_buffer.dart';
import 'teleop/gamepad_service.dart';
import 'teleop/teleop_controller.dart';
import 'teleop/teleop_mapping.dart';
import 'viz/camera.dart';
import 'viz/display.dart';
import 'viz/display_registry.dart';
import 'viz/displays/basic_displays.dart';
import 'viz/displays/map_display.dart';

/// Root application state: connection, TF, displays, teleop.
class AppState extends ChangeNotifier with WidgetsBindingObserver {
  AppState._(this.ros, this.tf, this.viz, this.pad, this.teleop);

  final RosbridgeClient ros;
  final TfBuffer tf;
  final VizContext viz;
  final GamepadService pad;
  final TeleopController teleop;
  final OrbitCamera camera = OrbitCamera();
  final List<Display> displays = [];

  String url = 'ws://192.168.1.10:9090';
  List<String> recentUrls = [];

  static Future<AppState> create() async {
    final ros = RosbridgeClient();
    final tf = TfBuffer();
    final viz = VizContext(ros, tf);
    final pad = GamepadService();
    final mapping = await TeleopMapping.load();
    final s = AppState._(ros, tf, viz, pad, TeleopController(ros, pad, mapping));
    await s._init();
    return s;
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    url = prefs.getString('url') ?? url;
    recentUrls = prefs.getStringList('recentUrls') ?? [];
    viz.fixedFrame = prefs.getString('fixedFrame') ?? 'map';

    // TF feeds the shared buffer regardless of which displays exist.
    ros.subscribe('/tf', 'tf2_msgs/msg/TFMessage', (m) {
      tf.addAll(parseTfMessage(m));
      viz.requestRepaint();
    }, throttleMs: 33);
    ros.subscribe('/tf_static', 'tf2_msgs/msg/TFMessage', (m) {
      tf.addAll(parseTfMessage(m, isStatic: true));
      viz.requestRepaint();
    });

    for (final d in [
      GridDisplay(viz),
      TfDisplay(viz),
      LaserScanDisplay(viz),
      MapDisplay(viz),
    ]) {
      addDisplay(d);
    }

    ros.addListener(_onRosChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  void _onRosChanged() {
    if (!ros.isConnected) teleop.emergencyStop();
    notifyListeners();
  }

  Future<void> connect(String newUrl) async {
    url = newUrl.trim();
    recentUrls = [url, ...recentUrls.where((u) => u != url)].take(5).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('url', url);
    await prefs.setStringList('recentUrls', recentUrls);
    tf.clear();
    await ros.connect(Uri.parse(url));
  }

  void disconnect() {
    teleop.emergencyStop();
    ros.disconnect();
  }

  Future<void> setFixedFrame(String f) async {
    viz.fixedFrame = f;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('fixedFrame', f);
  }

  void addDisplay(Display d) {
    displays.add(d);
    d.start();
    notifyListeners();
  }

  void addDisplayFor(DisplayType type, String topic) => addDisplay(type.create(viz, topic));

  void removeDisplay(Display d) {
    d.stop();
    displays.remove(d);
    viz.requestRepaint();
    notifyListeners();
  }

  void setDisplayEnabled(Display d, bool on) {
    d.enabled = on;
    if (on) {
      d.start();
    } else {
      d.stop();
    }
    viz.requestRepaint();
    notifyListeners();
  }

  void setDisplayTopic(Display d, String topic) {
    d.topic = topic;
    d.start();
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Never keep driving when the user leaves the app.
    if (state != AppLifecycleState.resumed) teleop.emergencyStop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final d in displays) {
      d.stop();
    }
    teleop.dispose();
    pad.dispose();
    ros.dispose();
    super.dispose();
  }
}
