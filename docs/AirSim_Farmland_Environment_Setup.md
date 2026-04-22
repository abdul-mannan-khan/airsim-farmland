# AirSim Farmland Environment Setup Guide

This guide provides step-by-step instructions for setting up a realistic farmland environment in AirSim for autonomous crop monitoring and precision spraying research.

## Table of Contents
1. [Prerequisites](#prerequisites)
2. [Unreal Engine Setup](#unreal-engine-setup)
3. [AirSim Installation](#airsim-installation)
4. [Farmland Environment Creation](#farmland-environment-creation)
5. [Vast.ai Cloud Setup](#vastai-cloud-setup)
6. [Configuration](#configuration)
7. [Running the Simulation](#running-the-simulation)
8. [Troubleshooting](#troubleshooting)

## Prerequisites

### System Requirements
- **GPU**: NVIDIA GTX 1070 or better (RTX 3070+ recommended for cloud instances)
- **RAM**: 16GB minimum, 32GB recommended
- **Storage**: 100GB+ free space
- **OS**: Ubuntu 20.04/22.04 LTS or Windows 10/11

### Software Requirements
- Unreal Engine 4.27 or 5.0+
- Python 3.8+
- ROS2 Humble/Iron
- Git
- CMake 3.16+

## Unreal Engine Setup

### 1. Install Unreal Engine

#### For Ubuntu:
```bash
# Install dependencies
sudo apt-get update
sudo apt-get install build-essential clang mono-mcs mono-devel mono-xbuild git

# Clone and build Unreal Engine (this takes 2-3 hours)
git clone -b 4.27 https://github.com/EpicGames/UnrealEngine.git
cd UnrealEngine
./Setup.sh
./GenerateProjectFiles.sh
make -j$(nproc)
```

#### For Windows:
1. Download Unreal Engine from Epic Games Launcher
2. Install Unreal Engine 4.27 or later

### 2. Verify Installation
```bash
# Test Unreal Engine
./Engine/Binaries/Linux/UE4Editor
```

## AirSim Installation

### 1. Clone AirSim Repository
```bash
git clone https://github.com/Microsoft/AirSim.git
cd AirSim
```

### 2. Build AirSim
```bash
# Ubuntu
./setup.sh
./build.sh

# Build ROS2 wrapper
cd ros2
colcon build --packages-select airsim_interfaces airsim_ros_pkgs
```

### 3. Install Python Client
```bash
pip install msgpack-rpc-python
pip install airsim
```

## Farmland Environment Creation

### 1. Download Base Environment

We'll use the "LandscapeMountains" environment as a base and modify it for farmland:

```bash
# Download environment (example)
wget https://github.com/Microsoft/AirSim/releases/download/v1.8.1-linux/LandscapeMountains.zip
unzip LandscapeMountains.zip
```

### 2. Custom Farmland Environment

For a more realistic farmland, we'll create a custom Unreal project:

```bash
cd /path/to/UnrealEngine
./Engine/Binaries/Linux/UE4Editor
```

#### Create New Project:
1. Click "New Project"
2. Select "Landscape" template
3. Name it "FarmlandSimulation"
4. Set location and create

#### Configure Landscape:
1. **Terrain Setup**:
   - Size: 8129x8129 (large farm area)
   - Scale: Z=100, XY=100
   - Material: Create farmland material with soil textures

2. **Add Farmland Features**:
   ```cpp
   // Landscape layers for different crops
   - Corn fields (regular grid pattern)
   - Wheat fields (different texture)
   - Soybean fields
   - Fallow areas
   - Farm roads
   - Irrigation channels
   ```

3. **Crop Modeling**:
   - Create crop assets using Unreal's foliage system
   - Different growth stages (healthy, diseased, stressed)
   - Seasonal variations

### 3. Environment Assets

#### Crop Models
Create different crop health states:

```
Assets/
├── Crops/
│   ├── Corn/
│   │   ├── Healthy/
│   │   ├── Diseased/
│   │   ├── PestDamage/
│   │   └── NutrientDeficient/
│   ├── Wheat/
│   └── Soybean/
├── Infrastructure/
│   ├── FarmBuildings/
│   ├── IrrigationSystems/
│   └── Roads/
└── Environment/
    ├── Soil/
    ├── Weather/
    └── Lighting/
```

#### Material Creation
```cpp
// Crop health materials (Unreal Material Editor)
HealthyCrop:
- Base Color: RGB(34, 139, 34)  // Forest green
- Roughness: 0.8
- Normal map for texture

DiseasedCrop:
- Base Color: RGB(255, 255, 0)  // Yellow
- Roughness: 0.9
- Spot patterns for disease visualization

StressedCrop:
- Base Color: RGB(139, 69, 19)  // Brown
- Roughness: 1.0
- Wilted appearance
```

### 4. AirSim Integration

#### Add AirSim to Project
1. Copy AirSim plugin to project:
   ```bash
   cp -r AirSim/Unreal/Plugins/AirSim /path/to/FarmlandSimulation/Plugins/
   ```

2. Edit `FarmlandSimulation.uproject`:
   ```json
   {
     "Plugins": [
       {
         "Name": "AirSim",
         "Enabled": true
       }
     ]
   }
   ```

3. Regenerate project files:
   ```bash
   ./GenerateProjectFiles.sh FarmlandSimulation.uproject
   ```

## Vast.ai Cloud Setup

### 1. Account Setup
1. Create account at [vast.ai](https://vast.ai)
2. Add payment method
3. Generate SSH keys

### 2. Instance Selection

#### Recommended Specifications:
```
GPU: RTX 3080/3090/4080/4090
RAM: 32GB+
Storage: 200GB+ NVMe SSD
Bandwidth: 100 Mbps+
```

#### Search Command:
```bash
# Search for suitable instances
vastai search offers 'gpu_ram >= 10 ram >= 32 inet_down >= 100' --order-by=-score
```

### 3. Instance Creation

#### Launch Instance:
```bash
# Create instance with Ubuntu 20.04
vastai create instance <instance_id> \
  --image nvidia/cuda:11.8-devel-ubuntu20.04 \
  --disk 200 \
  --ssh
```

#### Setup Script for Vast.ai:
```bash
#!/bin/bash
# save as setup_farmland_env.sh

# Update system
sudo apt-get update && sudo apt-get upgrade -y

# Install dependencies
sudo apt-get install -y \
  build-essential \
  clang \
  git \
  wget \
  curl \
  python3-pip \
  cmake \
  ninja-build

# Install ROS2 Humble
curl -sSL https://raw.githubusercontent.com/ros/rosdistro/master/ros.key | sudo apt-key add -
sudo sh -c 'echo "deb http://packages.ros.org/ros2/ubuntu focal main" > /etc/apt/sources.list.d/ros2-latest.list'
sudo apt update
sudo apt install -y ros-humble-desktop

# Install Unreal Engine (if needed)
# ... (Unreal installation steps)

# Clone and build AirSim
git clone https://github.com/Microsoft/AirSim.git
cd AirSim
./setup.sh
./build.sh

# Setup ROS2 workspace
mkdir -p ~/farmland_ws/src
cd ~/farmland_ws/src
git clone <your-farmland-project-repo>
cd ~/farmland_ws
colcon build

# Install Python dependencies
pip3 install \
  airsim \
  opencv-python \
  numpy \
  torch \
  torchvision \
  onnxruntime-gpu
```

### 4. Environment Transfer

#### Upload Environment to Instance:
```bash
# Compress environment
tar -czf FarmlandSimulation.tar.gz FarmlandSimulation/

# Upload to vast.ai instance
scp -P <ssh_port> FarmlandSimulation.tar.gz root@<instance_ip>:~/

# On instance: extract and setup
ssh -p <ssh_port> root@<instance_ip>
tar -xzf FarmlandSimulation.tar.gz
cd FarmlandSimulation
```

## Configuration

### 1. AirSim Settings

Create `~/Documents/AirSim/settings.json`:

```json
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
        },
        "Multispectral": {
          "CaptureSettings": [
            {
              "ImageType": 1,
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
          "Enabled": true,
          "EphTimeConstant": 0.9,
          "EpvTimeConstant": 0.9
        },
        "Magnetometer": {
          "SensorType": 4,
          "Enabled": true,
          "NoiseSigma": 0.005,
          "ScaleFactor": 1.0,
          "NoiseBias": 0.0
        },
        "Barometer": {
          "SensorType": 5,
          "Enabled": true,
          "ReferenceTemperature": 15.0,
          "PressureFactorSigma": 0.0001825,
          "PressureFactorTau": 3600.0,
          "UncorrelatedNoiseSigma": 2.7,
          "UpdateLatency": 0.0,
          "UpdateFrequency": 50
        }
      }
    }
  },
  
  "Weather": {
    "WeatherEnabled": true,
    "Rain": 0.0,
    "Snow": 0.0,
    "MapRange": 0.5,
    "WindSpeed": 2.0,
    "WindDirection": 0.0
  },
  
  "TimeOfDay": {
    "Enabled": true,
    "StartDateTime": "2023-06-15 10:00:00",
    "CelestialClockSpeed": 1
  },
  
  "Recording": {
    "RecordOnMove": false,
    "RecordInterval": 0.05
  }
}
```

### 2. ROS2 Configuration

Update launch file parameters in `farmland_monitor.yaml`:

```yaml
# AirSim connection
airsim:
  ip: "127.0.0.1"
  port: 41451
  vehicle_name: "FarmlandDrone"

# Simulation parameters
simulation:
  enable_weather: true
  enable_time_progression: true
  season: "summer"  # spring, summer, fall, winter
  crop_growth_stage: "mature"  # seedling, young, mature, harvest
```

## Running the Simulation

### 1. Start AirSim Environment

```bash
# Launch Unreal environment
cd FarmlandSimulation
./FarmlandSimulation.sh -windowed -ResX=1920 -ResY=1080
```

### 2. Launch ROS2 System

```bash
# Terminal 1: Source ROS2 and launch
source /opt/ros/humble/setup.bash
source ~/farmland_ws/install/setup.bash
ros2 launch airsim_farmland farmland_monitor.launch.py

# Terminal 2: Start analysis
ros2 run airsim_farmland crop_health_analyzer.py

# Terminal 3: Visualization
ros2 run rviz2 rviz2 -d ~/farmland_ws/src/airsim_farmland/config/farmland_monitor.rviz
```

### 3. Mission Planning

```python
# Example mission script
import airsim
import rclpy

# Connect to AirSim
client = airsim.MultirotorClient()
client.confirmConnection()
client.enableApiControl(True)
client.armDisarm(True)

# Takeoff
client.takeoffAsync().join()

# Survey pattern over farmland
waypoints = [
    (0, 0, 30),      # Start position
    (100, 0, 30),    # First transect
    (100, 50, 30),   # Turn
    (0, 50, 30),     # Return transect
    # ... more waypoints
]

for waypoint in waypoints:
    client.moveToPositionAsync(waypoint[0], waypoint[1], waypoint[2], 5).join()
    # Capture images and analyze crops
    time.sleep(2)
```

## Research Data Collection

### 1. Data Logging Setup

```bash
# Create data directories
mkdir -p /data/farmland_experiment/{images,logs,results}

# Configure logging
export FARMLAND_DATA_DIR=/data/farmland_experiment
export FARMLAND_LOG_LEVEL=INFO
```

### 2. Experiment Protocols

#### Health Assessment Validation:
1. **Ground Truth Collection**:
   - Manual annotation of crop health
   - Known disease introduction
   - Growth stage documentation

2. **Algorithm Comparison**:
   - Traditional CV vs ML methods
   - Different lighting conditions
   - Various flight altitudes

3. **Spray Optimization**:
   - Coverage efficiency metrics
   - Chemical usage optimization
   - Weather condition impact

### 3. Data Analysis Pipeline

```python
# Example analysis script
def analyze_experiment_data():
    # Load collected data
    images = load_flight_images()
    health_data = load_health_assessments()
    spray_data = load_spray_commands()
    
    # Calculate metrics
    detection_accuracy = calculate_health_detection_accuracy()
    coverage_efficiency = calculate_spray_coverage()
    cost_effectiveness = calculate_treatment_costs()
    
    # Generate research plots
    generate_health_distribution_plots()
    generate_spray_pattern_analysis()
    generate_economic_analysis()
    
    return results
```

## Troubleshooting

### Common Issues

#### 1. Unreal Engine Crashes
```bash
# Check GPU memory
nvidia-smi

# Reduce graphics settings
./FarmlandSimulation.sh -windowed -ResX=1280 -ResY=720 -dx11
```

#### 2. AirSim Connection Issues
```bash
# Check AirSim status
netstat -tulpn | grep 41451

# Restart AirSim client
pkill -f AirSim
```

#### 3. ROS2 Communication Problems
```bash
# Check ROS2 domain
echo $ROS_DOMAIN_ID

# List active topics
ros2 topic list

# Monitor specific topic
ros2 topic echo /farmland_drone_1/crop_health_assessment
```

#### 4. GPU Memory Issues
```bash
# Monitor GPU usage
watch nvidia-smi

# Reduce batch sizes in ML models
# Modify analysis resolution in config
```

### Performance Optimization

#### 1. Graphics Settings
- Use lower resolution for training: 640x480
- Disable unnecessary visual effects
- Use DirectX 11 instead of 12

#### 2. Network Optimization
- Use local storage for large datasets
- Compress log files
- Stream only essential data

#### 3. Computation Optimization
- Use GPU for ML inference
- Parallel image processing
- Efficient memory management

## Next Steps

1. **Environment Enhancement**:
   - Add more crop varieties
   - Implement dynamic weather
   - Create seasonal progression

2. **Algorithm Development**:
   - Train custom disease detection models
   - Implement precision spraying algorithms
   - Develop path optimization

3. **Research Integration**:
   - Design controlled experiments
   - Collect ground truth data
   - Validate against real-world scenarios

This environment setup provides a solid foundation for agricultural drone research and development using AirSim simulation.