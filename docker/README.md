# Demo robot (Docker)

A simulated ROS 2 robot for testing PocketViz without hardware. It runs
`rosbridge_server` and a small Python node in one container (ROS 2 Jazzy).
The node publishes every message type the app can display, and you can drive
it with the app's teleop.

## Run it

From the repo root:

```bash
docker compose up --build
```

Then connect the app to `ws://<this-computer's-IP>:9090`:

- **Phone on the same Wi-Fi:** use the computer's LAN address (`ipconfig` on
  Windows, `ip addr` on Linux). On Windows you may need to allow inbound TCP
  9090 in Windows Defender Firewall.
- **Android emulator:** `ws://10.0.2.2:9090`
- **iOS simulator:** `ws://localhost:9090`

Stop it with `Ctrl+C`, or with `docker compose down` if you started it with `-d`.

> [!WARNING]
> Port 9090 is published on every network interface of the computer, with no
> encryption or login (see the main README's Security section). Only run this
> on a network you trust. To keep it local-only, change the port mapping in
> `compose.yaml` to `"127.0.0.1:9090:9090"`.

## What it publishes

The robot drives a loop of waypoints around a 20 m × 20 m room with box and
cylinder obstacles.

| Topic | Type | Notes |
|---|---|---|
| `/tf` | `tf2_msgs/TFMessage` | `map → odom → base_link` at 30 Hz |
| `/tf_static` | `tf2_msgs/TFMessage` | `base_link → laser`, `lidar_link`, `camera_link` |
| `/map` | `nav_msgs/OccupancyGrid` | 200×200 at 0.1 m. Free, occupied and an unknown corner. Latched. |
| `/odom` | `nav_msgs/Odometry` | 30 Hz |
| `/plan` | `nav_msgs/Path` | Remaining patrol route, 2 Hz |
| `/scan` | `sensor_msgs/LaserScan` | 360 beams, 10 Hz, with a no-return gap behind the robot (sent as `null`) |
| `/points` | `sensor_msgs/PointCloud2` | Simulated 16-ring 3D lidar (walls + floor), x/y/z/intensity, 5 Hz |
| `/visualization_marker` | `visualization_msgs/Marker` | Spinning arrow at the origin |
| `/visualization_marker_array` | `visualization_msgs/MarkerArray` | Every marker type 0–9, per-point colours, and one marker that blinks with ADD/DELETE |
| `/camera/image_raw` | `sensor_msgs/Image` | 320×240 `rgb8` view from `camera_link`, 5 Hz, with a timestamp overlay |
| `/camera/image_raw/compressed` | `sensor_msgs/CompressedImage` | Same view as JPEG |
| `/camera/depth/image_raw` | `sensor_msgs/Image` | `32FC1` depth in metres, NaN where nothing is hit |
| `/camera/camera_info` | `sensor_msgs/CameraInfo` | Pinhole model, 90° horizontal field of view |

Suggested setup in the app: fixed frame `map`, then add displays for the topics
above. They're all listed under **Add display → By topic**. The camera shows a
simple rendered view of the room: shaded walls, blue boxes, magenta
cylinders and a checkerboard floor. The overlay shows the robot's mode and
the time, so you can see how fresh each frame is.

## Teleop

| Topic | Type |
|---|---|
| `/cmd_vel` | `geometry_msgs/Twist` |
| `/cmd_vel_stamped` | `geometry_msgs/TwistStamped` (set the app's Twist topic to this when testing TwistStamped) |
| `/joy` | `sensor_msgs/Joy` (logged only) |

A command switches the robot from patrol to manual control. If commands stop
for 0.5 s the robot halts (a `cmd_vel` watchdog), and after 5 s it goes back to
patrolling. The text label above the robot shows `patrol` or `teleop`.
Received commands are logged once per second:

```bash
docker compose logs -f demo-robot
```

## Checking it

`check_rosbridge.py` connects through rosbridge the same way the app does
(JSON over WebSocket). It checks every topic and its content, then drives the
robot with Twist and TwistStamped and checks the watchdog:

```bash
docker compose exec demo-robot python3 /demo/check_rosbridge.py
```

To check the app's own decoders and displays against real data, dump one
message per topic and run the Flutter test that reads them:

```bash
docker compose exec demo-robot python3 /demo/check_rosbridge.py --dump=/tmp/dump
docker compose cp demo-robot:/tmp/dump ./build/demo_dump
DEMO_DUMP=build/demo_dump flutter test test/demo_robot_data_test.dart
```

(In PowerShell: `$env:DEMO_DUMP="build/demo_dump"; flutter test test/demo_robot_data_test.dart`.)

On Windows, run `docker compose exec` from PowerShell rather than Git Bash.
Git Bash rewrites `/demo/...` into a Windows path.

## Changing the ROS distro

`compose.yaml` builds with `ROS_DISTRO: jazzy`. Any distro with a `ros:<distro>-ros-base`
image and a `rosbridge-suite` package should work.
