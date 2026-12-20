# PocketViz

An RViz2-style ROS 2 visualizer for Android, iOS and iPadOS, with Bluetooth
gamepad teleop (PlayStation, Xbox and other standard controllers).

Design notes and roadmap: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Features (MVP)

- Connect to a robot over **rosbridge** (`ws://robot:9090`). Reconnects on its own.
- 3D viewport: one finger orbits, two fingers pan and pinch to zoom,
  double-tap gives a top-down view.
- Displays: Grid, TF, LaserScan, PointCloud2, Map (OccupancyGrid), Path,
  Odometry, Marker, MarkerArray.
- Fixed-frame picker and a topic picker (through `rosapi`).
- Teleop from a Bluetooth gamepad or an on-screen joystick:
  - Output can be `geometry_msgs/Twist`, `TwistStamped` or `sensor_msgs/Joy`
  - Deadman button, turbo button, speed limits, deadzone
  - Controls are mapped by pressing them, so any controller works
  - Sends a stop command on deadman release, disconnect, and when the app is
    backgrounded
- Tablet layout on iPad: the displays panel stays open next to the viewport.

## Robot side

```bash
sudo apt install ros-$ROS_DISTRO-rosbridge-suite
ros2 launch rosbridge_server rosbridge_websocket_launch.xml
```

If you publish `Joy`, run a mapper on the robot, for example
`ros2 launch teleop_twist_joy teleop-launch.py joy_vel:=cmd_vel` (skip its
`joy_node`). Keep a `cmd_vel` timeout or watchdog on the robot.

## Building

Requires the [Flutter SDK](https://docs.flutter.dev/get-started/install)
(3.22 or newer). You can build iOS and iPadOS only on a Mac with Xcode.

```bash
# 1. Generate the native Android/iOS projects (keeps lib/ and pubspec.yaml)
flutter create --org com.example --project-name pocketviz --platforms=android,ios .

# 2. Add network permissions (Android INTERNET + cleartext ws://, iOS local network)
python scripts/setup_platforms.py

# 3. Fetch packages and run tests
flutter pub get
flutter test

# 4. Run on a connected device
flutter run
```

### Windows build notes

- Gradle needs JDK 17 or newer. Java 26 is too new and Android Studio's
  bundled JDK 11 is too old, so point Flutter at JDK 21:
  `flutter config --jdk-dir "C:\Program Files\Java\jdk-21"`
- Keep the project at a short path such as `C:\src\pocketviz`. Deep paths hit
  Windows' 260-character limit during the shader compile step. If you can't
  move it, map a drive with `subst P: <project dir>` and build from `P:\`.
- `android/gradle.properties` sets `kotlin.incremental=false`. This avoids a
  Kotlin cache failure when the project and the pub cache are on different
  drives.

## Pairing a controller

Pair the controller in the phone's Bluetooth settings first:

- **DualSense / DualShock 4:** hold **PS + Create/Share** until the light bar flashes.
- **Xbox Wireless (Series or One with Bluetooth):** hold the **pair** button until the
  Xbox logo flashes quickly.

Then open **Teleop settings** in the app and tap **Set** for each control:
forward/back, turn, deadman and turbo.

## Notes

- `NSAllowsArbitraryLoads` is enabled so `ws://` works over VPNs such as
  Tailscale. Before App Store submission, narrow it down or move to `wss://`.
- Large point clouds are slow over JSON rosbridge. Lower the robot-side rate
  or use a voxel filter. A binary transport is on the roadmap.
