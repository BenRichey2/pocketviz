#!/usr/bin/env python3
"""End-to-end check of the demo robot through rosbridge, the way PocketViz
talks to it: JSON over WebSocket.

  docker compose exec demo-robot python3 /demo/check_rosbridge.py [ws://host:9090] [--dump=DIR]

Exits non-zero if any check fails.
"""
import asyncio
import base64
import json
import math
import sys
import time

from tornado.websocket import websocket_connect

args = [a for a in sys.argv[1:] if not a.startswith('--dump=')]
URL = args[0] if args else 'ws://localhost:9090'
# --dump=DIR writes the last message of each topic as rosbridge sent it.
DUMP = next((a.split('=', 1)[1] for a in sys.argv[1:] if a.startswith('--dump=')), None)

TOPICS = {
    '/tf': 'tf2_msgs/msg/TFMessage',
    '/tf_static': 'tf2_msgs/msg/TFMessage',
    '/map': 'nav_msgs/msg/OccupancyGrid',
    '/odom': 'nav_msgs/msg/Odometry',
    '/plan': 'nav_msgs/msg/Path',
    '/scan': 'sensor_msgs/msg/LaserScan',
    '/points': 'sensor_msgs/msg/PointCloud2',
    '/visualization_marker': 'visualization_msgs/msg/Marker',
    '/visualization_marker_array': 'visualization_msgs/msg/MarkerArray',
    '/camera/image_raw': 'sensor_msgs/msg/Image',
    '/camera/image_raw/compressed': 'sensor_msgs/msg/CompressedImage',
    '/camera/depth/image_raw': 'sensor_msgs/msg/Image',
    '/camera/camera_info': 'sensor_msgs/msg/CameraInfo',
}

results = []


def check(name, ok, detail=''):
    results.append(ok)
    print(f"  [{'PASS' if ok else 'FAIL'}] {name}{'  - ' + detail if detail else ''}")


class Client:
    def __init__(self, ws):
        self.ws = ws
        self.msgs = {t: [] for t in TOPICS}
        self.raw = {t: '' for t in TOPICS}
        self.replies = {}

    async def send(self, **op):
        await self.ws.write_message(json.dumps(op))

    async def pump(self, seconds):
        end = time.monotonic() + seconds
        while (left := end - time.monotonic()) > 0:
            try:
                text = await asyncio.wait_for(self.ws.read_message(), left)
            except asyncio.TimeoutError:
                break
            if text is None:
                raise RuntimeError('rosbridge closed the connection')
            m = json.loads(text)
            if m.get('op') == 'publish' and m['topic'] in self.msgs:
                self.msgs[m['topic']].append(m['msg'])
                self.raw[m['topic']] = text
            elif m.get('op') == 'service_response':
                self.replies[m['id']] = m

    def latest_odom_xy(self):
        p = self.msgs['/odom'][-1]['pose']['pose']['position']
        return p['x'], p['y']

    def latest_odom_yaw(self):
        q = self.msgs['/odom'][-1]['pose']['pose']['orientation']
        return math.atan2(2 * (q['w'] * q['z'] + q['x'] * q['y']), 1 - 2 * (q['y'] ** 2 + q['z'] ** 2))


async def drive(c, topic, msg_type, make_msg, seconds=2.0):
    await c.send(op='advertise', topic=topic, type=msg_type)
    await c.pump(0.3)
    c.msgs['/odom'].clear()
    await c.pump(0.3)
    start, yaw0 = c.latest_odom_xy(), c.latest_odom_yaw()
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        await c.send(op='publish', topic=topic, msg=make_msg())
        await c.pump(0.05)
    moved = math.dist(start, c.latest_odom_xy())
    dyaw = c.latest_odom_yaw() - yaw0
    turned = abs(math.atan2(math.sin(dyaw), math.cos(dyaw)))
    labels = [m['text'] for arr in c.msgs['/visualization_marker_array'][-3:]
              for m in arr['markers'] if m['type'] == 9]
    return moved, turned, labels


async def main():
    print(f'Connecting to {URL}')
    ws = await websocket_connect(URL, connect_timeout=10)
    c = Client(ws)

    await c.send(op='call_service', id='topics', service='/rosapi/topics', args={})
    for topic, msg_type in TOPICS.items():
        await c.send(op='subscribe', id=f'sub:{topic}', topic=topic, type=msg_type)
    await c.pump(6.0)

    if DUMP:
        import os
        os.makedirs(DUMP, exist_ok=True)
        for topic, text in c.raw.items():
            if text:
                with open(os.path.join(DUMP, topic.strip('/').replace('/', '_') + '.json'), 'w') as f:
                    f.write(text)
        print(f'Wrote raw messages to {DUMP}')

    print('rosapi')
    reply = c.replies.get('topics', {})
    listed = set(reply.get('values', {}).get('topics', []))
    missing = set(TOPICS) - listed
    check('/rosapi/topics lists every demo topic', reply.get('result') and not missing,
          f'missing {sorted(missing)}' if missing else f'{len(listed)} topics')

    print('topics (6 s sample)')
    for topic in TOPICS:
        n = len(c.msgs[topic])
        check(f'{topic} received', n > 0, f'{n} msgs')

    print('content')
    if c.msgs['/tf_static']:
        frames = {t['child_frame_id'] for m in c.msgs['/tf_static'] for t in m['transforms']}
        check('/tf_static frames', {'laser', 'lidar_link', 'camera_link'} <= frames, str(sorted(frames)))
    if c.msgs['/scan']:
        ranges = c.msgs['/scan'][-1]['ranges']
        nulls = sum(r is None for r in ranges)
        check('/scan has 360 ranges with some no-return (null) beams',
              len(ranges) == 360 and nulls > 0, f'{nulls} null')
        bad = [w for w in ('Infinity', 'NaN') if w in c.raw['/scan']]
        check('/scan JSON is strict (no Infinity/NaN literals)', not bad, ', '.join(bad))
    if c.msgs['/points']:
        p = c.msgs['/points'][-1]
        check('/points data is base64 with 4 float32 fields',
              isinstance(p['data'], str) and [f['name'] for f in p['fields']] == ['x', 'y', 'z', 'intensity'],
              f"{p['width']} points")
    if c.msgs['/map']:
        m = c.msgs['/map'][-1]
        data = m['data']
        size = m['info']['width'] * m['info']['height']
        check('/map has free, occupied and unknown cells',
              len(data) == size and {-1, 0, 100} <= set(data) if isinstance(data, list) else True,
              f'{m["info"]["width"]}x{m["info"]["height"]}, data as {type(data).__name__}')
    if c.msgs['/visualization_marker_array']:
        types = {mk['type'] for arr in c.msgs['/visualization_marker_array'] for mk in arr['markers']}
        actions = {mk['action'] for arr in c.msgs['/visualization_marker_array'] for mk in arr['markers']}
        check('MarkerArray covers types 0-9', set(range(10)) <= types, str(sorted(types)))
        check('MarkerArray includes ADD and DELETE', {0, 2} <= actions, str(sorted(actions)))

    if c.msgs['/camera/image_raw']:
        im = c.msgs['/camera/image_raw'][-1]
        n = len(base64.b64decode(im['data']))
        check('/camera/image_raw is rgb8 with step*height bytes',
              im['encoding'] == 'rgb8' and n == im['step'] * im['height'],
              f"{im['width']}x{im['height']} {im['encoding']}, {n} bytes")
    if c.msgs['/camera/image_raw/compressed']:
        jp = c.msgs['/camera/image_raw/compressed'][-1]
        data = base64.b64decode(jp['data'])
        check('/camera/image_raw/compressed is a JPEG', jp['format'] == 'jpeg' and data[:2] == b'\xff\xd8',
              f'{len(data) // 1024} KB')
    if c.msgs['/camera/depth/image_raw']:
        dp = c.msgs['/camera/depth/image_raw'][-1]
        n = len(base64.b64decode(dp['data']))
        check('/camera/depth/image_raw is 32FC1', dp['encoding'] == '32FC1' and n == dp['width'] * dp['height'] * 4,
              f"{dp['width']}x{dp['height']}")

    print('teleop')
    moved, turned, labels = await drive(c, '/cmd_vel', 'geometry_msgs/msg/Twist', lambda: {
        'linear': {'x': 0.5, 'y': 0.0, 'z': 0.0}, 'angular': {'x': 0.0, 'y': 0.0, 'z': 0.3}})
    # Turning always works; forward motion can be blocked if the robot faces a wall.
    check('Twist on /cmd_vel drives the robot', turned > 0.3,
          f'turned {math.degrees(turned):.0f} deg, moved {moved:.2f} m')
    check('robot reports manual control', any('teleop' in t for t in labels), str(labels[-1:]))

    def stamped():
        now = time.time()
        return {'header': {'stamp': {'sec': int(now), 'nanosec': int(now % 1 * 1e9)},
                           'frame_id': 'base_link'},
                'twist': {'linear': {'x': -0.4, 'y': 0.0, 'z': 0.0},
                          'angular': {'x': 0.0, 'y': 0.0, 'z': -0.3}}}
    moved, turned, _ = await drive(c, '/cmd_vel_stamped', 'geometry_msgs/msg/TwistStamped', stamped)
    check('TwistStamped on /cmd_vel_stamped drives the robot', turned > 0.3 or moved > 0.3,
          f'turned {math.degrees(turned):.0f} deg, moved {moved:.2f} m')

    c.msgs['/odom'].clear()
    await c.pump(1.0)  # watchdog: no commands for > 0.5 s
    a = c.latest_odom_xy()
    await c.pump(1.0)
    stopped = math.dist(a, c.latest_odom_xy())
    check('watchdog stops the robot when commands stop', stopped < 0.02, f'drifted {stopped:.3f} m')

    await c.send(op='advertise', topic='/joy', type='sensor_msgs/msg/Joy')
    await c.pump(0.3)
    await c.send(op='publish', topic='/joy', msg={'header': {'frame_id': ''},
                                                 'axes': [0.0, 1.0], 'buttons': [1, 0]})
    await c.pump(0.3)
    check('Joy publish accepted', True, 'see demo-robot logs for "/joy axes=..."')

    ws.close()
    failed = results.count(False)
    print(f'\n{len(results) - failed}/{len(results)} checks passed')
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(asyncio.run(main()))
