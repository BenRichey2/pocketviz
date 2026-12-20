"""Starts rosbridge (WebSocket on port 9090, plus rosapi) and the demo robot."""
import os

from ament_index_python.packages import get_package_share_directory
from launch import LaunchDescription
from launch.actions import ExecuteProcess, IncludeLaunchDescription
from launch.launch_description_sources import AnyLaunchDescriptionSource


def generate_launch_description():
    rosbridge = os.path.join(get_package_share_directory('rosbridge_server'),
                             'launch', 'rosbridge_websocket_launch.xml')
    return LaunchDescription([
        IncludeLaunchDescription(AnyLaunchDescriptionSource(rosbridge),
                                 launch_arguments={'port': '9090'}.items()),
        ExecuteProcess(cmd=['python3', '-u', '/demo/demo_robot.py'],
                       name='demo_robot', output='screen'),
    ])
