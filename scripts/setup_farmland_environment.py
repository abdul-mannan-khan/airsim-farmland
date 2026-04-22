#!/usr/bin/env python3

"""
AirSim Farmland Environment Setup
Creates realistic agricultural environments for drone simulation
"""

import os
import json
import subprocess
import urllib.request
import zipfile
from pathlib import Path
import numpy as np
import cv2
import logging

class FarmlandEnvironmentSetup:
    """Setup and configure AirSim farmland environments"""

    def __init__(self):
        self.setup_logging()
        self.airsim_dir = Path.home() / "Documents" / "AirSim"
        self.environments_dir = Path.home() / "AirSimEnvironments"
        self.environments_dir.mkdir(exist_ok=True)

    def setup_logging(self):
        logging.basicConfig(level=logging.INFO)
        self.logger = logging.getLogger(__name__)

    def download_base_environment(self):
        """Download a base AirSim environment to modify"""

        print("🌍 Downloading Base AirSim Environment...")

        # Available environments
        environments = {
            "LandscapeMountains": {
                "url": "https://github.com/Microsoft/AirSim/releases/download/v1.8.1-linux/LandscapeMountains.zip",
                "description": "Mountain landscape with open areas perfect for farmland"
            },
            "Africa": {
                "url": "https://github.com/Microsoft/AirSim/releases/download/v1.8.1-linux/Africa.zip",
                "description": "African savanna with natural terrain"
            }
        }

        print("Available base environments:")
        for i, (name, info) in enumerate(environments.items(), 1):
            print(f"  {i}. {name}: {info['description']}")

        choice = input("\nSelect environment (1-2) [1]: ").strip()
        choice = int(choice) if choice else 1

        env_name = list(environments.keys())[choice - 1]
        env_info = environments[env_name]

        # Download environment
        env_path = self.environments_dir / f"{env_name}.zip"

        if not env_path.exists():
            print(f"📥 Downloading {env_name}...")
            try:
                urllib.request.urlretrieve(env_info['url'], env_path)
                print("✅ Download completed")
            except Exception as e:
                print(f"❌ Download failed: {e}")
                return None

        # Extract environment
        extract_path = self.environments_dir / env_name
        if not extract_path.exists():
            print(f"📦 Extracting {env_name}...")
            with zipfile.ZipFile(env_path, 'r') as zip_ref:
                zip_ref.extractall(extract_path)
            print("✅ Extraction completed")

        return extract_path

    def create_procedural_farmland(self):
        """Create a procedural farmland environment using basic tools"""

        print("🌾 Creating Procedural Farmland Environment...")

        # Create farmland configuration
        farmland_config = {
            "environment_name": "ProceduralFarmland",
            "terrain_size": 2048,  # meters
            "crop_fields": [
                {
                    "name": "Field_01_Corn",
                    "crop_type": "corn",
                    "center": [500, 500, 0],
                    "size": [200, 300],
                    "health_distribution": {
                        "healthy": 0.7,
                        "diseased": 0.15,
                        "pest_damage": 0.08,
                        "nutrient_deficiency": 0.05,
                        "water_stress": 0.02
                    },
                    "growth_stage": "mature"
                },
                {
                    "name": "Field_02_Wheat",
                    "crop_type": "wheat",
                    "center": [800, 400, 0],
                    "size": [150, 250],
                    "health_distribution": {
                        "healthy": 0.6,
                        "diseased": 0.25,
                        "pest_damage": 0.10,
                        "nutrient_deficiency": 0.03,
                        "water_stress": 0.02
                    },
                    "growth_stage": "reproductive"
                },
                {
                    "name": "Field_03_Soybean",
                    "crop_type": "soybean",
                    "center": [300, 800, 0],
                    "size": [180, 200],
                    "health_distribution": {
                        "healthy": 0.85,
                        "diseased": 0.05,
                        "pest_damage": 0.05,
                        "nutrient_deficiency": 0.03,
                        "water_stress": 0.02
                    },
                    "growth_stage": "flowering"
                }
            ],
            "infrastructure": {
                "farmhouse": [50, 50, 0],
                "barn": [100, 80, 0],
                "water_tank": [150, 60, 0],
                "drone_station": [75, 75, 0]
            },
            "roads": [
                {"start": [0, 0, 0], "end": [1000, 0, 0], "width": 8},
                {"start": [0, 0, 0], "end": [0, 1000, 0], "width": 8},
                {"start": [500, 0, 0], "end": [500, 1000, 0], "width": 6}
            ]
        }

        # Save configuration
        config_file = self.environments_dir / "farmland_config.json"
        with open(config_file, 'w') as f:
            json.dump(farmland_config, f, indent=2)

        print(f"✅ Farmland configuration saved: {config_file}")

        # Generate visual representation
        self.generate_farmland_visualization(farmland_config)

        return config_file

    def generate_farmland_visualization(self, config):
        """Generate a top-down visualization of the farmland"""

        print("🗺️ Generating farmland visualization...")

        # Create visualization image
        size = config['terrain_size']
        scale = 0.5  # pixels per meter
        img_size = int(size * scale)

        # Create base image (brown soil)
        img = np.full((img_size, img_size, 3), [139, 101, 57], dtype=np.uint8)

        # Color map for crop types
        crop_colors = {
            'corn': [34, 139, 34],      # Green
            'wheat': [255, 215, 0],     # Gold
            'soybean': [50, 205, 50],   # Lime green
            'healthy': [34, 139, 34],
            'diseased': [255, 255, 0],
            'pest_damage': [255, 165, 0],
            'nutrient_deficiency': [255, 255, 0],
            'water_stress': [139, 69, 19]
        }

        # Draw crop fields
        for field in config['crop_fields']:
            center = field['center']
            size_field = field['size']

            # Convert to image coordinates
            x = int(center[0] * scale)
            y = int(center[1] * scale)
            w = int(size_field[0] * scale)
            h = int(size_field[1] * scale)

            # Base crop color
            crop_color = crop_colors.get(field['crop_type'], [0, 255, 0])

            # Draw field boundary
            cv2.rectangle(img, (x - w//2, y - h//2), (x + w//2, y + h//2), crop_color, -1)

            # Add health variations
            health_dist = field['health_distribution']

            # Add diseased patches
            num_diseased = int(w * h * health_dist.get('diseased', 0) / 100)
            for _ in range(num_diseased):
                patch_x = np.random.randint(x - w//2, x + w//2)
                patch_y = np.random.randint(y - h//2, y + h//2)
                patch_size = np.random.randint(5, 15)
                cv2.circle(img, (patch_x, patch_y), patch_size, crop_colors['diseased'], -1)

            # Add pest damage patches
            num_pest = int(w * h * health_dist.get('pest_damage', 0) / 100)
            for _ in range(num_pest):
                patch_x = np.random.randint(x - w//2, x + w//2)
                patch_y = np.random.randint(y - h//2, y + h//2)
                patch_size = np.random.randint(3, 10)
                cv2.circle(img, (patch_x, patch_y), patch_size, crop_colors['pest_damage'], -1)

            # Add field label
            cv2.putText(img, field['name'], (x - w//2, y - h//2 - 10),
                       cv2.FONT_HERSHEY_SIMPLEX, 0.6, (255, 255, 255), 1)

        # Draw infrastructure
        infrastructure = config['infrastructure']
        for building, pos in infrastructure.items():
            x, y = int(pos[0] * scale), int(pos[1] * scale)
            cv2.rectangle(img, (x-10, y-10), (x+10, y+10), (139, 69, 19), -1)
            cv2.putText(img, building, (x+15, y), cv2.FONT_HERSHEY_SIMPLEX, 0.4, (255, 255, 255), 1)

        # Draw roads
        for road in config['roads']:
            start = road['start']
            end = road['end']
            width = road['width']

            start_pt = (int(start[0] * scale), int(start[1] * scale))
            end_pt = (int(end[0] * scale), int(end[1] * scale))

            cv2.line(img, start_pt, end_pt, (128, 128, 128), int(width * scale))

        # Save visualization
        viz_file = self.environments_dir / "farmland_map.jpg"
        cv2.imwrite(str(viz_file), img)

        print(f"✅ Farmland map saved: {viz_file}")

        return viz_file

    def setup_airsim_settings(self, environment_path=None):
        """Setup AirSim settings for farmland simulation"""

        print("⚙️ Configuring AirSim settings...")

        # Create AirSim directory
        self.airsim_dir.mkdir(exist_ok=True)

        # Enhanced AirSim settings for farmland
        settings = {
            "SeeDocsAt": "https://github.com/Microsoft/AirSim/blob/main/docs/settings.md",
            "SettingsVersion": 1.2,
            "SimMode": "Multirotor",
            "ViewMode": "SpringArmChase",

            "ClockSpeed": 1.0,
            "LocalHostIp": "127.0.0.1",
            "LogMessagesVisible": False,
            "RecordUIVisible": True,

            "Vehicles": {
                "FarmlandDrone": {
                    "VehicleType": "SimpleFlight",
                    "DefaultVehicleState": "Armed",
                    "AutoCreate": True,
                    "PawnBP": "DefaultQuadrotor",
                    "Position": {"X": 0, "Y": 0, "Z": -50},
                    "Rotation": {"Yaw": 0, "Pitch": 0, "Roll": 0},
                    "EnableCollisions": True,

                    "Cameras": {
                        "RGB_Camera": {
                            "CaptureSettings": [
                                {
                                    "ImageType": 0,
                                    "Width": 1024,
                                    "Height": 768,
                                    "FOV_Degrees": 90,
                                    "AutoExposureSpeed": 100,
                                    "AutoExposureBias": 0,
                                    "AutoExposureMaxBrightness": 0.64,
                                    "AutoExposureMinBrightness": 0.03,
                                    "MotionBlurAmount": 0,
                                    "TargetGamma": 1.0
                                }
                            ],
                            "X": 0.30, "Y": 0, "Z": -0.20,
                            "Pitch": -15, "Roll": 0, "Yaw": 0
                        },
                        "Depth_Camera": {
                            "CaptureSettings": [
                                {
                                    "ImageType": 2,
                                    "Width": 1024,
                                    "Height": 768,
                                    "FOV_Degrees": 90
                                }
                            ],
                            "X": 0.30, "Y": 0, "Z": -0.20,
                            "Pitch": -15, "Roll": 0, "Yaw": 0
                        },
                        "Segmentation": {
                            "CaptureSettings": [
                                {
                                    "ImageType": 5,
                                    "Width": 1024,
                                    "Height": 768,
                                    "FOV_Degrees": 90
                                }
                            ],
                            "X": 0.30, "Y": 0, "Z": -0.20,
                            "Pitch": -15, "Roll": 0, "Yaw": 0
                        }
                    },

                    "Sensors": {
                        "GPS": {
                            "SensorType": 3,
                            "Enabled": True,
                            "EphTimeConstant": 0.9,
                            "EpvTimeConstant": 0.9
                        },
                        "IMU": {
                            "SensorType": 2,
                            "Enabled": True
                        },
                        "Magnetometer": {
                            "SensorType": 4,
                            "Enabled": True
                        },
                        "Barometer": {
                            "SensorType": 5,
                            "Enabled": True
                        }
                    }
                }
            },

            # Weather and environment settings for agriculture
            "Weather": {
                "WeatherEnabled": True,
                "Rain": 0.0,
                "Snow": 0.0,
                "MapRange": 0.5,
                "WindSpeed": 2.5,  # Mild wind for realistic conditions
                "WindDirection": 45.0
            },

            "TimeOfDay": {
                "Enabled": True,
                "StartDateTime": "2024-06-15 10:00:00",  # Mid-morning optimal lighting
                "CelestialClockSpeed": 1.0,
                "UpdateIntervalSecs": 60,
                "MoveSun": True
            },

            # Segmentation settings for crop identification
            "SegmentationSettings": {
                "InitMethod": "None",
                "MeshNamingMethod": "OwnerName"
            },

            # Origin point (set to agricultural region)
            "OriginGeopoint": {
                "Latitude": 40.267888,   # Purdue University area (agricultural)
                "Longitude": -86.075043,
                "Altitude": 187
            },

            "Recording": {
                "RecordOnMove": False,
                "RecordInterval": 0.05,
                "Cameras": ["RGB_Camera", "Depth_Camera", "Segmentation"]
            },

            "ApiServerPort": 41451
        }

        # Save settings
        settings_file = self.airsim_dir / "settings.json"
        with open(settings_file, 'w') as f:
            json.dump(settings, f, indent=2)

        print(f"✅ AirSim settings configured: {settings_file}")

        return settings_file

    def create_launch_script(self):
        """Create launch script for the farmland environment"""

        print("🚀 Creating launch scripts...")

        launch_script = self.environments_dir / "launch_farmland_environment.sh"

        script_content = f'''#!/bin/bash

# AirSim Farmland Environment Launcher
# Automatically sets up and launches the farmland simulation

set -e

echo "🌾 AirSim Farmland Environment Launcher"
echo "======================================"

# Configuration
AIRSIM_SETTINGS="{self.airsim_dir}/settings.json"
ENV_DIR="{self.environments_dir}"

# Function to find available environments
find_environments() {{
    echo "🔍 Available environments:"
    for env in "$ENV_DIR"/*; do
        if [ -d "$env" ]; then
            basename="$(basename "$env")"
            if [ "$basename" != "*.zip" ]; then
                echo "   - $basename"
            fi
        fi
    done
}}

# Function to launch environment
launch_environment() {{
    ENV_NAME="$1"
    ENV_PATH="$ENV_DIR/$ENV_NAME"

    if [ ! -d "$ENV_PATH" ]; then
        echo "❌ Environment not found: $ENV_NAME"
        return 1
    fi

    echo "🚀 Launching $ENV_NAME..."

    # Look for executable
    if [ -f "$ENV_PATH/LinuxNoEditor/$ENV_NAME.sh" ]; then
        cd "$ENV_PATH/LinuxNoEditor"
        ./"$ENV_NAME.sh" -windowed -ResX=1920 -ResY=1080 &
        ENV_PID=$!
    elif [ -f "$ENV_PATH/$ENV_NAME.exe" ]; then
        cd "$ENV_PATH"
        ./"$ENV_NAME.exe" -windowed -ResX=1920 -ResY=1080 &
        ENV_PID=$!
    else
        echo "❌ No executable found for $ENV_NAME"
        return 1
    fi

    echo "✅ Environment launched (PID: $ENV_PID)"
    echo "🌐 AirSim API available at: localhost:41451"
    echo ""
    echo "📋 Next steps:"
    echo "   1. Wait for environment to load completely"
    echo "   2. Launch ROS2 system: ros2 launch airsim_farmland farmland_monitor.launch.py"
    echo "   3. Start demo: python3 scripts/demo_farmland_system.py"
    echo ""
    echo "Press Ctrl+C to stop environment..."

    # Wait for environment process
    wait $ENV_PID
}}

# Main execution
if [ "$#" -eq 0 ]; then
    echo "Usage: $0 [environment_name]"
    echo ""
    find_environments
    echo ""
    read -p "Enter environment name to launch: " ENV_CHOICE
    launch_environment "$ENV_CHOICE"
else
    launch_environment "$1"
fi
'''

        with open(launch_script, 'w') as f:
            f.write(script_content)

        os.chmod(launch_script, 0o755)

        print(f"✅ Launch script created: {launch_script}")

        return launch_script

    def create_test_environment(self):
        """Create a simple test environment for development"""

        print("🧪 Creating test environment...")

        # Create minimal farmland for testing
        test_config = {
            "environment_name": "TestFarmland",
            "description": "Minimal farmland for testing and development",
            "terrain_size": 500,
            "crop_fields": [
                {
                    "name": "TestField_Corn",
                    "crop_type": "corn",
                    "center": [250, 250, 0],
                    "size": [100, 150],
                    "health_distribution": {
                        "healthy": 0.5,
                        "diseased": 0.3,
                        "pest_damage": 0.2
                    }
                }
            ],
            "infrastructure": {
                "test_station": [50, 50, 0]
            }
        }

        # Save test configuration
        test_file = self.environments_dir / "test_farmland_config.json"
        with open(test_file, 'w') as f:
            json.dump(test_config, f, indent=2)

        # Generate test visualization
        self.generate_farmland_visualization(test_config)

        print(f"✅ Test environment configured: {test_file}")

        return test_file

def main():
    """Main setup function"""

    setup = FarmlandEnvironmentSetup()

    print("🌾 AirSim Farmland Environment Setup")
    print("===================================")
    print("")
    print("Choose setup option:")
    print("1. Download and modify existing environment (Recommended)")
    print("2. Create procedural farmland configuration")
    print("3. Create simple test environment")
    print("4. Setup AirSim settings only")
    print("5. Create all components")

    choice = input("\\nSelect option (1-5): ").strip()

    if choice == "1":
        env_path = setup.download_base_environment()
        if env_path:
            setup.setup_airsim_settings(env_path)
            setup.create_launch_script()

    elif choice == "2":
        setup.create_procedural_farmland()
        setup.setup_airsim_settings()
        setup.create_launch_script()

    elif choice == "3":
        setup.create_test_environment()
        setup.setup_airsim_settings()
        setup.create_launch_script()

    elif choice == "4":
        setup.setup_airsim_settings()

    elif choice == "5":
        print("🔄 Creating complete farmland environment...")
        env_path = setup.download_base_environment()
        setup.create_procedural_farmland()
        setup.create_test_environment()
        setup.setup_airsim_settings(env_path)
        launch_script = setup.create_launch_script()

        print("\\n🎉 Complete setup finished!")
        print("\\n📋 Next steps:")
        print(f"   1. Launch environment: {launch_script}")
        print("   2. Start ROS2 system: ros2 launch airsim_farmland farmland_monitor.launch.py")
        print("   3. Run demo: python3 scripts/demo_farmland_system.py")

    else:
        print("❌ Invalid choice")
        return

    print("\\n✅ Farmland environment setup completed!")

if __name__ == "__main__":
    main()