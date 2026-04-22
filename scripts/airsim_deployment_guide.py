#!/usr/bin/env python3

"""
AirSim Farmland Deployment Guide
Complete setup and deployment instructions for AirSim simulation
"""

import os
import json
import subprocess
import sys
from pathlib import Path

class AirSimDeployment:
    """Handles AirSim deployment for farmland simulation"""

    def __init__(self):
        self.airsim_path = Path.home() / "Documents" / "AirSim"
        self.project_path = Path(__file__).parent.parent

    def setup_airsim_environment(self):
        """Setup AirSim configuration for farmland simulation"""

        print("🛩️ Setting up AirSim Farmland Environment")
        print("=" * 50)

        # Create AirSim directory if it doesn't exist
        self.airsim_path.mkdir(parents=True, exist_ok=True)

        # Copy settings file
        settings_source = self.project_path / "config" / "airsim_settings.json"
        settings_dest = self.airsim_path / "settings.json"

        if settings_source.exists():
            import shutil
            shutil.copy(settings_source, settings_dest)
            print(f"✅ AirSim settings configured: {settings_dest}")
        else:
            print(f"❌ Settings file not found: {settings_source}")
            return False

        return True

    def download_farmland_environment(self):
        """Instructions for downloading/creating farmland environment"""

        print("\n🌾 Farmland Environment Setup")
        print("=" * 50)

        print("📋 OPTION 1: Use Pre-built Environment")
        print("   Download from: https://github.com/Microsoft/AirSim/releases")
        print("   Recommended: LandscapeMountains or Neighborhood environments")
        print("   Extract to a dedicated folder (e.g., ~/AirSimEnvironments/)")

        print("\n📋 OPTION 2: Create Custom Farmland (Advanced)")
        print("   1. Install Unreal Engine 4.27")
        print("   2. Create new project with Landscape template")
        print("   3. Add AirSim plugin")
        print("   4. Design farmland with crop assets")
        print("   5. Package for distribution")

        print("\n📋 OPTION 3: Use Our Environment Generator")
        print("   Run: python3 config/environment_generator.py")
        print("   This creates realistic farm scenarios with disease patterns")

    def create_launch_script(self):
        """Create launch script for complete system"""

        launch_script = self.project_path / "launch_airsim_farmland.sh"

        script_content = """#!/bin/bash

# AirSim Farmland Complete Launch Script
# Launches AirSim environment + ROS2 system

set -e

echo "🌾 Starting AirSim Farmland System"
echo "=================================="

# Check if AirSim environment is specified
AIRSIM_ENV=${1:-"LandscapeMountains"}

# Colors for output
GREEN='\\033[0;32m'
BLUE='\\033[0;34m'
RED='\\033[0;31m'
NC='\\033[0m' # No Color

log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Function to check if AirSim is running
check_airsim() {
    if pgrep -f "$AIRSIM_ENV" > /dev/null; then
        return 0
    else
        return 1
    fi
}

# Launch AirSim environment
launch_airsim() {
    log_info "Launching AirSim environment: $AIRSIM_ENV"

    # Look for AirSim environment
    AIRSIM_PATHS=(
        "$HOME/Documents/AirSim/$AIRSIM_ENV"
        "$HOME/AirSimEnvironments/$AIRSIM_ENV"
        "$HOME/$AIRSIM_ENV"
        "/opt/airsim/$AIRSIM_ENV"
    )

    FOUND_ENV=""
    for path in "${AIRSIM_PATHS[@]}"; do
        if [ -d "$path" ] || [ -f "$path.exe" ] || [ -f "$path.sh" ]; then
            FOUND_ENV="$path"
            break
        fi
    done

    if [ -z "$FOUND_ENV" ]; then
        log_error "AirSim environment '$AIRSIM_ENV' not found!"
        log_info "Please download an AirSim environment or specify the correct path."
        log_info "Usage: $0 [path_to_airsim_environment]"
        exit 1
    fi

    log_info "Found AirSim environment at: $FOUND_ENV"

    # Launch based on file type
    if [ -f "$FOUND_ENV.exe" ]; then
        # Windows executable
        "$FOUND_ENV.exe" -windowed -ResX=1920 -ResY=1080 &
    elif [ -f "$FOUND_ENV.sh" ]; then
        # Linux executable script
        cd "$(dirname "$FOUND_ENV.sh")"
        ./"$(basename "$FOUND_ENV.sh")" -windowed -ResX=1920 -ResY=1080 &
    elif [ -f "$FOUND_ENV/LinuxNoEditor/$AIRSIM_ENV.sh" ]; then
        # Standard Linux build
        cd "$FOUND_ENV/LinuxNoEditor"
        ./"$AIRSIM_ENV.sh" -windowed -ResX=1920 -ResY=1080 &
    else
        log_error "Could not determine how to launch $FOUND_ENV"
        exit 1
    fi

    AIRSIM_PID=$!
    log_success "AirSim launched (PID: $AIRSIM_PID)"

    # Wait for AirSim to initialize
    log_info "Waiting for AirSim to initialize..."
    for i in {1..30}; do
        if check_airsim; then
            break
        fi
        sleep 2
        echo -n "."
    done
    echo ""

    if check_airsim; then
        log_success "AirSim is running and ready"
    else
        log_error "AirSim failed to start properly"
        exit 1
    fi
}

# Launch ROS2 system
launch_ros2_system() {
    log_info "Launching ROS2 Farmland System..."

    # Source ROS2
    source /opt/ros/humble/setup.bash
    source install/setup.bash

    # Launch main system
    log_info "Starting farmland monitor..."
    ros2 launch airsim_farmland farmland_monitor.launch.py &
    MONITOR_PID=$!

    sleep 3

    # Launch analyzers
    log_info "Starting crop health analyzer..."
    ros2 run airsim_farmland crop_health_analyzer.py &
    ANALYZER_PID=$!

    sleep 2

    log_info "Starting spray optimizer..."
    ros2 run airsim_farmland spray_optimizer.py &
    OPTIMIZER_PID=$!

    sleep 2

    # Store PIDs for cleanup
    echo "$AIRSIM_PID $MONITOR_PID $ANALYZER_PID $OPTIMIZER_PID" > /tmp/airsim_farmland_pids

    log_success "All systems launched successfully!"
    log_info "AirSim PID: $AIRSIM_PID"
    log_info "Monitor PID: $MONITOR_PID"
    log_info "Analyzer PID: $ANALYZER_PID"
    log_info "Optimizer PID: $OPTIMIZER_PID"
}

# Launch visualization (optional)
launch_visualization() {
    log_info "Launching RViz visualization..."
    ros2 run rviz2 rviz2 -d src/airsim_farmland/config/farmland_monitor.rviz &
    RVIZ_PID=$!

    if [ -f "/tmp/airsim_farmland_pids" ]; then
        echo " $RVIZ_PID" >> /tmp/airsim_farmland_pids
    fi

    log_success "Visualization launched (PID: $RVIZ_PID)"
}

# Run demonstration
run_demonstration() {
    log_info "Starting farmland demonstration..."
    python3 src/airsim_farmland/scripts/demo_farmland_system.py --auto
}

# Cleanup function
cleanup() {
    log_info "Cleaning up processes..."

    if [ -f "/tmp/airsim_farmland_pids" ]; then
        PIDS=$(cat /tmp/airsim_farmland_pids)
        for pid in $PIDS; do
            if ps -p $pid > /dev/null; then
                log_info "Stopping process $pid..."
                kill $pid 2>/dev/null || true
            fi
        done
        rm /tmp/airsim_farmland_pids
    fi

    # Kill any remaining processes
    pkill -f "airsim" 2>/dev/null || true
    pkill -f "farmland" 2>/dev/null || true
    pkill -f "crop_health" 2>/dev/null || true
    pkill -f "spray_optimizer" 2>/dev/null || true

    log_success "Cleanup completed"
}

# Trap cleanup on exit
trap cleanup EXIT

# Main execution
main() {
    echo "🌾 AirSim Farmland System Launcher"
    echo "Usage: $0 [airsim_environment_name] [--no-viz] [--demo]"
    echo ""

    # Parse arguments
    NO_VIZ=false
    RUN_DEMO=false

    while [[ $# -gt 0 ]]; do
        case $1 in
            --no-viz)
                NO_VIZ=true
                shift
                ;;
            --demo)
                RUN_DEMO=true
                shift
                ;;
            --help)
                echo "AirSim Farmland Launcher"
                echo ""
                echo "Options:"
                echo "  --no-viz    Skip RViz visualization"
                echo "  --demo      Run automatic demonstration"
                echo "  --help      Show this help"
                exit 0
                ;;
            *)
                AIRSIM_ENV="$1"
                shift
                ;;
        esac
    done

    # Execute launch sequence
    launch_airsim
    sleep 5

    launch_ros2_system
    sleep 3

    if [ "$NO_VIZ" = false ]; then
        launch_visualization
    fi

    if [ "$RUN_DEMO" = true ]; then
        sleep 5
        run_demonstration
    fi

    log_success "🎉 AirSim Farmland System is fully operational!"
    echo ""
    echo "📊 Monitor the system:"
    echo "   ros2 topic echo /farmland_drone_1/crop_health_assessment"
    echo "   ros2 topic echo /farmland_drone_1/spray_plan"
    echo ""
    echo "🎮 Control the drone:"
    echo "   Open AirSim window for manual control"
    echo "   Or use: python3 scripts/manual_flight_control.py"
    echo ""
    echo "Press Ctrl+C to stop all systems..."

    # Wait for user interrupt
    wait
}

# Run main function
main "$@"
"""

        with open(launch_script, 'w') as f:
            f.write(script_content)

        # Make executable
        os.chmod(launch_script, 0o755)

        print(f"✅ Created launch script: {launch_script}")

    def print_deployment_summary(self):
        """Print comprehensive deployment instructions"""

        print("\n🚀 AirSim Farmland Deployment Summary")
        print("=" * 60)

        print("\n📋 QUICK START:")
        print("1. Install AirSim environment (LandscapeMountains recommended)")
        print("2. Run: ./launch_airsim_farmland.sh")
        print("3. System will auto-launch AirSim + ROS2 + Visualization")

        print("\n📋 MANUAL STEPS:")
        print("1. Copy settings: ~/Documents/AirSim/settings.json")
        print("2. Launch AirSim environment")
        print("3. Run: ros2 launch airsim_farmland farmland_monitor.launch.py")
        print("4. Run: ros2 run airsim_farmland crop_health_analyzer.py")
        print("5. Run: ros2 run airsim_farmland spray_optimizer.py")

        print("\n📋 VERIFICATION:")
        print("• Check topics: ros2 topic list | grep farmland")
        print("• Monitor health: ros2 topic echo /farmland_drone_1/crop_health_assessment")
        print("• View in RViz: ros2 run rviz2 rviz2 -d config/farmland_monitor.rviz")

        print("\n📋 DEMO MODE:")
        print("• Interactive: python3 scripts/demo_farmland_system.py")
        print("• Automatic: ./launch_airsim_farmland.sh --demo")

        print("\n✅ Ready for simulation and research!")

def main():
    """Main deployment setup"""

    deployer = AirSimDeployment()

    print("🛩️ AirSim Farmland Deployment Setup")
    print("=" * 50)

    # Setup AirSim
    if deployer.setup_airsim_environment():
        print("✅ AirSim configuration completed")
    else:
        print("❌ AirSim setup failed")
        return

    # Create launch scripts
    deployer.create_launch_script()

    # Download instructions
    deployer.download_farmland_environment()

    # Final summary
    deployer.print_deployment_summary()

if __name__ == "__main__":
    main()