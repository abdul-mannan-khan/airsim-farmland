#!/bin/bash

# AirSim Farmland - Vast.ai Environment Setup Script
# This script sets up a complete development environment for farmland monitoring research
# on Vast.ai GPU instances

set -e  # Exit on any error

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Logging functions
log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Configuration
WORKSPACE_DIR="$HOME/farmland_ws"
AIRSIM_DIR="$HOME/AirSim"
UNREAL_DIR="$HOME/UnrealEngine"
MODELS_DIR="$HOME/farmland_models"

# Check if running on Vast.ai
check_environment() {
    log_info "Checking environment..."

    # Check for NVIDIA GPU
    if ! nvidia-smi > /dev/null 2>&1; then
        log_error "NVIDIA GPU not detected. This script requires a GPU instance."
        exit 1
    fi

    # Check available space
    AVAILABLE_SPACE=$(df / | awk 'NR==2{print $4}')
    REQUIRED_SPACE=104857600  # 100GB in KB

    if [ "$AVAILABLE_SPACE" -lt "$REQUIRED_SPACE" ]; then
        log_warning "Less than 100GB available space. Proceeding but may run out of space."
    fi

    log_success "Environment check passed"
}

# Update system packages
update_system() {
    log_info "Updating system packages..."

    export DEBIAN_FRONTEND=noninteractive

    apt-get update -q
    apt-get upgrade -y -q

    # Install essential packages
    apt-get install -y -q \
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
        python3-pip \
        python3-dev \
        python3-venv \
        clang \
        mono-mcs \
        mono-devel \
        mono-xbuild \
        libnvidia-compute-470-server \
        nvidia-headless-470-server \
        xvfb \
        x11vnc \
        fluxbox \
        novnc \
        supervisor

    log_success "System packages updated"
}

# Install CUDA and development tools
install_cuda() {
    log_info "Installing CUDA development tools..."

    # Install CUDA Toolkit
    wget https://developer.download.nvidia.com/compute/cuda/repos/ubuntu2004/x86_64/cuda-keyring_1.0-1_all.deb
    dpkg -i cuda-keyring_1.0-1_all.deb
    apt-get update -q
    apt-get install -y -q cuda-toolkit-11-8 cuda-drivers-470

    # Set CUDA environment variables
    echo 'export PATH=/usr/local/cuda-11.8/bin:$PATH' >> ~/.bashrc
    echo 'export LD_LIBRARY_PATH=/usr/local/cuda-11.8/lib64:$LD_LIBRARY_PATH' >> ~/.bashrc

    log_success "CUDA installed"
}

# Install ROS2 Humble
install_ros2() {
    log_info "Installing ROS2 Humble..."

    # Add ROS2 repository
    curl -sSL https://raw.githubusercontent.com/ros/rosdistro/master/ros.key | apt-key add -
    echo "deb http://packages.ros.org/ros2/ubuntu focal main" > /etc/apt/sources.list.d/ros2-latest.list

    apt-get update -q
    apt-get install -y -q \
        ros-humble-desktop \
        ros-humble-cv-bridge \
        ros-humble-image-transport \
        ros-humble-vision-msgs \
        ros-humble-geographic-msgs \
        python3-colcon-common-extensions \
        python3-rosdep \
        python3-vcstool

    # Initialize rosdep
    if [ ! -f "/etc/ros/rosdep/sources.list.d/20-default.list" ]; then
        rosdep init
    fi

    rosdep update

    # Set ROS2 environment
    echo 'source /opt/ros/humble/setup.bash' >> ~/.bashrc
    source /opt/ros/humble/setup.bash

    log_success "ROS2 Humble installed"
}

# Install Python packages
install_python_packages() {
    log_info "Installing Python packages..."

    # Upgrade pip
    python3 -m pip install --upgrade pip

    # Core packages
    pip3 install \
        numpy \
        opencv-python \
        matplotlib \
        scikit-learn \
        scipy \
        pandas \
        tqdm \
        pyyaml \
        msgpack-rpc-python \
        airsim

    # Deep learning packages
    pip3 install \
        torch \
        torchvision \
        torchaudio \
        --index-url https://download.pytorch.org/whl/cu118

    # Additional ML packages
    pip3 install \
        onnxruntime-gpu \
        timm \
        albumentations \
        tensorboard \
        wandb

    # Computer vision packages
    pip3 install \
        pillow \
        scikit-image \
        imageio

    log_success "Python packages installed"
}

# Install and build AirSim
install_airsim() {
    log_info "Installing AirSim..."

    cd $HOME

    # Clone AirSim
    if [ ! -d "$AIRSIM_DIR" ]; then
        git clone https://github.com/Microsoft/AirSim.git
    fi

    cd $AIRSIM_DIR

    # Build AirSim
    ./setup.sh
    ./build.sh

    # Build ROS2 wrapper
    cd ros2
    source /opt/ros/humble/setup.bash
    colcon build --packages-select airsim_interfaces airsim_ros_pkgs

    log_success "AirSim installed and built"
}

# Setup Unreal Engine (optional - for environment development)
setup_unreal_engine() {
    log_info "Setting up Unreal Engine (this may take several hours)..."

    read -p "Do you want to install Unreal Engine? This will take 2-3 hours and 30GB+ space. (y/N): " -n 1 -r
    echo

    if [[ $REPLY =~ ^[Yy]$ ]]; then
        cd $HOME

        # Clone Unreal Engine (requires GitHub account linked to Epic Games)
        if [ ! -d "$UNREAL_DIR" ]; then
            log_warning "You need to link your GitHub account to Epic Games to access Unreal Engine source"
            log_warning "Visit: https://www.unrealengine.com/en-US/ue4-on-github"
            read -p "Enter your GitHub username: " GITHUB_USER
            git clone -b 4.27 https://github.com/$GITHUB_USER/UnrealEngine.git
        fi

        cd $UNREAL_DIR

        # Build Unreal Engine
        ./Setup.sh
        ./GenerateProjectFiles.sh
        make -j$(nproc)

        log_success "Unreal Engine built successfully"
    else
        log_info "Skipping Unreal Engine installation"
    fi
}

# Setup workspace and clone farmland project
setup_workspace() {
    log_info "Setting up ROS2 workspace..."

    # Create workspace
    mkdir -p $WORKSPACE_DIR/src
    cd $WORKSPACE_DIR

    # Clone farmland project (replace with actual repository)
    cd src
    if [ ! -d "airsim_farmland" ]; then
        log_info "Cloning farmland project..."
        # Replace this with the actual repository URL
        git clone https://github.com/your-org/airsim_farmland.git
    fi

    # Build workspace
    cd $WORKSPACE_DIR
    source /opt/ros/humble/setup.bash
    colcon build --packages-select airsim_farmland

    # Add workspace to bashrc
    echo "source $WORKSPACE_DIR/install/setup.bash" >> ~/.bashrc

    log_success "Workspace setup complete"
}

# Download pre-trained models and sample data
download_models() {
    log_info "Setting up models and sample data..."

    mkdir -p $MODELS_DIR
    cd $MODELS_DIR

    # Download pre-trained models (replace URLs with actual model locations)
    log_info "Downloading crop health detection model..."
    # wget https://your-model-storage.com/crop_health_model.onnx

    log_info "Downloading sample farmland environment..."
    # wget https://your-storage.com/FarmlandSimulation.zip
    # unzip FarmlandSimulation.zip -d ~/Documents/AirSim/

    log_warning "Model download URLs need to be updated with actual locations"
}

# Setup desktop environment for GUI applications
setup_desktop() {
    log_info "Setting up desktop environment..."

    # Setup X11 forwarding and VNC
    cat > /etc/supervisor/conf.d/supervisord.conf << EOF
[supervisord]
nodaemon=true

[program:x11vnc]
command=/usr/bin/x11vnc -forever -usepw -create -shared
autostart=true
autorestart=true

[program:novnc]
command=/usr/share/novnc/utils/launch.sh --vnc localhost:5900 --listen 8080
autostart=true
autorestart=true
EOF

    # Set VNC password
    echo "farmland123" | vncpasswd -f > ~/.vnc/passwd
    chmod 600 ~/.vnc/passwd

    log_success "Desktop environment configured"
}

# Create convenience scripts
create_scripts() {
    log_info "Creating convenience scripts..."

    # Launch script
    cat > $HOME/launch_farmland.sh << 'EOF'
#!/bin/bash
# Launch AirSim Farmland System

# Source ROS2 and workspace
source /opt/ros/humble/setup.bash
source ~/farmland_ws/install/setup.bash

# Launch with X11 forwarding
export DISPLAY=:0
Xvfb :0 -screen 0 1920x1080x24 &
sleep 2

# Launch the system
ros2 launch airsim_farmland farmland_monitor.launch.py &

echo "Farmland monitoring system launched!"
echo "Access GUI at: http://localhost:8080/vnc.html"
echo "Password: farmland123"
EOF

    chmod +x $HOME/launch_farmland.sh

    # Status check script
    cat > $HOME/check_status.sh << 'EOF'
#!/bin/bash
# Check system status

echo "=== GPU Status ==="
nvidia-smi

echo -e "\n=== ROS2 Nodes ==="
source /opt/ros/humble/setup.bash
source ~/farmland_ws/install/setup.bash 2>/dev/null || true
ros2 node list 2>/dev/null || echo "ROS2 not running"

echo -e "\n=== Disk Usage ==="
df -h /

echo -e "\n=== Memory Usage ==="
free -h

echo -e "\n=== Process Status ==="
ps aux | grep -E "(ros2|airsim|unreal)" | grep -v grep || echo "No relevant processes running"
EOF

    chmod +x $HOME/check_status.sh

    log_success "Convenience scripts created"
}

# Configure AirSim settings
configure_airsim() {
    log_info "Configuring AirSim settings..."

    mkdir -p ~/Documents/AirSim

    # Create AirSim settings file
    cat > ~/Documents/AirSim/settings.json << 'EOF'
{
  "SeeDocsAt": "https://github.com/Microsoft/AirSim/blob/main/docs/settings.md",
  "SettingsVersion": 1.2,
  "SimMode": "Multirotor",
  "ViewMode": "FpvWithNedVisualization",

  "Vehicles": {
    "FarmlandDrone": {
      "VehicleType": "SimpleFlight",
      "Position": {"X": 0, "Y": 0, "Z": -30},
      "Rotation": {"Yaw": 0, "Pitch": 0, "Roll": 0},
      "Cameras": {
        "RGB": {
          "CaptureSettings": [
            {
              "ImageType": 0,
              "Width": 1024,
              "Height": 768,
              "FOV_Degrees": 90
            }
          ],
          "X": 0.1, "Y": 0, "Z": -0.05,
          "Pitch": -15, "Roll": 0, "Yaw": 0
        },
        "Depth": {
          "CaptureSettings": [
            {
              "ImageType": 2,
              "Width": 1024,
              "Height": 768
            }
          ],
          "X": 0.1, "Y": 0, "Z": -0.05,
          "Pitch": -15, "Roll": 0, "Yaw": 0
        }
      },
      "Sensors": {
        "GPS": {
          "SensorType": 3,
          "Enabled": true
        },
        "Barometer": {
          "SensorType": 5,
          "Enabled": true
        }
      }
    }
  },

  "Recording": {
    "RecordOnMove": false,
    "RecordInterval": 0.05
  }
}
EOF

    log_success "AirSim configured"
}

# Optimize system for performance
optimize_system() {
    log_info "Optimizing system performance..."

    # GPU performance settings
    nvidia-smi -pm 1  # Enable persistence mode
    nvidia-smi -ac 877,1215  # Set memory and graphics clocks (adjust for your GPU)

    # System performance settings
    echo 'performance' > /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor 2>/dev/null || true

    # Increase file limits
    echo "* soft nofile 65536" >> /etc/security/limits.conf
    echo "* hard nofile 65536" >> /etc/security/limits.conf

    # Optimize network for ROS2
    echo 'net.core.rmem_max = 134217728' >> /etc/sysctl.conf
    echo 'net.core.wmem_max = 134217728' >> /etc/sysctl.conf
    echo 'net.ipv4.udp_mem = 102400 873800 134217728' >> /etc/sysctl.conf

    sysctl -p

    log_success "System optimized"
}

# Create README with usage instructions
create_documentation() {
    log_info "Creating documentation..."

    cat > $HOME/README_VASTAI.md << 'EOF'
# AirSim Farmland on Vast.ai

This instance is configured for agricultural drone research using AirSim.

## Quick Start

1. **Check System Status**:
   ```bash
   ./check_status.sh
   ```

2. **Launch Farmland System**:
   ```bash
   ./launch_farmland.sh
   ```

3. **Access GUI**:
   - Open browser to `http://localhost:8080/vnc.html`
   - Password: `farmland123`

## Useful Commands

### ROS2 Operations
```bash
# Source environment
source /opt/ros/humble/setup.bash
source ~/farmland_ws/install/setup.bash

# List active nodes
ros2 node list

# Monitor crop health
ros2 topic echo /farmland_drone_1/crop_health_assessment

# Check system logs
ros2 log list
```

### GPU Monitoring
```bash
# Monitor GPU usage
watch nvidia-smi

# Check CUDA
nvcc --version
```

### Development
```bash
# Build workspace
cd ~/farmland_ws
colcon build

# Run tests
colcon test --packages-select airsim_farmland
```

## File Locations

- **Workspace**: `~/farmland_ws/`
- **AirSim**: `~/AirSim/`
- **Models**: `~/farmland_models/`
- **Logs**: `~/farmland_ws/logs/`
- **Data**: `~/data/`

## Troubleshooting

### Common Issues

1. **"No GPU detected"**: Check `nvidia-smi`, restart instance if needed
2. **"ROS2 command not found"**: Source the environment files
3. **"Cannot connect to AirSim"**: Check if simulation is running
4. **"Out of memory"**: Reduce batch sizes in config files

### Performance Tips

- Monitor GPU memory with `nvidia-smi`
- Use `htop` to monitor CPU usage
- Check disk space with `df -h`
- Reduce image resolution if processing is slow

## Support

- Check logs in `~/farmland_ws/logs/`
- GPU issues: `dmesg | grep -i nvidia`
- ROS2 issues: `ros2 doctor`

## Cleanup

To free up space:
```bash
# Clean build files
cd ~/farmland_ws && rm -rf build/ install/ log/

# Clean Docker containers (if any)
docker system prune -af

# Clean pip cache
pip3 cache purge
```
EOF

    log_success "Documentation created"
}

# Main installation function
main() {
    log_info "Starting AirSim Farmland installation on Vast.ai..."
    log_info "This process will take 30-60 minutes depending on your instance."

    # Installation steps
    check_environment
    update_system
    install_cuda
    install_ros2
    install_python_packages
    install_airsim
    setup_unreal_engine
    setup_workspace
    download_models
    setup_desktop
    configure_airsim
    create_scripts
    optimize_system
    create_documentation

    log_success "Installation completed successfully!"
    echo
    echo "========================================"
    echo "  AirSim Farmland Setup Complete!"
    echo "========================================"
    echo
    echo "Next steps:"
    echo "1. Reboot the instance to ensure all changes take effect"
    echo "2. Run './launch_farmland.sh' to start the system"
    echo "3. Access GUI at http://localhost:8080/vnc.html"
    echo "4. Read ~/README_VASTAI.md for usage instructions"
    echo
    echo "Useful commands:"
    echo "- ./check_status.sh    # Check system status"
    echo "- ./launch_farmland.sh # Launch the system"
    echo
    echo "Have a great time researching! 🌾🚁"
}

# Run main function
main "$@"