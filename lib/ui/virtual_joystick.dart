import 'package:material_ui/material_ui.dart';

/// On-screen thumbstick. Reports (forward, left) in -1..1 while touched and
/// null when released. Fallback for when no Bluetooth gamepad is paired.
class VirtualJoystick extends StatefulWidget {
  const VirtualJoystick({super.key, required this.onChanged, this.size = 150});
  final void Function(double? forward, double? left) onChanged;
  final double size;

  @override
  State<VirtualJoystick> createState() => _VirtualJoystickState();
}

class _VirtualJoystickState extends State<VirtualJoystick> {
  Offset _knob = Offset.zero; // -1..1 in widget space, y down

  void _update(Offset local) {
    final r = widget.size / 2;
    var v = (local - Offset(r, r)) / r;
    if (v.distance > 1) v = v / v.distance;
    setState(() => _knob = v);
    widget.onChanged(-v.dy, -v.dx);
  }

  void _release() {
    setState(() => _knob = Offset.zero);
    widget.onChanged(null, null);
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.size / 2;
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onPanStart: (d) => _update(d.localPosition),
      onPanUpdate: (d) => _update(d.localPosition),
      onPanEnd: (_) => _release(),
      onPanCancel: _release,
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black38,
          border: Border.all(color: scheme.primary.withValues(alpha: 0.6), width: 2),
        ),
        child: Stack(children: [
          Positioned(
            left: r + _knob.dx * r * 0.7 - 28,
            top: r + _knob.dy * r * 0.7 - 28,
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.primary),
            ),
          ),
        ]),
      ),
    );
  }
}
