#!/bin/bash

# AirSim Farmland Docker Entrypoint
set -e

echo "🌾 AirSim Farmland Container Initializing..."
echo "============================================="

# Setup environment
export DISPLAY=:0
export ROS_DOMAIN_ID=${ROS_DOMAIN_ID:-42}

# Source ROS2 and workspace
source /opt/ros/humble/setup.bash
source /opt/AirSim/ros2/install/setup.bash
source /workspace/install/setup.bash

# Create required directories
mkdir -p /tmp/farmland_logs
mkdir -p /var/log

# Start X11 server
echo "🖥️ Starting X11 server..."
Xvfb :0 -screen 0 1920x1080x24 &
XVFB_PID=$!
sleep 2

# Start VNC server
echo "🔗 Starting VNC server..."
x11vnc -forever -usepw -create -shared -display :0 &
VNC_PID=$!
sleep 2

# Start noVNC web interface
echo "🌐 Starting noVNC web interface..."
websockify --web=/usr/share/novnc/ 8080 localhost:5900 &
NOVNC_PID=$!
sleep 2

echo "✅ Display services started:"
echo "   - X11 Display: :0"
echo "   - VNC Server: localhost:5900"
echo "   - Web VNC: http://localhost:8080/vnc.html"
echo "   - Password: farmland123"

# Cleanup function
cleanup() {
    echo "🧹 Cleaning up processes..."
    kill $XVFB_PID $VNC_PID $NOVNC_PID 2>/dev/null || true
    pkill -f ros2 2>/dev/null || true
    pkill -f python3 2>/dev/null || true
    exit 0
}

# Trap cleanup on exit
trap cleanup SIGTERM SIGINT

# Check if AirSim should be started
if [ "$START_AIRSIM" = "true" ]; then
    echo "🛩️ Note: AirSim environment needs to be launched separately"
    echo "   Download from: https://github.com/Microsoft/AirSim/releases"
    echo "   Or run: docker run -v /path/to/airsim:/airsim airsim_farmland"
fi

# Run the main command
echo "🚀 Executing main command: $@"
exec "$@"