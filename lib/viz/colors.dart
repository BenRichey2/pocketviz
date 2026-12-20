import 'dart:ui';

/// Rainbow colour map with [n] buckets (blue -> red), like RViz's "Rainbow".
List<Color> rainbow(int n) => [
      for (var i = 0; i < n; i++) _hsv(240.0 * (1 - i / (n - 1))),
    ];

Color _hsv(double hue) {
  final h = hue / 60;
  final x = 1 - ((h % 2) - 1).abs();
  final (r, g, b) = switch (h.floor()) {
    0 => (1.0, x, 0.0),
    1 => (x, 1.0, 0.0),
    2 => (0.0, 1.0, x),
    3 => (0.0, x, 1.0),
    4 => (x, 0.0, 1.0),
    _ => (1.0, 0.0, x),
  };
  return Color.fromARGB(255, (r * 255).round(), (g * 255).round(), (b * 255).round());
}
