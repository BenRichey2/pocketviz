#!/usr/bin/env python3
"""PocketViz demo robot.

A small simulated differential-drive robot in a 20 m x 20 m room. It publishes
every message type PocketViz can display, and it can be driven by the app's
teleop:

  /tf, /tf_static                      tf2_msgs/TFMessage
  /map                                 nav_msgs/OccupancyGrid  (transient local)
  /odom                                nav_msgs/Odometry
  /plan                                nav_msgs/Path
  /scan                                sensor_msgs/LaserScan
  /points                              sensor_msgs/PointCloud2 (x, y, z, intensity)
  /visualization_marker                visualization_msgs/Marker
  /visualization_marker_array          visualization_msgs/MarkerArray
  /camera/image_raw                    sensor_msgs/Image       (rgb8, 320x240)
  /camera/image_raw/compressed         sensor_msgs/CompressedImage (jpeg)
  /camera/depth/image_raw              sensor_msgs/Image       (32FC1, metres)
  /camera/camera_info                  sensor_msgs/CameraInfo

It listens on:

  /cmd_vel                             geometry_msgs/Twist
  /cmd_vel_stamped                     geometry_msgs/TwistStamped
  /joy                                 sensor_msgs/Joy   (logged only)

With no commands it patrols a loop of waypoints. A teleop command switches it
to manual control. If commands stop for 0.5 s it halts (a cmd_vel watchdog,
like a real robot should have). After 5 s with no commands it resumes the
patrol.
"""
import io
import math
import time

import numpy as np
import rclpy
from geometry_msgs.msg import Point, PoseStamped, Quaternion, TransformStamped, Twist, TwistStamped
from nav_msgs.msg import OccupancyGrid, Odometry, Path
from rclpy.node import Node
from rclpy.qos import DurabilityPolicy, QoSProfile, ReliabilityPolicy
from PIL import Image as PILImage, ImageDraw
from sensor_msgs.msg import (CameraInfo, CompressedImage, Image, Joy, LaserScan, PointCloud2,
                             PointField)
from std_msgs.msg import ColorRGBA
from tf2_msgs.msg import TFMessage
from visualization_msgs.msg import Marker, MarkerArray

# ---------------------------------------------------------------- world ----

RES = 0.1  # m per cell
SIZE = 200  # cells per side (20 m)
ORIGIN = (-10.0, -10.0)  # map cell (0, 0) in metres
WALL_HEIGHT = 2.0

BOXES = [  # (cx, cy, half_x, half_y)
    (3.0, 3.0, 1.0, 0.5),
    (-4.0, 2.0, 0.5, 1.5),
    (2.0, -5.0, 1.5, 0.4),
]
CYLINDERS = [  # (cx, cy, radius)
    (-3.0, -4.0, 0.8),
    (5.5, -1.0, 0.6),
]
# Patrol loop. Every segment keeps at least 0.45 m clear of walls and obstacles.
WAYPOINTS = [(-1.0, 0.0), (-1.5, -6.5), (6.5, -7.0), (7.5, 0.5), (7.0, 6.5), (0.0, 7.0),
             (-7.0, 6.5), (-7.0, -1.0)]

STATIC_FRAMES = {  # child: (parent, x, y, z, yaw)
    'laser': ('base_link', 0.2, 0.0, 0.3, 0.0),
    'lidar_link': ('base_link', 0.0, 0.0, 0.5, 0.0),
    'camera_link': ('base_link', 0.25, 0.0, 0.4, 0.0),
}
MAP_TO_ODOM = (0.5, -0.3, math.radians(5))  # fixed "localisation" offset

CAM_W, CAM_H = 320, 240
CAM_F = (CAM_W / 2) / math.tan(math.radians(90) / 2)  # 90 deg horizontal FOV


def build_grid():
    ys, xs = np.mgrid[0:SIZE, 0:SIZE]
    wx = ORIGIN[0] + (xs + 0.5) * RES
    wy = ORIGIN[1] + (ys + 0.5) * RES
    occ = np.zeros((SIZE, SIZE), dtype=bool)
    occ[:2, :] = occ[-2:, :] = occ[:, :2] = occ[:, -2:] = True
    for cx, cy, hx, hy in BOXES:
        occ |= (np.abs(wx - cx) <= hx) & (np.abs(wy - cy) <= hy)
    for cx, cy, r in CYLINDERS:
        occ |= (wx - cx) ** 2 + (wy - cy) ** 2 <= r * r
    return occ


def quat(yaw):
    return Quaternion(x=0.0, y=0.0, z=math.sin(yaw / 2), w=math.cos(yaw / 2))


def compose(a, b):
    """2D pose composition: a * b, poses are (x, y, yaw)."""
    ax, ay, at = a
    bx, by, bt = b
    return (ax + bx * math.cos(at) - by * math.sin(at),
            ay + bx * math.sin(at) + by * math.cos(at), at + bt)


def invert(a):
    x, y, t = a
    c, s = math.cos(t), math.sin(t)
    return (-(c * x + s * y), s * x - c * y, -t)


def color(r, g, b, a=1.0):
    return ColorRGBA(r=float(r), g=float(g), b=float(b), a=float(a))


class DemoRobot(Node):
    def __init__(self):
        super().__init__('pocketviz_demo_robot')
        self.occ = build_grid()
        self.rng = np.random.default_rng(0)

        # Robot state in the map frame.
        self.x, self.y, self.yaw = -1.0, 0.0, 0.0
        self.v = self.w = 0.0
        self.wp = 0
        self.trail = []
        self.mode = 'patrol'
        self.cmd = (0.0, 0.0)
        self.last_cmd = 0.0
        self.last_cmd_log = 0.0
        self.last_joy_log = 0.0
        self.tick = 0

        latched = QoSProfile(depth=1, durability=DurabilityPolicy.TRANSIENT_LOCAL,
                             reliability=ReliabilityPolicy.RELIABLE)
        self.pub_tf = self.create_publisher(TFMessage, '/tf', 50)
        self.pub_tf_static = self.create_publisher(TFMessage, '/tf_static', latched)
        self.pub_map = self.create_publisher(OccupancyGrid, '/map', latched)
        self.pub_odom = self.create_publisher(Odometry, '/odom', 10)
        self.pub_plan = self.create_publisher(Path, '/plan', 10)
        self.pub_scan = self.create_publisher(LaserScan, '/scan', 10)
        self.pub_points = self.create_publisher(PointCloud2, '/points', 5)
        self.pub_marker = self.create_publisher(Marker, '/visualization_marker', 10)
        self.pub_markers = self.create_publisher(MarkerArray, '/visualization_marker_array', 10)
        self.pub_image = self.create_publisher(Image, '/camera/image_raw', 5)
        self.pub_jpeg = self.create_publisher(CompressedImage, '/camera/image_raw/compressed', 5)
        self.pub_depth = self.create_publisher(Image, '/camera/depth/image_raw', 5)
        self.pub_cam_info = self.create_publisher(CameraInfo, '/camera/camera_info', 5)

        self.create_subscription(Twist, '/cmd_vel', self.on_twist, 10)
        self.create_subscription(TwistStamped, '/cmd_vel_stamped',
                                 lambda m: self.on_twist(m.twist, stamped=True), 10)
        self.create_subscription(Joy, '/joy', self.on_joy, 10)

        self.publish_static_tf()
        self.publish_map()
        self.create_timer(1 / 30, self.step)  # motion, /tf, /odom
        self.create_timer(1 / 10, self.publish_scan)
        self.create_timer(1 / 5, self.publish_points)
        self.create_timer(1 / 10, self.publish_spinner)
        self.create_timer(1 / 2, self.publish_markers_and_plan)
        self.create_timer(1 / 5, self.publish_camera)
        self.create_timer(10.0, self.publish_map)  # also re-sent for late joiners
        self.get_logger().info('PocketViz demo robot running')

    # ------------------------------------------------------------ input ----

    def on_twist(self, msg, stamped=False):
        self.cmd = (msg.linear.x, msg.angular.z)
        self.last_cmd = time.monotonic()
        if self.mode != 'teleop':
            self.get_logger().info('Teleop command received: switching to manual control')
        self.mode = 'teleop'
        if self.last_cmd - self.last_cmd_log > 1.0:
            self.last_cmd_log = self.last_cmd
            topic = '/cmd_vel_stamped' if stamped else '/cmd_vel'
            self.get_logger().info(
                f'{topic}: linear.x={msg.linear.x:+.2f} angular.z={msg.angular.z:+.2f}')

    def on_joy(self, msg):
        now = time.monotonic()
        if now - self.last_joy_log > 1.0:
            self.last_joy_log = now
            axes = ' '.join(f'{a:+.2f}' for a in msg.axes)
            self.get_logger().info(f'/joy axes=[{axes}] buttons={list(msg.buttons)}')

    # ----------------------------------------------------------- motion ----

    def blocked(self, x, y, radius=0.3):
        for a in np.linspace(0, 2 * math.pi, 12, endpoint=False):
            px, py = x + radius * math.cos(a), y + radius * math.sin(a)
            ix = int((px - ORIGIN[0]) / RES)
            iy = int((py - ORIGIN[1]) / RES)
            if not (0 <= ix < SIZE and 0 <= iy < SIZE) or self.occ[iy, ix]:
                return True
        return False

    def step(self):
        dt = 1 / 30
        now = time.monotonic()
        idle = now - self.last_cmd
        if self.mode == 'teleop':
            if idle > 5.0:
                self.mode = 'patrol'
                self.get_logger().info('No teleop for 5 s: resuming patrol')
            elif idle > 0.5:
                self.cmd = (0.0, 0.0)  # watchdog
            self.v, self.w = self.cmd
        if self.mode == 'patrol':
            tx, ty = WAYPOINTS[self.wp]
            if math.hypot(tx - self.x, ty - self.y) < 0.4:
                self.wp = (self.wp + 1) % len(WAYPOINTS)
                tx, ty = WAYPOINTS[self.wp]
            err = math.atan2(ty - self.y, tx - self.x) - self.yaw
            err = math.atan2(math.sin(err), math.cos(err))
            self.w = max(-1.0, min(1.0, 2.0 * err))
            self.v = 0.6 * max(0.0, math.cos(err))

        nx = self.x + self.v * math.cos(self.yaw) * dt
        ny = self.y + self.v * math.sin(self.yaw) * dt
        if not self.blocked(nx, ny):
            self.x, self.y = nx, ny
        elif self.mode == 'patrol':
            # Driven into something (e.g. left there by teleop): try the next waypoint.
            self.wp = (self.wp + 1) % len(WAYPOINTS)
        self.yaw = math.atan2(math.sin(self.yaw + self.w * dt), math.cos(self.yaw + self.w * dt))

        self.tick += 1
        if self.tick % 6 == 0:
            self.trail.append((self.x, self.y))
            self.trail = self.trail[-300:]

        stamp = self.get_clock().now().to_msg()
        odom_pose = compose(invert(MAP_TO_ODOM), (self.x, self.y, self.yaw))
        self.pub_tf.publish(TFMessage(transforms=[
            self.tf(stamp, 'map', 'odom', *MAP_TO_ODOM),
            self.tf(stamp, 'odom', 'base_link', odom_pose[0], odom_pose[1], 0.0, odom_pose[2]),
        ]))

        odom = Odometry()
        odom.header.stamp = stamp
        odom.header.frame_id = 'odom'
        odom.child_frame_id = 'base_link'
        odom.pose.pose.position.x, odom.pose.pose.position.y = odom_pose[0], odom_pose[1]
        odom.pose.pose.orientation = quat(odom_pose[2])
        odom.twist.twist.linear.x = self.v
        odom.twist.twist.angular.z = self.w
        self.pub_odom.publish(odom)

    @staticmethod
    def tf(stamp, parent, child, x, y, z_or_yaw, yaw=None):
        z, yaw = (0.0, z_or_yaw) if yaw is None else (z_or_yaw, yaw)
        t = TransformStamped()
        t.header.stamp = stamp
        t.header.frame_id = parent
        t.child_frame_id = child
        t.transform.translation.x, t.transform.translation.y = float(x), float(y)
        t.transform.translation.z = float(z)
        t.transform.rotation = quat(yaw)
        return t

    def publish_static_tf(self):
        stamp = self.get_clock().now().to_msg()
        self.pub_tf_static.publish(TFMessage(transforms=[
            self.tf(stamp, parent, child, x, y, z, yaw)
            for child, (parent, x, y, z, yaw) in STATIC_FRAMES.items()
        ]))

    # ---------------------------------------------------------- sensors ----

    def sensor_pose(self, frame):
        _, sx, sy, sz, syaw = STATIC_FRAMES[frame]
        x, y, yaw = compose((self.x, self.y, self.yaw), (sx, sy, syaw))
        return x, y, sz, yaw

    def raycast(self, x, y, angles, max_range):
        """Horizontal distance to the first occupied cell for each angle (inf if none)."""
        steps = np.arange(0.05, max_range, RES / 2)
        px = x + np.cos(angles)[:, None] * steps[None, :]
        py = y + np.sin(angles)[:, None] * steps[None, :]
        ix = ((px - ORIGIN[0]) / RES).astype(int)
        iy = ((py - ORIGIN[1]) / RES).astype(int)
        inside = (ix >= 0) & (ix < SIZE) & (iy >= 0) & (iy < SIZE)
        hit = ~inside
        hit[inside] = self.occ[iy[inside], ix[inside]]
        first = hit.argmax(axis=1)
        r = steps[first]
        r[~hit.any(axis=1)] = np.inf
        return r

    def publish_scan(self):
        n = 360
        x, y, _, yaw = self.sensor_pose('laser')
        rel = -math.pi + np.arange(n) * (2 * math.pi / n)
        r = self.raycast(x, y, rel + yaw, 12.0)
        r = r + self.rng.normal(0, 0.01, n)
        # Leave a gap of missing returns behind the robot so null/inf handling
        # gets exercised (real lidars report inf for "no return").
        r[(rel > 2.9) | (rel < -2.9)] = np.inf

        msg = LaserScan()
        msg.header.stamp = self.get_clock().now().to_msg()
        msg.header.frame_id = 'laser'
        msg.angle_min = -math.pi
        msg.angle_increment = 2 * math.pi / n
        msg.angle_max = msg.angle_min + msg.angle_increment * (n - 1)
        msg.scan_time = 0.1
        msg.range_min = 0.12
        msg.range_max = 12.0
        msg.ranges = r.astype(np.float32).tolist()
        self.pub_scan.publish(msg)

    def publish_points(self):
        """Fake 16-ring 3D lidar: walls up to WALL_HEIGHT, plus the floor."""
        az_n, rings = 360, np.radians(np.linspace(-15, 15, 16))
        x, y, h, yaw = self.sensor_pose('lidar_link')
        az = -math.pi + np.arange(az_n) * (2 * math.pi / az_n)
        r2d = self.raycast(x, y, az + yaw, 15.0)

        pts = []
        for e in rings:
            dist = r2d.copy()
            z = dist * math.tan(e)
            valid = np.isfinite(dist) & (h + z >= 0) & (h + z <= WALL_HEIGHT)
            intensity = np.full(az_n, 100.0)
            if e < 0:
                floor = h / math.tan(-e)
                on_floor = floor < dist
                dist = np.where(on_floor, floor, dist)
                z = np.where(on_floor, -h, z)
                intensity = np.where(on_floor, 20.0, intensity)
                valid = valid | on_floor
            with np.errstate(invalid='ignore'):  # inf * 0 for rays with no hit
                xyz = np.stack([dist * np.cos(az), dist * np.sin(az), z, intensity], axis=1)
            pts.append(xyz[valid])
        cloud = np.concatenate(pts).astype(np.float32)

        msg = PointCloud2()
        msg.header.stamp = self.get_clock().now().to_msg()
        msg.header.frame_id = 'lidar_link'
        msg.height = 1
        msg.width = len(cloud)
        msg.fields = [PointField(name=n, offset=4 * i, datatype=PointField.FLOAT32, count=1)
                      for i, n in enumerate(('x', 'y', 'z', 'intensity'))]
        msg.is_bigendian = False
        msg.point_step = 16
        msg.row_step = 16 * len(cloud)
        msg.is_dense = True
        msg.data = cloud.tobytes()
        self.pub_points.publish(msg)

    def render_camera(self):
        """Simple ray-cast view from camera_link: shaded walls and obstacles, a
        checkerboard floor and a sky gradient. Returns (rgb uint8 HxWx3, depth
        float32 HxW in metres, NaN where nothing is hit)."""
        x, y, h, yaw = self.sensor_pose('camera_link')
        off = np.arctan((CAM_W / 2 - np.arange(CAM_W) - 0.5) / CAM_F)  # +left
        r = self.raycast(x, y, yaw + off, 15.0)
        d = r * np.cos(off)  # perpendicular depth per column
        with np.errstate(invalid='ignore'):
            hx, hy = x + r * np.cos(yaw + off), y + r * np.sin(yaw + off)

        # What each column hit: outer wall, box or cylinder.
        col = np.tile(np.array([200, 190, 170], float), (CAM_W, 1))
        for cx, cy, bx, by in BOXES:
            inside = (np.abs(hx - cx) <= bx + 0.15) & (np.abs(hy - cy) <= by + 0.15)
            col[inside] = (60, 150, 255)
        for cx, cy, cr in CYLINDERS:
            col[(hx - cx) ** 2 + (hy - cy) ** 2 <= (cr + 0.15) ** 2] = (230, 80, 230)

        v = ((CAM_H / 2 - np.arange(CAM_H) - 0.5) / CAM_F)[:, None]  # +up, H x 1
        with np.errstate(invalid='ignore'):
            z = h + v * d[None, :]
        wall = np.isfinite(d)[None, :] & (z >= 0) & (z <= WALL_HEIGHT)
        with np.errstate(divide='ignore'):
            floor_d = np.where(v < 0, h / -v, np.inf) * np.ones((1, CAM_W))
        floor = ~wall & (v < 0)

        rgb = np.zeros((CAM_H, CAM_W, 3))
        depth = np.full((CAM_H, CAM_W), np.nan, np.float32)

        shade = np.clip(1.3 / (1 + 0.12 * d), 0.25, 1.0)
        wall_rgb = col[None, :, :] * shade[None, :, None]
        rgb[wall] = np.broadcast_to(wall_rgb, (CAM_H, CAM_W, 3))[wall]
        depth[wall] = np.broadcast_to(d[None, :], (CAM_H, CAM_W))[wall]

        along = floor_d / np.cos(off)[None, :]
        fx = x + along * np.cos(yaw + off)[None, :]
        fy = y + along * np.sin(yaw + off)[None, :]
        with np.errstate(invalid='ignore'):
            checker = (np.floor(fx) + np.floor(fy)) % 2
        fshade = np.clip(1.3 / (1 + 0.12 * floor_d), 0.25, 1.0)
        floor_rgb = np.where(checker[..., None] > 0, 140.0, 85.0) * fshade[..., None]
        rgb[floor] = floor_rgb[floor]
        depth[floor] = floor_d[floor]

        sky = ~wall & ~floor
        t = np.linspace(0, 1, CAM_H)[:, None, None]
        sky_rgb = (1 - t) * np.array([40, 60, 110]) + t * np.array([150, 170, 200])
        rgb[sky] = np.broadcast_to(sky_rgb, (CAM_H, CAM_W, 3))[sky]
        return rgb.clip(0, 255).astype(np.uint8), depth

    def publish_camera(self):
        with np.errstate(all='ignore'):  # inf/NaN from rays that hit nothing
            rgb, depth = self.render_camera()
        img = PILImage.fromarray(rgb, 'RGB')
        now = time.time()
        ImageDraw.Draw(img).text(
            (6, 6), f'PocketViz demo cam  {self.mode}  '
                    f'{time.strftime("%H:%M:%S", time.localtime(now))}.{int(now % 1 * 10)}',
            fill=(255, 255, 255))
        rgb = np.asarray(img)

        stamp = self.get_clock().now().to_msg()

        raw = Image()
        raw.header.stamp, raw.header.frame_id = stamp, 'camera_link'
        raw.height, raw.width = CAM_H, CAM_W
        raw.encoding = 'rgb8'
        raw.step = CAM_W * 3
        raw.data = rgb.tobytes()
        self.pub_image.publish(raw)

        buf = io.BytesIO()
        img.save(buf, 'JPEG', quality=80)
        jpeg = CompressedImage()
        jpeg.header.stamp, jpeg.header.frame_id = stamp, 'camera_link'
        jpeg.format = 'jpeg'
        jpeg.data = buf.getvalue()
        self.pub_jpeg.publish(jpeg)

        dep = Image()
        dep.header.stamp, dep.header.frame_id = stamp, 'camera_link'
        dep.height, dep.width = CAM_H, CAM_W
        dep.encoding = '32FC1'
        dep.step = CAM_W * 4
        dep.data = depth.astype('<f4').tobytes()
        self.pub_depth.publish(dep)

        info = CameraInfo()
        info.header.stamp, info.header.frame_id = stamp, 'camera_link'
        info.height, info.width = CAM_H, CAM_W
        info.distortion_model = 'plumb_bob'
        info.d = [0.0] * 5
        cx, cy = CAM_W / 2, CAM_H / 2
        info.k = [CAM_F, 0.0, cx, 0.0, CAM_F, cy, 0.0, 0.0, 1.0]
        info.r = [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0]
        info.p = [CAM_F, 0.0, cx, 0.0, 0.0, CAM_F, cy, 0.0, 0.0, 0.0, 1.0, 0.0]
        self.pub_cam_info.publish(info)

    def publish_map(self):
        msg = OccupancyGrid()
        msg.header.stamp = self.get_clock().now().to_msg()
        msg.header.frame_id = 'map'
        msg.info.resolution = RES
        msg.info.width = msg.info.height = SIZE
        msg.info.origin.position.x, msg.info.origin.position.y = ORIGIN
        msg.info.origin.orientation.w = 1.0
        data = np.where(self.occ, 100, 0).astype(np.int8)
        # An unexplored corner, so "unknown" (-1) cells show up too.
        data[-40:, -40:] = np.where(self.occ[-40:, -40:], 100, -1)
        msg.data = data.flatten().tolist()
        self.pub_map.publish(msg)

    # ---------------------------------------------------------- markers ----

    def marker(self, mid, mtype, frame='map', ns='demo'):
        m = Marker()
        m.header.stamp = self.get_clock().now().to_msg()
        m.header.frame_id = frame
        m.ns = ns
        m.id = mid
        m.type = mtype
        m.action = Marker.ADD
        m.pose.orientation.w = 1.0
        m.scale.x = m.scale.y = m.scale.z = 0.1
        m.color = color(1, 1, 1)
        return m

    def publish_spinner(self):
        """Single Marker topic: an arrow spinning above the map origin."""
        m = self.marker(0, Marker.ARROW, ns='spinner')
        m.pose.position.z = 0.5
        m.pose.orientation = quat(time.monotonic() % (2 * math.pi))
        m.scale.x, m.scale.y, m.scale.z = 1.0, 0.1, 0.1
        m.color = color(1.0, 0.8, 0.0)
        self.pub_marker.publish(m)

    def publish_markers_and_plan(self):
        ms = []
        for i, (cx, cy, hx, hy) in enumerate(BOXES):
            m = self.marker(10 + i, Marker.CUBE)
            m.pose.position = Point(x=cx, y=cy, z=WALL_HEIGHT / 4)
            m.scale.x, m.scale.y, m.scale.z = 2 * hx, 2 * hy, WALL_HEIGHT / 2
            m.color = color(0.2, 0.6, 1.0, 0.8)
            ms.append(m)
        for i, (cx, cy, r) in enumerate(CYLINDERS):
            m = self.marker(20 + i, Marker.CYLINDER if i == 0 else Marker.SPHERE)
            m.pose.position = Point(x=cx, y=cy, z=r)
            m.scale.x = m.scale.y = m.scale.z = 2 * r
            m.color = color(0.9, 0.3, 0.9, 0.8)
            ms.append(m)

        # Arrow from the robot to its next waypoint (points form).
        tx, ty = WAYPOINTS[self.wp]
        m = self.marker(30, Marker.ARROW)
        m.points = [Point(x=self.x, y=self.y, z=0.1), Point(x=tx, y=ty, z=0.1)]
        m.scale.x, m.scale.y, m.scale.z = 0.05, 0.15, 0.2
        m.color = color(1.0, 0.5, 0.0)
        ms.append(m)

        # Trail of where the robot has been.
        m = self.marker(31, Marker.LINE_STRIP)
        m.points = [Point(x=px, y=py, z=0.02) for px, py in self.trail]
        m.scale.x = 0.04
        m.color = color(0.3, 1.0, 0.3)
        ms.append(m)

        # LINE_LIST: a "fence" around the start area.
        m = self.marker(32, Marker.LINE_LIST)
        for a in range(8):
            t0, t1 = a * math.pi / 4, (a + 1) * math.pi / 4
            m.points += [Point(x=-1 + 1.5 * math.cos(t0), y=1.5 * math.sin(t0), z=0.3),
                         Point(x=-1 + 1.5 * math.cos(t1), y=1.5 * math.sin(t1), z=0.3)]
        m.scale.x = 0.03
        m.color = color(1.0, 1.0, 1.0, 0.6)
        ms.append(m)

        # POINTS with per-point colours: a rotating ring around the robot.
        m = self.marker(33, Marker.POINTS, frame='base_link')
        phase = time.monotonic()
        for k in range(24):
            a = phase + k * 2 * math.pi / 24
            m.points.append(Point(x=1.2 * math.cos(a), y=1.2 * math.sin(a), z=0.2))
            hue = k / 24
            m.colors.append(color(abs(math.sin(math.pi * hue)), abs(math.sin(math.pi * (hue + 1 / 3))),
                                  abs(math.sin(math.pi * (hue + 2 / 3)))))
        m.scale.x = m.scale.y = 0.08
        ms.append(m)

        # SPHERE_LIST of waypoints and a CUBE_LIST marking the map corners.
        m = self.marker(34, Marker.SPHERE_LIST)
        m.points = [Point(x=wx, y=wy, z=0.2) for wx, wy in WAYPOINTS]
        m.scale.x = m.scale.y = m.scale.z = 0.3
        m.color = color(0.0, 1.0, 1.0)
        ms.append(m)
        m = self.marker(35, Marker.CUBE_LIST)
        m.points = [Point(x=sx * 9.5, y=sy * 9.5, z=0.25) for sx in (-1, 1) for sy in (-1, 1)]
        m.scale.x = m.scale.y = m.scale.z = 0.5
        m.color = color(1.0, 0.2, 0.2)
        ms.append(m)

        # Text label riding above the robot.
        m = self.marker(36, Marker.TEXT_VIEW_FACING, frame='base_link')
        m.pose.position.z = 1.0
        m.scale.z = 0.3
        m.text = f'demo robot ({self.mode})'
        ms.append(m)

        # A marker that blinks via ADD / DELETE, to exercise deletion.
        m = self.marker(37, Marker.CUBE)
        m.pose.position = Point(x=-6.0, y=-6.0, z=1.5)
        m.scale.x = m.scale.y = m.scale.z = 0.4
        m.color = color(1.0, 1.0, 0.0)
        if int(time.monotonic()) % 2:
            m.action = Marker.DELETE
        ms.append(m)

        self.pub_markers.publish(MarkerArray(markers=ms))

        # Path: from the robot through the remaining patrol loop.
        path = Path()
        path.header.stamp = self.get_clock().now().to_msg()
        path.header.frame_id = 'map'
        order = [(self.x, self.y)] + [WAYPOINTS[(self.wp + k) % len(WAYPOINTS)]
                                      for k in range(len(WAYPOINTS) + 1)]
        for (ax, ay), (bx, by) in zip(order, order[1:]):
            n = max(2, int(math.hypot(bx - ax, by - ay) / 0.25))
            for t in np.linspace(0, 1, n, endpoint=False):
                ps = PoseStamped()
                ps.header = path.header
                ps.pose.position.x = float(ax + (bx - ax) * t)
                ps.pose.position.y = float(ay + (by - ay) * t)
                ps.pose.orientation = quat(math.atan2(by - ay, bx - ax))
                path.poses.append(ps)
        self.pub_plan.publish(path)


def main():
    rclpy.init()
    node = DemoRobot()
    try:
        rclpy.spin(node)
    except KeyboardInterrupt:
        pass
    finally:
        node.destroy_node()
        rclpy.try_shutdown()


if __name__ == '__main__':
    main()
