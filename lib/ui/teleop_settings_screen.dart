import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:gamepads/gamepads.dart';
import 'package:provider/provider.dart';

import '../teleop/gamepad_service.dart';
import '../teleop/teleop_controller.dart';
import '../teleop/teleop_mapping.dart';

class TeleopSettingsScreen extends StatefulWidget {
  const TeleopSettingsScreen({super.key});

  @override
  State<TeleopSettingsScreen> createState() => _TeleopSettingsScreenState();
}

class _TeleopSettingsScreenState extends State<TeleopSettingsScreen> {
  late TeleopMapping m = context.read<TeleopController>().mapping;

  void _changed() {
    setState(() {});
    m.save();
    context.read<TeleopController>().applyMapping(m);
  }

  @override
  Widget build(BuildContext context) {
    final pad = context.watch<GamepadService>();
    return Scaffold(
      appBar: AppBar(title: const Text('Teleop')),
      body: ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
        ListTile(
          leading: Icon(Icons.sports_esports,
              color: pad.connected ? Colors.greenAccent : null),
          title: Text(pad.connected ? pad.activeName : 'No gamepad connected'),
          subtitle: const Text('Pair the controller in the system Bluetooth settings. '
              'PS: hold PS + Create/Share. Xbox: hold the pair button.'),
        ),
        const _Header('Controls'),
        _MapTile('Forward / back', 'Push the stick FORWARD', m.linearAxis, analog: true,
            onCaptured: (k, sign) {
          m.linearAxis = k;
          m.invertLinear = sign < 0;
          _changed();
        }),
        _MapTile('Turn', 'Push the stick LEFT', m.angularAxis, analog: true,
            onCaptured: (k, sign) {
          m.angularAxis = k;
          m.invertAngular = sign < 0;
          _changed();
        }),
        _MapTile('Strafe (holonomic, optional)', 'Push the stick LEFT', m.strafeAxis,
            analog: true, onClear: () {
          m.strafeAxis = null;
          _changed();
        }, onCaptured: (k, sign) {
          m.strafeAxis = k;
          m.invertStrafe = sign < 0;
          _changed();
        }),
        _MapTile('Deadman button', 'Press the button to hold while driving (e.g. L1 / LB)',
            m.deadmanButton, analog: false, onCaptured: (k, _) {
          m.deadmanButton = k;
          _changed();
        }),
        _MapTile('Turbo button (optional)', 'Press the turbo button (e.g. R1 / RB)',
            m.turboButton, analog: false, onClear: () {
          m.turboButton = null;
          _changed();
        }, onCaptured: (k, _) {
          m.turboButton = k;
          _changed();
        }),
        SwitchListTile(
          title: const Text('Require deadman'),
          subtitle: const Text('Strongly recommended'),
          value: m.requireDeadman,
          onChanged: (v) {
            m.requireDeadman = v;
            _changed();
          },
        ),
        const _Header('Speed'),
        _SliderTile('Max linear', m.maxLinear, 0.05, 3, 'm/s', (v) {
          m.maxLinear = v;
          _changed();
        }),
        _SliderTile('Max angular', m.maxAngular, 0.1, 4, 'rad/s', (v) {
          m.maxAngular = v;
          _changed();
        }),
        _SliderTile('Turbo factor', m.turboFactor, 1, 4, '×', (v) {
          m.turboFactor = v;
          _changed();
        }),
        _SliderTile('Deadzone', m.deadzone, 0, 0.4, '', (v) {
          m.deadzone = v;
          _changed();
        }),
        const _Header('Output'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: SegmentedButton<TeleopOutput>(
            segments: const [
              ButtonSegment(value: TeleopOutput.twist, label: Text('Twist')),
              ButtonSegment(value: TeleopOutput.twistStamped, label: Text('TwistStamped')),
              ButtonSegment(value: TeleopOutput.joy, label: Text('Joy')),
            ],
            selected: {m.output},
            onSelectionChanged: (s) {
              m.output = s.first;
              _changed();
            },
          ),
        ),
        if (m.output == TeleopOutput.joy)
          _TextTile('Joy topic', m.joyTopic, (v) {
            m.joyTopic = v;
            _changed();
          })
        else
          _TextTile('Twist topic', m.twistTopic, (v) {
            m.twistTopic = v;
            _changed();
          }),
        if (m.output != TeleopOutput.twist)
          _TextTile('header.frame_id', m.frameId, (v) {
            m.frameId = v;
            _changed();
          }),
        if (m.output == TeleopOutput.joy)
          ListTile(
            title: const Text('Joy index order'),
            subtitle: Text('axes: ${m.joyAxes.join(", ")}\nbuttons: ${m.joyButtons.join(", ")}'),
            trailing: TextButton(
              onPressed: () {
                m.joyAxes.clear();
                m.joyButtons.clear();
                _changed();
              },
              child: const Text('Reset'),
            ),
          ),
        const _Header('Live input'),
        for (final e in (pad.values.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
          ListTile(
            dense: true,
            title: Text(e.key),
            trailing: Text(e.value.toStringAsFixed(2)),
          ),
      ]),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(text,
            style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold)),
      );
}

/// Row showing the mapped key with a "Set" button that captures the next input.
class _MapTile extends StatelessWidget {
  const _MapTile(this.label, this.prompt, this.current,
      {required this.analog, required this.onCaptured, this.onClear});
  final String label, prompt;
  final String? current;
  final bool analog;
  final void Function(String key, double sign) onCaptured;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(label),
      subtitle: Text(current ?? 'Not set'),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (onClear != null && current != null)
          IconButton(icon: const Icon(Icons.clear), onPressed: onClear),
        OutlinedButton(
          onPressed: () async {
            final r = await showDialog<(String, double)>(
              context: context,
              builder: (_) => _CaptureDialog(prompt: prompt, analog: analog),
            );
            if (r != null) onCaptured(r.$1, r.$2);
          },
          child: const Text('Set'),
        ),
      ]),
    );
  }
}

class _CaptureDialog extends StatefulWidget {
  const _CaptureDialog({required this.prompt, required this.analog});
  final String prompt;
  final bool analog;

  @override
  State<_CaptureDialog> createState() => _CaptureDialogState();
}

class _CaptureDialogState extends State<_CaptureDialog> {
  StreamSubscription<GamepadEvent>? _sub;
  final Map<String, double> _baseline = {};

  @override
  void initState() {
    super.initState();
    final pad = context.read<GamepadService>();
    _baseline.addAll(pad.values);
    _sub = pad.rawEvents.listen((e) {
      if (widget.analog) {
        if (e.type != KeyType.analog) return;
        final base = _baseline[e.key] ?? 0;
        if ((e.value - base).abs() > 0.6) _done(e.key, e.value - base);
      } else {
        // Some platforms report triggers/buttons as analog 0..1; accept both.
        final base = _baseline[e.key] ?? 0;
        if (e.value > 0.5 && base < 0.5) _done(e.key, 1);
      }
    });
  }

  void _done(String key, double sign) {
    _sub?.cancel();
    _sub = null;
    if (mounted) Navigator.pop(context, (key, sign.sign));
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Waiting for input…'),
        content: Text(widget.prompt),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ],
      );
}

class _SliderTile extends StatelessWidget {
  const _SliderTile(this.label, this.value, this.min, this.max, this.unit, this.onChanged);
  final String label, unit;
  final double value, min, max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => ListTile(
        title: Text('$label: ${value.toStringAsFixed(2)} $unit'),
        subtitle: Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          onChanged: onChanged,
        ),
      );
}

class _TextTile extends StatelessWidget {
  const _TextTile(this.label, this.value, this.onSubmitted);
  final String label, value;
  final ValueChanged<String> onSubmitted;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: TextFormField(
          key: ValueKey('$label:$value'),
          initialValue: value,
          autocorrect: false,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
          onFieldSubmitted: onSubmitted,
        ),
      );
}
