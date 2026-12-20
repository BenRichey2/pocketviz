import 'display.dart';
import 'displays/basic_displays.dart';
import 'displays/image_display.dart';
import 'displays/map_display.dart';
import 'displays/marker_display.dart';

class DisplayType {
  const DisplayType(this.kind, this.rosTypes, this.create);
  final String kind;

  /// Message types this display accepts (both `pkg/msg/T` and `pkg/T` forms match).
  final List<String> rosTypes;
  final Display Function(VizContext ctx, String topic) create;

  bool accepts(String rosType) {
    final norm = rosType.replaceFirst('/msg/', '/');
    return rosTypes.any((t) => t.replaceFirst('/msg/', '/') == norm);
  }
}

final displayTypes = <DisplayType>[
  DisplayType('Grid', const [], (c, _) => GridDisplay(c)),
  DisplayType('TF', const [], (c, _) => TfDisplay(c)),
  DisplayType('LaserScan', const ['sensor_msgs/msg/LaserScan'],
      (c, t) => LaserScanDisplay(c, topic: t)),
  DisplayType('PointCloud2', const ['sensor_msgs/msg/PointCloud2'],
      (c, t) => PointCloud2Display(c, topic: t)),
  DisplayType('Map', const ['nav_msgs/msg/OccupancyGrid'], (c, t) => MapDisplay(c, topic: t)),
  DisplayType('Path', const ['nav_msgs/msg/Path'], (c, t) => PathDisplay(c, topic: t)),
  DisplayType('Odometry', const ['nav_msgs/msg/Odometry'],
      (c, t) => OdometryDisplay(c, topic: t)),
  DisplayType('Marker', const ['visualization_msgs/msg/Marker'],
      (c, t) => MarkerDisplay(c, topic: t, isArray: false)),
  DisplayType('MarkerArray', const ['visualization_msgs/msg/MarkerArray'],
      (c, t) => MarkerDisplay(c, topic: t, isArray: true)),
  DisplayType('Image', const ['sensor_msgs/msg/Image'],
      (c, t) => ImageDisplay(c, topic: t.isEmpty ? null : t)),
  DisplayType('CompressedImage', const ['sensor_msgs/msg/CompressedImage'],
      (c, t) => ImageDisplay(c, topic: t.isEmpty ? null : t, compressed: true)),
];

DisplayType? displayTypeFor(String rosType) {
  for (final d in displayTypes) {
    if (d.accepts(rosType)) return d;
  }
  return null;
}
