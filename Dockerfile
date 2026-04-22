# AirSim Farmland Docker Container
# Complete autonomous agricultural system with AirSim simulation

FROM nvidia/cuda:11.8-devel-ubuntu22.04

# Prevent interactive prompts during package installation
ENV DEBIAN_FRONTEND=noninteractive
ENV TZ=UTC

# Set locale
RUN apt-get update && apt-get install -y locales && \
    locale-gen en_US.UTF-8
ENV LANG=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV LC_ALL=en_US.UTF-8

# Install system dependencies
RUN apt-get update && apt-get install -y \
    build-essential \
    cmake \
    ninja-build \
    git \
    wget \
    curl \
    unzip \
    software-properties-common \
    apt-transport-https \
    ca-certificates \
    gnupg \
    lsb-release \
    python3 \
    python3-pip \
    python3-dev \
    python3-venv \
    clang \
    mono-mcs \
    mono-devel \
    mono-xbuild \
    pkg-config \
    libeigen3-dev \
    libopencv-dev \
    libpcl-dev \
    libyaml-cpp-dev \
    libboost-all-dev \
    libtinyxml2-dev \
    && rm -rf /var/lib/apt/lists/*

# Install ROS2 Humble
RUN curl -sSL https://raw.githubusercontent.com/ros/rosdistro/master/ros.key | apt-key add - && \
    echo "deb http://packages.ros.org/ros2/ubuntu jammy main" > /etc/apt/sources.list.d/ros2-latest.list && \
    apt-get update && \
    apt-get install -y \
    ros-humble-desktop \
    ros-humble-cv-bridge \
    ros-humble-image-transport \
    ros-humble-vision-msgs \
    ros-humble-geographic-msgs \
    ros-humble-sensor-msgs \
    ros-humble-geometry-msgs \
    ros-humble-nav-msgs \
    ros-humble-visualization-msgs \
    ros-humble-tf2-ros \
    ros-humble-tf2-geometry-msgs \
    python3-colcon-common-extensions \
    python3-rosdep \
    python3-vcstool \
    && rm -rf /var/lib/apt/lists/*

# Initialize rosdep
RUN rosdep init && rosdep update

# Install Python packages for ML and computer vision
RUN pip3 install --no-cache-dir \
    numpy \
    opencv-python \
    matplotlib \
    scikit-learn \
    scipy \
    pandas \
    tqdm \
    pyyaml \
    msgpack-rpc-python \
    airsim \
    torch \
    torchvision \
    torchaudio \
    onnxruntime-gpu \
    timm \
    albumentations \
    tensorboard \
    pillow \
    scikit-image \
    imageio \
    seaborn \
    plotly

# Install AirSim
WORKDIR /opt
RUN git clone https://github.com/Microsoft/AirSim.git && \
    cd AirSim && \
    ./setup.sh && \
    ./build.sh

# Build ROS2 wrapper for AirSim
WORKDIR /opt/AirSim/ros2
RUN /bin/bash -c "source /opt/ros/humble/setup.bash && colcon build --packages-select airsim_interfaces airsim_ros_pkgs"

# Create workspace for farmland project
WORKDIR /workspace
RUN mkdir -p src

# Copy the farmland project
COPY . src/airsim_farmland/

# Set up environment
RUN echo "source /opt/ros/humble/setup.bash" >> ~/.bashrc && \
    echo "source /opt/AirSim/ros2/install/setup.bash" >> ~/.bashrc && \
    echo "source /workspace/install/setup.bash" >> ~/.bashrc && \
    echo "export PYTHONPATH=/workspace/src/airsim_farmland:$PYTHONPATH" >> ~/.bashrc

# Build the farmland project
RUN /bin/bash -c "source /opt/ros/humble/setup.bash && \
    source /opt/AirSim/ros2/install/setup.bash && \
    colcon build --packages-select airsim_farmland"

# Set up AirSim configuration
RUN mkdir -p /root/Documents/AirSim
COPY config/airsim_settings.json /root/Documents/AirSim/settings.json

# Install X11 and VNC for remote desktop access
RUN apt-get update && apt-get install -y \
    xvfb \
    x11vnc \
    fluxbox \
    novnc \
    supervisor \
    websockify \
    && rm -rf /var/lib/apt/lists/*

# Create VNC configuration
RUN mkdir -p ~/.vnc && \
    echo "farmland123" | vncpasswd -f > ~/.vnc/passwd && \
    chmod 600 ~/.vnc/passwd

# Create supervisor configuration for services
RUN mkdir -p /etc/supervisor/conf.d
COPY docker/supervisord.conf /etc/supervisor/conf.d/

# Create entrypoint script
COPY docker/entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

# Create demo and test scripts
COPY scripts/test_system.py /workspace/
COPY scripts/demo_farmland_system.py /workspace/
COPY scripts/crop_health_analyzer.py /workspace/
COPY scripts/spray_optimizer.py /workspace/
RUN chmod +x /workspace/*.py

# Create launch script for Docker
RUN echo '#!/bin/bash\n\
set -e\n\
echo "🌾 AirSim Farmland Container Starting..."\n\
echo "===================================="\n\
\n\
# Source ROS2\n\
source /opt/ros/humble/setup.bash\n\
source /opt/AirSim/ros2/install/setup.bash\n\
source /workspace/install/setup.bash\n\
\n\
# Start X11 server\n\
export DISPLAY=:0\n\
Xvfb :0 -screen 0 1920x1080x24 &\n\
sleep 2\n\
\n\
# Start VNC server\n\
x11vnc -forever -usepw -create -shared &\n\
\n\
# Start noVNC\n\
websockify --web=/usr/share/novnc/ 8080 localhost:5900 &\n\
\n\
echo "✅ Services started:"\n\
echo "   - X11 Server: :0"\n\
echo "   - VNC: localhost:5900"\n\
echo "   - Web VNC: http://localhost:8080"\n\
echo "   - Password: farmland123"\n\
echo ""\n\
echo "🚀 Starting AirSim Farmland System..."\n\
\n\
# Launch farmland system\n\
cd /workspace\n\
ros2 launch src/airsim_farmland/launch/farmland_monitor.launch.py use_simulation:=true &\n\
sleep 3\n\
\n\
# Launch analyzers\n\
python3 src/airsim_farmland/scripts/crop_health_analyzer.py &\n\
sleep 2\n\
python3 src/airsim_farmland/scripts/spray_optimizer.py &\n\
sleep 2\n\
\n\
echo "✅ All systems operational!"\n\
echo "📊 Monitor system:"\n\
echo "   ros2 topic list | grep farmland"\n\
echo "   ros2 topic echo /farmland_drone_1/crop_health_assessment"\n\
echo ""\n\
echo "🎮 Run demo:"\n\
echo "   python3 /workspace/demo_farmland_system.py --auto"\n\
echo ""\n\
echo "Press Ctrl+C to stop..."\n\
\n\
# Keep container running\n\
wait\n\
' > /workspace/launch_farmland.sh && chmod +x /workspace/launch_farmland.sh

# Set working directory
WORKDIR /workspace

# Expose ports
EXPOSE 8080 5900 41451

# Set entrypoint
ENTRYPOINT ["/entrypoint.sh"]
CMD ["/workspace/launch_farmland.sh"]