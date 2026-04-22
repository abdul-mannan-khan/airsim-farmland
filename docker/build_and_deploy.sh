#!/bin/bash

# AirSim Farmland Docker Build and Deploy Script
# Builds, tests, and pushes the Docker container to registries

set -e

# Colors for output
GREEN='\033[0;32m'
BLUE='\033[0;34m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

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
IMAGE_NAME="airsim-farmland"
TAG="latest"
REGISTRY_USER=${DOCKER_USER:-"your-username"}  # Set your Docker Hub username
GITHUB_REPO=${GITHUB_REPO:-"your-username/airsim-farmland"}  # Set your GitHub repo

print_header() {
    echo -e "${GREEN}"
    cat << "EOF"
╔═══════════════════════════════════════════════════════════════╗
║                                                               ║
║   🐳 AirSim Farmland Docker Build & Deploy System 🌾        ║
║                                                               ║
║   Building production-ready container for cloud deployment   ║
║                                                               ║
╚═══════════════════════════════════════════════════════════════╝
EOF
    echo -e "${NC}"
}

# Check prerequisites
check_prerequisites() {
    log_info "Checking prerequisites..."

    # Check Docker
    if ! command -v docker &> /dev/null; then
        log_error "Docker not found. Please install Docker first."
        exit 1
    fi

    # Check Docker Compose
    if ! command -v docker-compose &> /dev/null && ! docker compose version &> /dev/null; then
        log_warning "Docker Compose not found. Some features may not work."
    fi

    # Check for NVIDIA Docker support
    if ! docker run --rm --gpus all nvidia/cuda:11.8-base nvidia-smi &> /dev/null; then
        log_warning "NVIDIA Docker support not detected. GPU features may not work."
    fi

    log_success "Prerequisites check completed"
}

# Build the Docker image
build_image() {
    log_info "Building Docker image: ${IMAGE_NAME}:${TAG}"

    # Build with BuildKit for better performance
    export DOCKER_BUILDKIT=1

    # Build the image
    docker build \
        --tag ${IMAGE_NAME}:${TAG} \
        --tag ${IMAGE_NAME}:$(date +%Y%m%d) \
        --build-arg BUILDKIT_INLINE_CACHE=1 \
        --progress=plain \
        .

    if [ $? -eq 0 ]; then
        log_success "Docker image built successfully"
    else
        log_error "Docker build failed"
        exit 1
    fi

    # Show image info
    echo ""
    log_info "Image details:"
    docker images ${IMAGE_NAME}:${TAG}
}

# Test the Docker image
test_image() {
    log_info "Testing Docker image..."

    # Test basic container startup
    log_info "Testing container startup..."
    CONTAINER_ID=$(docker run -d \
        --name ${IMAGE_NAME}_test \
        --rm \
        -p 8081:8080 \
        ${IMAGE_NAME}:${TAG} \
        /bin/bash -c "sleep 30")

    # Wait for container to initialize
    sleep 10

    # Check if container is running
    if docker ps | grep ${IMAGE_NAME}_test > /dev/null; then
        log_success "Container startup test passed"

        # Test ROS2 installation
        log_info "Testing ROS2 installation..."
        if docker exec ${CONTAINER_ID} /bin/bash -c "source /opt/ros/humble/setup.bash && ros2 --help" > /dev/null; then
            log_success "ROS2 test passed"
        else
            log_error "ROS2 test failed"
        fi

        # Test Python packages
        log_info "Testing Python packages..."
        if docker exec ${CONTAINER_ID} python3 -c "import torch, cv2, numpy; print('ML packages OK')" > /dev/null; then
            log_success "Python packages test passed"
        else
            log_error "Python packages test failed"
        fi

    else
        log_error "Container startup test failed"
        docker logs ${IMAGE_NAME}_test
        exit 1
    fi

    # Cleanup test container
    docker stop ${CONTAINER_ID} > /dev/null
    log_success "Image testing completed"
}

# Tag and push to Docker Hub
push_to_dockerhub() {
    log_info "Pushing to Docker Hub..."

    # Check if logged in
    if ! docker info | grep -q "Username"; then
        log_warning "Not logged into Docker Hub. Please run: docker login"
        return 1
    fi

    # Tag for Docker Hub
    docker tag ${IMAGE_NAME}:${TAG} ${REGISTRY_USER}/${IMAGE_NAME}:${TAG}
    docker tag ${IMAGE_NAME}:${TAG} ${REGISTRY_USER}/${IMAGE_NAME}:$(date +%Y%m%d)

    # Push to Docker Hub
    docker push ${REGISTRY_USER}/${IMAGE_NAME}:${TAG}
    docker push ${REGISTRY_USER}/${IMAGE_NAME}:$(date +%Y%m%d)

    log_success "Pushed to Docker Hub: ${REGISTRY_USER}/${IMAGE_NAME}:${TAG}"
}

# Create GitHub package
push_to_github() {
    log_info "Pushing to GitHub Container Registry..."

    # Tag for GitHub
    docker tag ${IMAGE_NAME}:${TAG} ghcr.io/${GITHUB_REPO}:${TAG}
    docker tag ${IMAGE_NAME}:${TAG} ghcr.io/${GITHUB_REPO}:$(date +%Y%m%d)

    # Push to GitHub (requires: echo $GITHUB_TOKEN | docker login ghcr.io -u USERNAME --password-stdin)
    if docker push ghcr.io/${GITHUB_REPO}:${TAG} > /dev/null 2>&1; then
        docker push ghcr.io/${GITHUB_REPO}:$(date +%Y%m%d)
        log_success "Pushed to GitHub: ghcr.io/${GITHUB_REPO}:${TAG}"
    else
        log_warning "GitHub push failed. Make sure you're logged in with: echo \$GITHUB_TOKEN | docker login ghcr.io -u USERNAME --password-stdin"
    fi
}

# Generate deployment instructions
generate_deployment_instructions() {
    log_info "Generating deployment instructions..."

    cat > deployment_instructions.md << EOF
# AirSim Farmland Docker Deployment

## Quick Start

### 1. Run on Vast.ai
\`\`\`bash
# Search for GPU instance
vastai search offers 'gpu_ram >= 10 ram >= 32' --order-by=-score

# Create instance
vastai create instance <INSTANCE_ID> --image ${REGISTRY_USER}/${IMAGE_NAME}:${TAG}

# Or run manually on any GPU instance:
docker run -d \\
  --runtime=nvidia \\
  --name airsim_farmland \\
  -p 8080:8080 \\
  -p 5900:5900 \\
  -p 41451:41451 \\
  ${REGISTRY_USER}/${IMAGE_NAME}:${TAG}
\`\`\`

### 2. Access the System
- **Web Interface**: http://\<instance-ip\>:8080/vnc.html
- **Password**: farmland123
- **VNC Direct**: \<instance-ip\>:5900

### 3. Run Demonstrations
\`\`\`bash
# Inside the container
python3 /workspace/demo_farmland_system.py --auto

# Or use docker exec
docker exec -it airsim_farmland python3 /workspace/demo_farmland_system.py --auto
\`\`\`

## Advanced Usage

### With Docker Compose
\`\`\`bash
curl -o docker-compose.yml https://raw.githubusercontent.com/${GITHUB_REPO}/main/docker-compose.yml
docker-compose up -d
\`\`\`

### Custom Configuration
\`\`\`bash
# Mount custom configuration
docker run -d \\
  --runtime=nvidia \\
  -v /path/to/config:/workspace/config \\
  -v /path/to/data:/workspace/data \\
  ${REGISTRY_USER}/${IMAGE_NAME}:${TAG}
\`\`\`

## Monitoring
\`\`\`bash
# Check container status
docker logs airsim_farmland

# Monitor ROS2 topics
docker exec airsim_farmland ros2 topic list
docker exec airsim_farmland ros2 topic echo /farmland_drone_1/crop_health_assessment
\`\`\`

## Research Mode
\`\`\`bash
# Enable comprehensive logging
docker run -d \\
  --runtime=nvidia \\
  -e ENABLE_RESEARCH_MODE=true \\
  -v /path/to/results:/workspace/results \\
  ${REGISTRY_USER}/${IMAGE_NAME}:${TAG}
\`\`\`
EOF

    log_success "Deployment instructions saved to: deployment_instructions.md"
}

# Create Vast.ai specific launcher
create_vastai_launcher() {
    log_info "Creating Vast.ai launcher script..."

    cat > launch_on_vastai.sh << 'EOF'
#!/bin/bash

# AirSim Farmland Vast.ai Launcher
# Automatically deploys the system on a Vast.ai GPU instance

set -e

DOCKER_IMAGE="$REGISTRY_USER/$IMAGE_NAME:$TAG"
INSTANCE_TYPE="RTX3080"  # Adjust as needed

echo "🌾 AirSim Farmland Vast.ai Deployment"
echo "====================================="

# Check if vastai CLI is installed
if ! command -v vastai &> /dev/null; then
    echo "Installing Vast.ai CLI..."
    pip3 install vastai
fi

echo "🔍 Searching for suitable GPU instances..."
vastai search offers "gpu_name=${INSTANCE_TYPE} ram >= 32 inet_down >= 100" --order-by=-score

echo ""
read -p "Enter instance ID to use: " INSTANCE_ID

echo "🚀 Creating instance with AirSim Farmland..."
vastai create instance $INSTANCE_ID \
    --image $DOCKER_IMAGE \
    --disk 100 \
    --ssh \
    --jupyter \
    --args "-p 8080:8080 -p 5900:5900 -p 41451:41451"

echo ""
echo "✅ Instance created! Getting connection details..."
vastai show instances

echo ""
echo "📋 Next steps:"
echo "1. Wait 5-10 minutes for system to initialize"
echo "2. Access web interface at: http://<instance-ip>:8080/vnc.html"
echo "3. Password: farmland123"
echo "4. Run demos inside the interface"

echo ""
echo "🎯 Quick commands:"
echo "vastai ssh <instance-id>  # SSH to instance"
echo "vastai stop <instance-id> # Stop instance"
echo "vastai destroy <instance-id> # Destroy instance"
EOF

    chmod +x launch_on_vastai.sh
    log_success "Vast.ai launcher created: launch_on_vastai.sh"
}

# Main execution
main() {
    print_header

    # Parse command line arguments
    BUILD=true
    TEST=true
    PUSH_DOCKER=false
    PUSH_GITHUB=false

    while [[ $# -gt 0 ]]; do
        case $1 in
            --no-build)
                BUILD=false
                shift
                ;;
            --no-test)
                TEST=false
                shift
                ;;
            --push-docker)
                PUSH_DOCKER=true
                shift
                ;;
            --push-github)
                PUSH_GITHUB=true
                shift
                ;;
            --push-all)
                PUSH_DOCKER=true
                PUSH_GITHUB=true
                shift
                ;;
            --help)
                echo "AirSim Farmland Docker Build Script"
                echo ""
                echo "Usage: $0 [OPTIONS]"
                echo ""
                echo "Options:"
                echo "  --no-build      Skip building the image"
                echo "  --no-test       Skip testing the image"
                echo "  --push-docker   Push to Docker Hub"
                echo "  --push-github   Push to GitHub Container Registry"
                echo "  --push-all      Push to both registries"
                echo "  --help          Show this help"
                exit 0
                ;;
            *)
                log_error "Unknown option: $1"
                exit 1
                ;;
        esac
    done

    # Execute steps
    check_prerequisites

    if [ "$BUILD" = true ]; then
        build_image
    fi

    if [ "$TEST" = true ]; then
        test_image
    fi

    if [ "$PUSH_DOCKER" = true ]; then
        push_to_dockerhub
    fi

    if [ "$PUSH_GITHUB" = true ]; then
        push_to_github
    fi

    generate_deployment_instructions
    create_vastai_launcher

    echo ""
    log_success "🎉 Docker build and deployment preparation completed!"
    echo ""
    echo "📋 Next steps:"
    echo "1. Test locally: docker run -d -p 8080:8080 ${IMAGE_NAME}:${TAG}"
    echo "2. Push to registry: $0 --push-all"
    echo "3. Deploy on Vast.ai: ./launch_on_vastai.sh"
    echo ""
    echo "📁 Generated files:"
    echo "   - deployment_instructions.md"
    echo "   - launch_on_vastai.sh"
}

# Run main function
main "$@"