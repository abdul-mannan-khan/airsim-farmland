# Getting Started with AirSim Farmland System

This guide will walk you through setting up and running the autonomous crop monitoring and precision spraying system step by step.

## 🚀 Quick Deployment Options

### Option 1: Local Development Setup
### Option 2: Vast.ai Cloud Deployment (Recommended for Research)
### Option 3: Docker Container (Coming Soon)

---

## 🌟 Option 1: Local Development Setup

### Step 1: Install Dependencies

```bash
# Update system
sudo apt update && sudo apt upgrade -y

# Install ROS2 Humble (if not already installed)
sudo apt install software-properties-common
sudo add-apt-repository universe
sudo apt update && sudo apt install curl gnupg lsb-release

curl -sSL https://raw.githubusercontent.com/ros/rosdistro/master/ros.key | sudo apt-key add -
sudo sh -c 'echo "deb http://packages.ros.org/ros2/ubuntu $(lsb_release -cs) main" > /etc/apt/sources.list.d/ros2-latest.list'

sudo apt update
sudo apt install ros-humble-desktop ros-humble-cv-bridge python3-colcon-common-extensions

# Install Python dependencies
pip3 install numpy opencv-python torch torchvision airsim onnxruntime
```

### Step 2: Build the Project

```bash
# Navigate to your workspace
cd ~/ros2_ws

# Source ROS2
source /opt/ros/humble/setup.bash

# Build the farmland package
colcon build --packages-select airsim_farmland

# Source the workspace
source install/setup.bash
```

### Step 3: Test the Build

```bash
# Test that the package is properly built
ros2 pkg list | grep airsim_farmland

# Check available launch files
ros2 pkg executables airsim_farmland
```

---

## ☁️ Option 2: Vast.ai Cloud Deployment (Recommended)

### Step 1: Create Vast.ai Account

1. Go to [vast.ai](https://vast.ai) and create account
2. Add payment method
3. Generate SSH key pair if you don't have one

### Step 2: Search and Create Instance

```bash
# Install vast CLI (optional)
pip3 install vastai

# Search for suitable instances (RTX 3080+ recommended)
vastai search offers 'gpu_ram >= 10 ram >= 32 inet_down >= 100' --order-by=-score

# Create instance (replace <instance_id> with your chosen instance)
vastai create instance <instance_id> \
  --image nvidia/cuda:11.8-devel-ubuntu20.04 \
  --disk 200 \
  --ssh
```

### Step 3: Connect and Setup

```bash
# Get connection details
vastai show instances

# Connect to instance (replace with your SSH details)
ssh -p <port> root@<ip_address>

# Download and run our setup script
wget https://raw.githubusercontent.com/your-repo/airsim_farmland/main/scripts/setup_vastai_environment.sh
chmod +x setup_vastai_environment.sh
./setup_vastai_environment.sh
```

The setup script will automatically:
- Install all dependencies
- Setup ROS2 Humble
- Build AirSim
- Configure the environment
- Download pre-trained models
- Setup remote desktop access

### Step 4: Access the System

Once setup completes:

```bash
# Launch the farmland system
./launch_farmland.sh

# Access GUI (open in browser)
http://<instance_ip>:8080/vnc.html
# Password: farmland123
```

---

## 🧪 Testing and Validation

### Step 1: Basic System Test

```bash
# Terminal 1: Launch core system
ros2 launch airsim_farmland farmland_monitor.launch.py use_simulation:=true

# Terminal 2: Check system health
ros2 topic list | grep farmland
ros2 node list | grep farmland

# Terminal 3: Monitor crop health detection
ros2 topic echo /farmland_drone_1/crop_health_assessment
```

### Step 2: Run Sample Crop Analysis

```bash
# Start the crop health analyzer
ros2 run airsim_farmland crop_health_analyzer.py

# In another terminal, check the analysis output
ros2 topic echo /farmland_drone_1/crop_health_assessment --once
```

### Step 3: Test Spray Optimization

```bash
# Generate a spray plan based on detected health issues
ros2 service call /farmland_drone_1/generate_spray_plan airsim_farmland/srv/GenerateSprayPlan "{optimize_for_time: true, weather_dependent: true}"

# Monitor spray plan generation
ros2 topic echo /farmland_drone_1/spray_plan --once
```

### Step 4: Visualization

```bash
# Launch RViz for visualization
ros2 run rviz2 rviz2 -d src/airsim_farmland/config/farmland_monitor.rviz

# The visualization will show:
# - Detected crop areas
# - Health status color coding
# - Planned spray patterns
# - Flight paths
```

---

## 🔬 Research Experiments

### Experiment 1: Disease Detection Accuracy Test

```bash
# Generate test scenarios
cd ~/ros2_ws/src/airsim_farmland/config
python3 environment_generator.py

# Run analysis on generated scenarios
ros2 run airsim_farmland data_processor.py \
  --mode accuracy_test \
  --scenarios scenarios/ \
  --output results/accuracy_test/
```

### Experiment 2: Chemical Usage Optimization

```bash
# Run optimization comparison
ros2 run airsim_farmland spray_optimizer.py \
  --mode comparison \
  --traditional-method broadcast \
  --precision-method optimized \
  --output results/chemical_usage/
```

### Experiment 3: Path Planning Efficiency

```bash
# Test different path planning algorithms
ros2 launch airsim_farmland farmland_monitor.launch.py \
  path_algorithm:=genetic \
  log_performance:=true

# Compare with greedy approach
ros2 launch airsim_farmland farmland_monitor.launch.py \
  path_algorithm:=greedy \
  log_performance:=true
```

---

## 📊 Performance Monitoring

### Real-time System Monitoring

```bash
# Monitor system performance
htop                    # CPU usage
nvidia-smi -l 1        # GPU usage
ros2 topic hz /farmland_drone_1/crop_health_assessment  # Processing rate

# Check system logs
ros2 log list
ros2 log show /farmland_monitor
```

### Data Collection for Research

```bash
# Enable comprehensive logging
ros2 launch airsim_farmland farmland_monitor.launch.py \
  enable_data_logging:=true \
  log_directory:=/data/experiment_$(date +%Y%m%d_%H%M%S) \
  log_images:=true \
  log_health_data:=true \
  log_spray_commands:=true
```

---

## 🛠️ Customization and Development

### Adding New Crop Types

1. **Update crop database**:
```python
# Edit scripts/crop_health_analyzer.py
self.crop_types = {
    'your_new_crop': {
        'growth_stages': ['stage1', 'stage2', 'stage3'],
        'common_diseases': ['disease1', 'disease2'],
        'optimal_temp': (min_temp, max_temp),
        'water_needs': 'high/medium/low'
    }
}
```

2. **Train custom model**:
```bash
ros2 run airsim_farmland ml_trainer.py \
  --crop-type your_new_crop \
  --training-data /path/to/data \
  --epochs 100
```

### Modifying Detection Algorithms

```bash
# Edit the main detection algorithm
nano src/airsim_farmland/scripts/crop_health_analyzer.py

# Rebuild after changes
cd ~/ros2_ws
colcon build --packages-select airsim_farmland
source install/setup.bash
```

### Creating Custom Environments

```bash
# Generate custom farm scenarios
cd src/airsim_farmland/config
python3 environment_generator.py

# Edit the generated YAML files to customize
# Then convert to AirSim format
```

---

## 📈 Research Data Analysis

### Generating Research Plots

```bash
# Analyze collected data and generate plots
ros2 run airsim_farmland results_visualizer.py \
  --data-directory /data/your_experiment \
  --generate-plots \
  --output-directory /results/plots/

# This generates:
# - Detection accuracy plots
# - Chemical usage comparisons
# - Path efficiency analysis
# - Environmental impact charts
```

### Statistical Analysis

```bash
# Run statistical analysis on experimental data
ros2 run airsim_farmland data_processor.py \
  --mode statistical_analysis \
  --input /data/experiments/ \
  --output /results/statistics.json
```

---

## 🚨 Troubleshooting

### Common Issues and Solutions

**Issue: "No GPU detected"**
```bash
# Check GPU status
nvidia-smi

# If using Vast.ai, restart instance
vastai restart instance <id>
```

**Issue: "ROS2 command not found"**
```bash
# Source ROS2 environment
source /opt/ros/humble/setup.bash
source ~/ros2_ws/install/setup.bash

# Add to .bashrc for permanent fix
echo "source /opt/ros/humble/setup.bash" >> ~/.bashrc
echo "source ~/ros2_ws/install/setup.bash" >> ~/.bashrc
```

**Issue: "Cannot connect to AirSim"**
```bash
# Check if AirSim is running
ps aux | grep AirSim

# Check port availability
netstat -tulpn | grep 41451

# Restart AirSim interface
ros2 service call /farmland_drone_1/restart_airsim std_srvs/srv/Empty
```

**Issue: "Out of memory"**
```bash
# Reduce batch sizes in config
nano config/farmland_monitor.yaml
# Set smaller batch_size and reduce image resolution

# Monitor memory usage
free -h
nvidia-smi
```

### Performance Optimization

**For better performance:**

1. **Reduce image resolution**:
```yaml
image_processing:
  target_resolution_width: 640  # Instead of 1024
  target_resolution_height: 480  # Instead of 768
```

2. **Use CPU for inference if GPU memory is limited**:
```yaml
performance:
  ml_inference_device: "cpu"
```

3. **Disable visualization for headless operation**:
```bash
ros2 launch airsim_farmland farmland_monitor.launch.py enable_rviz:=false
```

---

## 📚 Next Steps for Research

### 1. Collect Ground Truth Data
- Set up controlled experiments with known disease patterns
- Manually annotate crop health for validation
- Create datasets for specific crop types

### 2. Develop Custom Models
- Train disease-specific classification models
- Implement transfer learning for new environments
- Optimize models for edge deployment

### 3. Field Validation
- Test system in real agricultural environments
- Validate against traditional scouting methods
- Measure actual yield improvements

### 4. Publication Preparation
- Use provided research paper template
- Analyze collected experimental data
- Generate publication-quality figures and statistics

---

## 🤝 Community and Support

- **GitHub Issues**: Report bugs and request features
- **Discussions**: Join community discussions about agricultural AI
- **Documentation**: Comprehensive docs at project website
- **Research Collaboration**: Contact for academic partnerships

---

**Ready to revolutionize agriculture with AI! 🌾🚁**