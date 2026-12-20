// Feeds real rosbridge messages from the Docker demo robot through the app's
// decoders, TF buffer and displays. Skipped unless DEMO_DUMP is set:
//
//   docker compose exec demo-robot python3 /demo/check_rosbridge.py --dump=/tmp/dump
//   docker compose cp demo-robot:/tmp/dump ./build/demo_dump
//   DEMO_DUMP=build/demo_dump flutter test test/demo_robot_data_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:pocketviz/ros/messages.dart';
import 'package:pocketviz/ros/rosbridge_client.dart';
import 'package:pocketviz/ros/tf_buffer.dart';
import 'package:pocketviz/viz/camera.dart';
import 'package:pocketviz/viz/display.dart';
import 'package:pocketviz/viz/displays/basic_displays.dart';
import 'package:pocketviz/viz/displays/image_display.dart';
import 'package:pocketviz/viz/displays/map_display.dart';
import 'package:pocketviz/viz/displays/marker_display.dart';
import 'package:pocketviz/viz/projector.dart';

void main() {
  final dir = Platform.environment['DEMO_DUMP'];

  Map<String, dynamic> load(String name) {
    final raw = jsonDecode(File('$dir/$name.json').readAsStringSync()) as Map<String, dynamic>;
    return raw['msg'] as Map<String, dynamic>;
  }

  testWidgets('demo robot data decodes and paints', (tester) async {
    final tf = TfBuffer()
      ..addAll(parseTfMessage(load('tf_static'), isStatic: true))
      ..addAll(parseTfMessage(load('tf')));
    for (final frame in ['odom', 'base_link', 'laser', 'lidar_link', 'camera_link']) {
      expect(tf.lookup('map', frame), isNotNull, reason: 'map -> $frame');
    }

    final scan = LaserScan.fromJson(load('scan'));
    expect(scan.frameId, 'laser');
    expect(scan.points.length ~/ 3, inInclusiveRange(100, 359)); // some beams are null

    final cloud = PointCloud.fromJson(load('points'));
    expect(cloud.frameId, 'lidar_link');
    expect(cloud.xyz.length ~/ 3, greaterThan(1000));
    expect(cloud.scalar, isNotNull);
    expect(cloud.xyz.every((v) => v.isFinite), isTrue);

    final grid = OccupancyGrid.fromJson(load('map'));
    expect([grid.width, grid.height, grid.resolution], [200, 200, closeTo(0.1, 1e-6)]);
    expect(grid.data.toSet(), containsAll(<int>[-1, 0, 100]));

    expect(PathMsg.fromJson(load('plan')).poses, isNotEmpty);
    expect(OdometryMsg.fromJson(load('odom')).frameId, 'odom');
    final markers = [
      for (final m in load('visualization_marker_array')['markers'] as List)
        MarkerMsg.fromJson((m as Map).cast<String, dynamic>())
    ];
    expect(markers.map((m) => m.type).toSet(), containsAll(List.generate(10, (i) => i)));

    // Every display: ingest a real message, then paint without errors.
    final viz = VizContext(RosbridgeClient(), tf);
    final displays = <Display, String?>{
      GridDisplay(viz): null,
      TfDisplay(viz): null,
      LaserScanDisplay(viz): 'scan',
      PointCloud2Display(viz): 'points',
      MapDisplay(viz): 'map',
      PathDisplay(viz): 'plan',
      OdometryDisplay(viz): 'odom',
      MarkerDisplay(viz, isArray: false): 'visualization_marker',
      MarkerDisplay(viz): 'visualization_marker_array',
      ImageDisplay(viz): 'camera_image_raw',
      ImageDisplay(viz, compressed: true): 'camera_image_raw_compressed',
      ImageDisplay(viz, topic: '/camera/depth/image_raw'): 'camera_depth_image_raw',
    };
    // The map texture and camera images decode asynchronously, so feed the
    // messages in real time (not testWidgets' fake clock) and give them a moment.
    await tester.runAsync(() async {
      for (final MapEntry(key: d, value: topic) in displays.entries) {
        if (topic != null) d.onMessage(load(topic));
      }
      await Future<void>.delayed(const Duration(milliseconds: 1500));
    });
    for (final d in displays.keys.whereType<ImageDisplay>()) {
      expect(d.status, isNull, reason: '${d.topic}: ${d.status}');
      expect([d.image?.width, d.image?.height], [320, 240], reason: d.topic);
    }

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final projector = Projector(OrbitCamera(), const ui.Size(800, 600));
    for (final d in displays.keys) {
      d.paint(canvas, projector);
      expect(d.status, isNull, reason: '${d.kind}: ${d.status}');
    }
    recorder.endRecording().dispose();
  }, skip: dir == null); // needs DEMO_DUMP (see top of file)
}
