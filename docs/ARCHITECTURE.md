# PocketViz — Architecture

A Flutter app (Android, iOS, iPadOS) that gives you an RViz2-style 3D view of a
ROS 2 robot and lets you drive it with a Bluetooth gamepad (PlayStation, Xbox,
or any controller the OS supports as a game controller).

## Decisions

| Area | Choice | Why |
|---|---|---|
| Visualization | Native re-implementation of the core RViz displays | Real RViz2 (Qt + OGRE) can't run on iOS. A native viewer works with touch and needs nothing extra on the robot. |
| ROS link | rosbridge v2 protocol over WebSocket | No DDS on the phone. Robot runs `rosbridge_server` + `rosapi`. |
| Framework | Flutter | One codebase for phone and tablet. Rendering goes through `CustomPainter` today and can move to `flutter_gpu` later. |
| Gamepad | `gamepads` plugin (GameController on iOS, InputDevice on Android) | One event stream on both platforms. Controls are mapped by a "press the control you want" step because key names differ by OS and controller. |
| Teleop output | Configurable: `geometry_msgs/Twist`, `TwistStamped`, or `sensor_msgs/Joy` | Matches `teleop_twist_joy` conventions, or hands raw input to the robot. |

## Robot-side setup

```bash
sudo apt install ros-$ROS_DISTRO-rosbridge-suite
ros2 launch rosbridge_server rosbridge_websocket_launch.xml   # ws://<robot>:9090, also starts rosapi
```

The phone must be able to reach the robot's port 9090 (same Wi-Fi, a hotspot,
or Tailscale/VPN).

## Layers

```
lib/
  ros/        rosbridge client, message decoders, TF buffer        (pure Dart, unit-testable)
  viz/        orbit camera, projector, display plugins, viewport   (Flutter CustomPainter)
  teleop/     gamepad input, control mapping, teleop publisher
  ui/         connect screen, viewer screen, display panel, teleop settings, virtual joystick
  app_state.dart   ties it together with ChangeNotifier (provider)
```

### ros/
* `RosbridgeClient`: connects, reconnects with backoff, and re-sends
  subscriptions and advertisements after a reconnect. It keeps one WebSocket
  subscription per topic and passes each message to every listener on that
  topic. It also does service calls (`/rosapi/topics` is used for the topic
  picker).
* `messages.dart`: typed decoders for the rosbridge JSON shapes: Transform,
  LaserScan, OccupancyGrid, Path, Odometry, PointCloud2 (rosbridge sends the
  `uint8[]` fields base64-encoded) and Marker.
* `TfBuffer`: holds `/tf` and `/tf_static` and looks up the latest transform
  between any two connected frames. It does not interpolate by time yet, so
  sensor data drawn while the robot turns or drives fast can sit slightly off
  (see roadmap item 2).

### viz/
* `OrbitCamera`: yaw, pitch and distance around a focal point. Z is up, as in
  ROS. Gestures: one finger orbits, two fingers pan and pinch to zoom.
* `Projector`: builds view × projection × viewport matrices. It projects
  world points to the screen and gives a 4×4 canvas transform for drawing
  images flat in 3D (the map).
* `Display` (abstract): owns its topic subscription and draws itself into the
  fixed frame through the TF buffer. Current displays:
  Grid, TF, LaserScan, PointCloud2, Map (OccupancyGrid), Path, Odometry
  (pose arrow), Marker / MarkerArray (basic shapes).
* `ImageDisplay` handles `Image` and `CompressedImage`. As in RViz, images
  appear in their own panel (`ui/image_panels.dart`), as tiles over the 3D
  view. Compressed frames are decoded with Flutter's image codec. Raw frames
  are converted to RGBA by `ros/image_messages.dart`: colour encodings are
  copied, and depth (16UC1, 32FC1) is stretched between its min and max like
  RViz. If a frame is still decoding when the next one arrives, the new one
  is dropped. rosbridge sends at most 10 fps.
* Point clouds are drawn in color buckets with `drawRawPoints`, which handles
  about 50–100k points per frame on current phones. Larger clouds should
  throttle on the robot side or wait for the GPU renderer (see roadmap).

### teleop/
* `GamepadService` keeps the latest value of every key from `Gamepads.events`
  and checks for connects and disconnects every second.
* `TeleopMapping` stores the linear axis, angular axis, optional strafe axis,
  deadman button, turbo button, inversion, scales, deadzone and the Joy
  ordering. It is saved with `shared_preferences`.
* `TeleopController` publishes at 20 Hz while the deadman button is held.
  It sends one zero command when the deadman is released, the gamepad
  disconnects, rosbridge drops or the app goes to the background.

## Safety

* A deadman button is required by default.
* Zero commands are sent on release, disconnect and when the app is
  backgrounded.
* rosbridge does not guarantee delivery. The robot should have its own
  `cmd_vel` timeout (for example `twist_mux` or a watchdog) and should not
  rely on the phone alone.

## Known platform caveats

* **iOS builds need a Mac with Xcode.** Android builds work from this Windows
  machine.
* Android sends some gamepad buttons (B / Circle) as BACK if the app doesn't
  handle them. The viewer screen blocks back navigation while teleop is
  enabled.
* iOS needs `NSLocalNetworkUsageDescription` in `Info.plist` to reach robots
  on the LAN. Android needs the `INTERNET` permission, and `usesCleartextTraffic`
  for `ws://` without TLS.
* PS5 DualSense and Xbox Series controllers pair as standard game controllers
  on iOS 14.5+ and Android 10+.

## Roadmap

1. **MVP (this scaffold):** connect, topic picker, Grid/TF/LaserScan/Map/Path/
   Odometry/PointCloud2/Markers, Image/CompressedImage panels, gamepad +
   on-screen joystick teleop.
2. Time-based TF lookup, as RViz2 and tf2 do. Keep a few seconds of
   timestamped transforms per frame (static transforms stay timeless). Look
   up at each message's `header.stamp`, blending translation linearly and
   rotation with slerp, and fall back to the latest transform outside the
   stored history. Today scans and clouds swing sideways during turns: at
   1 rad/s with 100 ms of delay, a wall 5 m away is drawn about 0.5 m off.
3. Robot model: fetch `/robot_description`, parse URDF, draw boxes, cylinders
   and spheres, then add mesh loading (STL/DAE through a URL or a file
   service).
4. GPU renderer (`flutter_gpu` / `flutter_scene`) for dense clouds and meshes.
5. Interactive tools: 2D Pose Estimate and 2D Goal Pose (Nav2), publish point.
6. Saved robot profiles and display configs. Import `.rviz` YAML files.
7. Optional binary transport: CBOR in rosbridge, or `foxglove_bridge`.
