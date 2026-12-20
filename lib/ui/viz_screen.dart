import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../ros/rosbridge_client.dart';
import '../teleop/gamepad_service.dart';
import '../teleop/teleop_controller.dart';
import '../viz/displays/image_display.dart';
import '../viz/viewport.dart';
import 'displays_panel.dart';
import 'image_panels.dart';
import 'teleop_settings_screen.dart';
import 'virtual_joystick.dart';

class VizScreen extends StatefulWidget {
  const VizScreen({super.key});

  @override
  State<VizScreen> createState() => _VizScreenState();
}

class _VizScreenState extends State<VizScreen> {
  bool _showJoystick = false;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final teleop = context.watch<TeleopController>();
    final wide = MediaQuery.sizeOf(context).width >= 900; // iPad / tablets

    final viewport = Stack(children: [
      Positioned.fill(
        child: VizViewport(ctx: app.viz, displays: app.displays, camera: app.camera),
      ),
      Positioned.fill(
        child: ImagePanels(
          ctx: app.viz,
          displays: app.displays.whereType<ImageDisplay>().toList(),
        ),
      ),
      const Positioned(left: 12, top: 12, child: _ConnectionChip()),
      Positioned(right: 12, bottom: 12, child: _TeleopHud(teleop: teleop)),
      if (_showJoystick && teleop.enabled)
        Positioned(
          left: 24,
          bottom: 24,
          child: VirtualJoystick(onChanged: teleop.setVirtual),
        ),
    ]);

    return PopScope(
      // Android maps gamepad B/Circle to BACK; don't leave while driving.
      canPop: !teleop.enabled,
      child: Scaffold(
        appBar: AppBar(
          title: _FixedFrameButton(app: app),
          actions: [
            IconButton(
              tooltip: 'On-screen joystick',
              isSelected: _showJoystick,
              icon: const Icon(Icons.gamepad_outlined),
              onPressed: () => setState(() => _showJoystick = !_showJoystick),
            ),
            IconButton(
              tooltip: 'Teleop settings',
              icon: const Icon(Icons.tune),
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const TeleopSettingsScreen())),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: FilterChip(
                avatar: Icon(teleop.enabled ? Icons.directions_car : Icons.block, size: 18),
                label: const Text('Teleop'),
                selected: teleop.enabled,
                onSelected: (v) {
                  if (v && !teleop.mapping.isMapped && !_showJoystick) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Map your controller in Teleop settings, '
                            'or turn on the on-screen joystick.')));
                  }
                  teleop.setEnabled(v);
                },
              ),
            ),
            if (!wide)
              Builder(
                builder: (c) => IconButton(
                  tooltip: 'Displays',
                  icon: const Icon(Icons.layers),
                  onPressed: () => Scaffold.of(c).openEndDrawer(),
                ),
              ),
          ],
        ),
        endDrawer: wide ? null : const Drawer(width: 360, child: DisplaysPanel()),
        body: wide
            ? Row(children: [
                Expanded(child: viewport),
                const VerticalDivider(width: 1),
                const SizedBox(width: 340, child: DisplaysPanel()),
              ])
            : viewport,
      ),
    );
  }
}

class _FixedFrameButton extends StatelessWidget {
  const _FixedFrameButton({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final frames = app.tf.frames.toList()..sort();
    final current = app.viz.fixedFrame;
    return PopupMenuButton<String>(
      tooltip: 'Fixed frame',
      onSelected: app.setFixedFrame,
      itemBuilder: (_) => [
        if (frames.isEmpty) const PopupMenuItem(enabled: false, child: Text('No TF frames yet')),
        for (final f in frames) CheckedPopupMenuItem(value: f, checked: f == current, child: Text(f)),
      ],
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.public, size: 20),
        const SizedBox(width: 8),
        Text(current),
        const Icon(Icons.arrow_drop_down),
      ]),
    );
  }
}

class _ConnectionChip extends StatelessWidget {
  const _ConnectionChip();

  @override
  Widget build(BuildContext context) {
    final ros = context.watch<RosbridgeClient>();
    final (color, label) = switch (ros.state) {
      RosConnectionState.connected => (Colors.greenAccent, 'Connected'),
      RosConnectionState.connecting => (Colors.amberAccent, 'Connecting…'),
      RosConnectionState.disconnected => (Colors.redAccent, 'Disconnected'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(16)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.circle, size: 10, color: color),
        const SizedBox(width: 6),
        Text('$label  ${ros.uri?.authority ?? ''}', style: const TextStyle(fontSize: 12)),
      ]),
    );
  }
}

class _TeleopHud extends StatelessWidget {
  const _TeleopHud({required this.teleop});
  final TeleopController teleop;

  @override
  Widget build(BuildContext context) {
    final pad = context.watch<GamepadService>();
    const style = TextStyle(fontSize: 12, fontFeatures: [FontFeature.tabularFigures()]);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.sports_esports,
              size: 16, color: pad.connected ? Colors.greenAccent : Colors.white38),
          const SizedBox(width: 6),
          Text(pad.connected ? pad.activeName : 'No gamepad', style: style),
        ]),
        if (teleop.enabled) ...[
          const SizedBox(height: 4),
          Text(teleop.deadmanHeld ? 'DEADMAN HELD' : 'deadman released',
              style: style.copyWith(
                  color: teleop.deadmanHeld ? Colors.greenAccent : Colors.white54,
                  fontWeight: FontWeight.bold)),
          Text('v ${teleop.linear.toStringAsFixed(2)} m/s   '
              'ω ${teleop.angular.toStringAsFixed(2)} rad/s', style: style),
        ],
      ]),
    );
  }
}
