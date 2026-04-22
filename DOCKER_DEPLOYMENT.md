# 🐳 AirSim Farmland Docker Deployment Guide

Complete Docker-based deployment for autonomous crop monitoring and precision spraying research.

## 🚀 Quick Start

### Option 1: Pre-built Container (Recommended)
```bash
# Pull and run the pre-built container
docker run -d \
  --runtime=nvidia \
  --name airsim_farmland \
  -p 8080:8080 \
  -p 5900:5900 \
  -p 41451:41451 \
  ghcr.io/your-username/airsim-farmland:latest

# Access the system
# Web interface: http://localhost:8080/vnc.html (password: farmland123)
```

### Option 2: Build from Source
```bash
# Clone the repository
git clone https://github.com/your-username/airsim-farmland.git
cd airsim-farmland

# Build and run
chmod +x docker/build_and_deploy.sh
./docker/build_and_deploy.sh

# Test the container
docker run -d -p 8080:8080 airsim-farmland:latest
```

## 🌩️ Vast.ai Deployment (Cloud GPUs)

### Automated Deployment
```bash
# Download launcher script
curl -o launch_vastai.sh https://raw.githubusercontent.com/your-username/airsim-farmland/main/docker/launch_vastai.sh
chmod +x launch_vastai.sh

# Deploy automatically
./launch_vastai.sh
```

### Manual Deployment
```bash
# 1. Search for GPU instances
vastai search offers 'gpu_ram >= 10 ram >= 32 inet_down >= 100' --order-by=-score

# 2. Create instance with our container
vastai create instance <INSTANCE_ID> \
  --image ghcr.io/your-username/airsim-farmland:latest \
  --disk 100 \
  --ssh

# 3. Connect and access
vastai show instances
# Access web interface at: http://<instance-ip>:8080/vnc.html
```

## 🎮 Running Simulations

### Basic Demo
```bash
# Inside the container
docker exec -it airsim_farmland python3 /workspace/demo_farmland_system.py --auto

# Or via web interface at http://localhost:8080/vnc.html
```

### Recording Simulation Videos
```bash
# Record 60-second demo video
docker exec -it airsim_farmland python3 /workspace/record_simulation_video.py record 60

# Upload to Google Drive (requires setup)
docker exec -it airsim_farmland python3 /workspace/record_simulation_video.py upload /workspace/videos/demo.mp4
```

### Research Mode
```bash
# Enable comprehensive data logging
docker run -d \
  --runtime=nvidia \
  -e ENABLE_RESEARCH_MODE=true \
  -v $(pwd)/results:/workspace/results \
  ghcr.io/your-username/airsim-farmland:latest
```

## 🔧 Configuration

### Custom Configuration
```bash
# Mount custom config directory
docker run -d \
  --runtime=nvidia \
  -v $(pwd)/custom_config:/workspace/config \
  -v $(pwd)/custom_models:/workspace/models \
  ghcr.io/your-username/airsim-farmland:latest
```

### Environment Variables
```bash
docker run -d \
  --runtime=nvidia \
  -e ROS_DOMAIN_ID=42 \
  -e ENABLE_RESEARCH_MODE=true \
  -e LOG_LEVEL=DEBUG \
  ghcr.io/your-username/airsim-farmland:latest
```

### Using Docker Compose
```yaml
# docker-compose.yml
version: '3.8'
services:
  airsim-farmland:
    image: ghcr.io/your-username/airsim-farmland:latest
    runtime: nvidia
    ports:
      - "8080:8080"
      - "5900:5900" 
      - "41451:41451"
    volumes:
      - ./data:/workspace/data
      - ./results:/workspace/results
    environment:
      - NVIDIA_VISIBLE_DEVICES=all
      - ROS_DOMAIN_ID=42
```

```bash
# Run with compose
docker-compose up -d
```

## 📊 System Monitoring

### Container Health
```bash
# Check container status
docker logs airsim_farmland

# Monitor resource usage
docker stats airsim_farmland

# Access container shell
docker exec -it airsim_farmland /bin/bash
```

### ROS2 Monitoring
```bash
# List active nodes
docker exec airsim_farmland ros2 node list

# Monitor topics
docker exec airsim_farmland ros2 topic list
docker exec airsim_farmland ros2 topic echo /farmland_drone_1/crop_health_assessment

# Check system health
docker exec airsim_farmland python3 /workspace/test_system.py
```

### Performance Monitoring
```bash
# GPU utilization
nvidia-smi

# Container resources
docker exec airsim_farmland htop

# Network traffic
docker exec airsim_farmland netstat -tulpn
```

## 🎯 Research Workflows

### Data Collection
```bash
# Start data collection
docker exec -d airsim_farmland \
  ros2 launch src/airsim_farmland/launch/farmland_monitor.launch.py \
  enable_data_logging:=true \
  log_directory:=/workspace/data/experiment_$(date +%Y%m%d)

# Process collected data
docker exec airsim_farmland \
  python3 src/airsim_farmland/scripts/data_processor.py \
  --input-dir /workspace/data/experiment_20240414 \
  --output-dir /workspace/results/analysis
```

### Model Training
```bash
# Train custom crop health model
docker exec airsim_farmland \
  python3 src/airsim_farmland/scripts/ml_trainer.py \
  --crop-type corn \
  --data-dir /workspace/data/training \
  --epochs 100 \
  --output-model /workspace/models/corn_health.pth
```

### Video Generation
```bash
# Generate research video
docker exec airsim_farmland \
  python3 /workspace/record_simulation_video.py record 120

# Create publication-quality visualizations
docker exec airsim_farmland \
  python3 src/airsim_farmland/scripts/results_visualizer.py \
  --data-dir /workspace/results \
  --output-dir /workspace/plots \
  --format publication
```

## 🔐 Security and Access

### Authentication Setup
```bash
# Change VNC password
docker exec -it airsim_farmland vncpasswd

# Setup SSH access (for development)
docker exec -it airsim_farmland \
  /bin/bash -c "apt update && apt install -y openssh-server"
```

### Google Drive Integration
```bash
# Setup Google Drive credentials (one-time)
docker exec -it airsim_farmland \
  python3 -c "
from pydrive.auth import GoogleAuth
gauth = GoogleAuth()
gauth.LocalWebserverAuth()
gauth.SaveCredentialsFile('/workspace/.credentials/google_drive.json')
"
```

## 🚨 Troubleshooting

### Common Issues

**Container won't start:**
```bash
# Check NVIDIA Docker support
docker run --rm --gpus all nvidia/cuda:11.8-base nvidia-smi

# Check image integrity
docker inspect ghcr.io/your-username/airsim-farmland:latest
```

**No GPU access:**
```bash
# Install NVIDIA Container Toolkit
distribution=$(. /etc/os-release;echo $ID$VERSION_ID)
curl -s -L https://nvidia.github.io/nvidia-docker/gpgkey | sudo apt-key add -
curl -s -L https://nvidia.github.io/nvidia-docker/$distribution/nvidia-docker.list | sudo tee /etc/apt/sources.list.d/nvidia-docker.list
sudo apt-get update && sudo apt-get install -y nvidia-docker2
sudo systemctl restart docker
```

**ROS2 topics not publishing:**
```bash
# Check ROS2 domain
docker exec airsim_farmland printenv ROS_DOMAIN_ID

# Restart ROS2 nodes
docker exec airsim_farmland pkill -f ros2
docker exec airsim_farmland /workspace/launch_farmland.sh
```

**Web interface not accessible:**
```bash
# Check port mapping
docker port airsim_farmland

# Check VNC server
docker exec airsim_farmland ps aux | grep vnc

# Restart VNC
docker exec airsim_farmland pkill x11vnc
docker exec airsim_farmland x11vnc -forever -usepw -create -shared &
```

### Performance Optimization

**Reduce memory usage:**
```bash
# Use smaller batch sizes
docker run -d \
  -e CROP_DETECTION_BATCH_SIZE=2 \
  -e IMAGE_RESIZE_FACTOR=0.5 \
  ghcr.io/your-username/airsim-farmland:latest
```

**Improve GPU utilization:**
```bash
# Monitor GPU memory
docker exec airsim_farmland nvidia-smi -l 1

# Optimize CUDA settings
docker run -d \
  -e CUDA_VISIBLE_DEVICES=0 \
  -e PYTORCH_CUDA_ALLOC_CONF=max_split_size_mb:128 \
  ghcr.io/your-username/airsim-farmland:latest
```

## 📋 Container Specifications

### Base Image
- **CUDA**: 11.8-devel-ubuntu22.04
- **ROS2**: Humble Desktop
- **Python**: 3.10 with ML packages
- **AirSim**: Latest release with ROS2 wrapper

### Installed Packages
- **Computer Vision**: OpenCV, scikit-image
- **Machine Learning**: PyTorch, ONNX Runtime
- **Robotics**: ROS2, AirSim, navigation stack
- **Utilities**: VNC, noVNC, monitoring tools

### Port Mappings
- **8080**: noVNC web interface
- **5900**: VNC server
- **41451**: AirSim API
- **14551**: MAVLink (if needed)

### Volume Mounts
- **/workspace/data**: Experimental data
- **/workspace/results**: Analysis results
- **/workspace/models**: ML models
- **/workspace/videos**: Recorded videos

## 🎓 Educational Use

### Classroom Deployment
```bash
# Deploy for multiple students
for i in {1..10}; do
  docker run -d \
    --name farmland_student_$i \
    -p $((8080+i)):8080 \
    ghcr.io/your-username/airsim-farmland:latest
done
```

### Research Lab Setup
```bash
# Shared data volume
docker volume create farmland_shared_data

# Deploy with shared storage
docker run -d \
  --runtime=nvidia \
  -v farmland_shared_data:/workspace/shared \
  ghcr.io/your-username/airsim-farmland:latest
```

## 📈 Scaling and Production

### Multi-Instance Deployment
```bash
# Use Docker Swarm for scaling
docker swarm init
docker service create \
  --name farmland-cluster \
  --replicas 3 \
  --constraint 'node.labels.gpu==true' \
  ghcr.io/your-username/airsim-farmland:latest
```

### CI/CD Integration
```yaml
# GitHub Actions example
name: Deploy AirSim Farmland
on: [push]
jobs:
  deploy:
    runs-on: self-hosted
    steps:
      - name: Pull latest image
        run: docker pull ghcr.io/${{ github.repository }}:latest
      - name: Deploy container
        run: |
          docker stop airsim_farmland || true
          docker rm airsim_farmland || true
          docker run -d --name airsim_farmland ghcr.io/${{ github.repository }}:latest
```

---

## 🆘 Support

- **Documentation**: Full docs at [project website]
- **Issues**: Report at [GitHub Issues]
- **Community**: Join discussions at [GitHub Discussions]
- **Email**: research@farmland-airsim.org

---

**🌾 Happy farming with AI! 🚁**