# PocketViz demo robot: rosbridge + a simulated robot publishing every
# message type the app can display.
ARG ROS_DISTRO=jazzy
FROM ros:${ROS_DISTRO}-ros-base
ARG ROS_DISTRO

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ros-${ROS_DISTRO}-rosbridge-suite \
      python3-numpy \
      python3-pil \
 && rm -rf /var/lib/apt/lists/*

COPY demo_robot.py demo.launch.py check_rosbridge.py /demo/

EXPOSE 9090
# The base image's entrypoint sources /opt/ros/$ROS_DISTRO/setup.bash.
CMD ["ros2", "launch", "/demo/demo.launch.py"]
