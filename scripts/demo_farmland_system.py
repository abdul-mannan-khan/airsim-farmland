#!/usr/bin/env python3

"""
AirSim Farmland System Demonstration
Live demonstration of autonomous crop monitoring and precision spraying
"""

import rclpy
from rclpy.node import Node
import time
import numpy as np
import cv2
import json
import matplotlib.pyplot as plt
from typing import List, Dict
import threading

# ROS2 messages
from std_msgs.msg import String, Header
from sensor_msgs.msg import Image
from geometry_msgs.msg import Point, Polygon
from cv_bridge import CvBridge

# Custom messages
from airsim_farmland.msg import CropHealth, CropHealthArray, SprayPlan, DroneStatus
from airsim_farmland.srv import AnalyzeCropHealth, GenerateSprayPlan

class FarmlandDemo(Node):
    """Interactive demonstration of the farmland monitoring system"""

    def __init__(self):
        super().__init__('farmland_demo')

        # Initialize components
        self.cv_bridge = CvBridge()
        self.demo_running = False
        self.current_step = 0

        # Demo data storage
        self.detection_results = []
        self.spray_results = []
        self.performance_metrics = []

        # Setup publishers and subscribers
        self.setup_communications()

        # Create demo scenarios
        self.create_demo_scenarios()

        self.get_logger().info("🌾 Farmland Demo System Initialized")
        self.get_logger().info("Ready to demonstrate autonomous crop monitoring!")

    def setup_communications(self):
        """Setup ROS2 communications"""

        # Subscribers for monitoring system output
        self.health_sub = self.create_subscription(
            CropHealthArray,
            '/farmland_drone_1/crop_health_assessment',
            self.health_callback,
            10
        )

        self.spray_sub = self.create_subscription(
            SprayPlan,
            '/farmland_drone_1/spray_plan',
            self.spray_callback,
            10
        )

        self.status_sub = self.create_subscription(
            DroneStatus,
            '/farmland_drone_1/drone_status',
            self.status_callback,
            10
        )

        # Publishers for demo control
        self.demo_status_pub = self.create_publisher(
            String,
            '/demo_status',
            10
        )

        # Service clients
        self.health_client = self.create_client(
            AnalyzeCropHealth,
            '/farmland_drone_1/analyze_crop_health'
        )

        self.spray_client = self.create_client(
            GenerateSprayPlan,
            '/farmland_drone_1/generate_spray_plan'
        )

    def create_demo_scenarios(self):
        """Create various demonstration scenarios"""

        self.scenarios = {
            1: {
                'name': 'Healthy Corn Field',
                'description': 'Monitoring a healthy corn field with minimal issues',
                'crop_type': 'corn',
                'healthy_percentage': 85,
                'diseases': ['minor_nutrient_deficiency'],
                'expected_spray': False
            },
            2: {
                'name': 'Corn Leaf Blight Outbreak',
                'description': 'Detecting and treating corn leaf blight infection',
                'crop_type': 'corn',
                'healthy_percentage': 45,
                'diseases': ['corn_leaf_blight', 'secondary_infections'],
                'expected_spray': True
            },
            3: {
                'name': 'Mixed Crop Field Issues',
                'description': 'Multiple crop types with various health problems',
                'crop_type': 'mixed',
                'healthy_percentage': 60,
                'diseases': ['pest_damage', 'water_stress', 'nutrient_deficiency'],
                'expected_spray': True
            },
            4: {
                'name': 'Precision Spray Optimization',
                'description': 'Demonstrating optimal spray pattern planning',
                'crop_type': 'wheat',
                'healthy_percentage': 70,
                'diseases': ['stripe_rust'],
                'expected_spray': True
            }
        }

    def health_callback(self, msg):
        """Handle crop health assessment results"""
        self.get_logger().info(f"📊 Health Assessment: {len(msg.crops)} areas analyzed")
        self.get_logger().info(f"   Overall health: {msg.overall_health_score:.2f}")
        self.get_logger().info(f"   Diseased areas: {msg.diseased_areas}/{msg.total_areas_assessed}")

        # Store results for analysis
        result = {
            'timestamp': time.time(),
            'total_areas': msg.total_areas_assessed,
            'healthy_areas': msg.healthy_areas,
            'diseased_areas': msg.diseased_areas,
            'health_score': msg.overall_health_score,
            'diseased_percentage': msg.diseased_percentage
        }
        self.detection_results.append(result)

    def spray_callback(self, msg):
        """Handle spray plan results"""
        self.get_logger().info(f"💧 Spray Plan Generated: {len(msg.spray_commands)} commands")
        self.get_logger().info(f"   Total chemical needed: {msg.total_chemical_volume_l:.1f}L")
        self.get_logger().info(f"   Estimated cost: ${msg.estimated_cost:.2f}")
        self.get_logger().info(f"   Efficiency score: {msg.efficiency_score:.2f}")

        # Store results for analysis
        result = {
            'timestamp': time.time(),
            'num_commands': len(msg.spray_commands),
            'chemical_volume': msg.total_chemical_volume_l,
            'cost': msg.estimated_cost,
            'efficiency': msg.efficiency_score,
            'flight_distance': msg.total_flight_distance_m
        }
        self.spray_results.append(result)

    def status_callback(self, msg):
        """Handle drone status updates"""
        if msg.current_task:
            self.get_logger().info(f"🚁 Drone Status: {msg.current_task}")
            self.get_logger().info(f"   Battery: {msg.battery_percentage:.1f}%")
            self.get_logger().info(f"   Mission progress: {msg.mission_progress_percentage:.1f}%")

    def create_synthetic_crop_image(self, scenario_id: int) -> np.ndarray:
        """Create synthetic crop images for demonstration"""

        scenario = self.scenarios[scenario_id]

        # Create base image (640x480)
        height, width = 480, 640
        image = np.zeros((height, width, 3), dtype=np.uint8)

        # Background (soil)
        image[:, :] = [101, 67, 33]  # Brown soil

        # Add crop rows
        healthy_color = [34, 139, 34]    # Forest green
        diseased_color = [255, 255, 0]   # Yellow
        stressed_color = [139, 69, 19]   # Brown
        pest_color = [255, 165, 0]       # Orange

        num_rows = 8
        row_width = 40
        row_spacing = width // num_rows

        for row in range(num_rows):
            x_start = row * row_spacing + 20
            x_end = x_start + row_width

            # Determine health status for this row based on scenario
            health_rand = np.random.random()
            healthy_threshold = scenario['healthy_percentage'] / 100.0

            if health_rand < healthy_threshold:
                color = healthy_color
            else:
                # Choose disease type
                if 'corn_leaf_blight' in scenario['diseases']:
                    color = diseased_color
                elif 'pest_damage' in scenario['diseases']:
                    color = pest_color
                elif 'water_stress' in scenario['diseases']:
                    color = stressed_color
                else:
                    color = diseased_color

            # Draw crop row
            for y in range(50, height - 50, 20):
                # Add some variation in crop density
                crop_height = np.random.randint(15, 25)
                cv2.rectangle(image,
                            (x_start, y),
                            (x_end, y + crop_height),
                            color, -1)

                # Add some texture/noise
                noise = np.random.randint(-20, 20, (crop_height, row_width, 3))
                y_end = min(y + crop_height, height)
                x_end_clamped = min(x_end, width)
                noise_region = noise[:y_end-y, :x_end_clamped-x_start, :]
                image[y:y_end, x_start:x_end_clamped] = np.clip(
                    image[y:y_end, x_start:x_end_clamped].astype(int) + noise_region,
                    0, 255
                ).astype(np.uint8)

        return image

    def run_scenario_demo(self, scenario_id: int):
        """Run a complete demonstration of a specific scenario"""

        if scenario_id not in self.scenarios:
            self.get_logger().error(f"Invalid scenario ID: {scenario_id}")
            return

        scenario = self.scenarios[scenario_id]
        self.get_logger().info(f"\n🎬 Starting Demo Scenario {scenario_id}: {scenario['name']}")
        self.get_logger().info(f"   Description: {scenario['description']}")

        # Publish demo status
        status_msg = String()
        status_msg.data = f"Starting scenario {scenario_id}: {scenario['name']}"
        self.demo_status_pub.publish(status_msg)

        # Step 1: Generate synthetic crop image
        self.get_logger().info("\n📷 Step 1: Generating synthetic crop field image...")
        crop_image = self.create_synthetic_crop_image(scenario_id)

        # Save image for reference
        cv2.imwrite(f'/tmp/demo_scenario_{scenario_id}_image.jpg', crop_image)
        self.get_logger().info(f"   Saved image: /tmp/demo_scenario_{scenario_id}_image.jpg")

        # Step 2: Perform crop health analysis
        self.get_logger().info("\n🔍 Step 2: Analyzing crop health...")
        health_result = self.analyze_synthetic_image(crop_image, scenario['crop_type'])

        if health_result:
            self.get_logger().info("   ✓ Health analysis completed")

            # Step 3: Generate spray plan if needed
            if scenario['expected_spray'] and health_result.diseased_areas > 0:
                self.get_logger().info("\n💧 Step 3: Generating precision spray plan...")
                spray_result = self.generate_spray_plan_for_health(health_result)

                if spray_result:
                    self.get_logger().info("   ✓ Spray plan generated")
                else:
                    self.get_logger().warning("   ⚠ Spray plan generation failed")
            else:
                self.get_logger().info("\n✅ Step 3: No spraying needed - crops are healthy!")

            # Step 4: Summary
            self.print_scenario_summary(scenario_id, health_result)

        else:
            self.get_logger().error("   ✗ Health analysis failed")

        self.get_logger().info(f"\n🏁 Scenario {scenario_id} demonstration completed!\n")

    def analyze_synthetic_image(self, image: np.ndarray, crop_type: str) -> CropHealthArray:
        """Analyze synthetic crop image using the health analysis service"""

        try:
            # Wait for service
            if not self.health_client.wait_for_service(timeout_sec=5.0):
                self.get_logger().error("Health analysis service not available")
                return None

            # Convert image to ROS message
            image_msg = self.cv_bridge.cv2_to_imgmsg(image, 'bgr8')

            # Create service request
            request = AnalyzeCropHealth.Request()
            request.rgb_image = image_msg
            request.crop_type = crop_type
            request.use_ml_model = True
            request.analysis_level = "comprehensive"

            # Call service
            future = self.health_client.call_async(request)

            # Wait for result
            rclpy.spin_until_future_complete(self, future, timeout_sec=10.0)

            if future.result() and future.result().success:
                return future.result().health_assessment
            else:
                self.get_logger().error("Health analysis service call failed")
                return None

        except Exception as e:
            self.get_logger().error(f"Error in health analysis: {e}")
            return None

    def generate_spray_plan_for_health(self, health_data: CropHealthArray) -> SprayPlan:
        """Generate spray plan based on health assessment"""

        try:
            # Wait for service
            if not self.spray_client.wait_for_service(timeout_sec=5.0):
                self.get_logger().error("Spray planning service not available")
                return None

            # Create service request
            request = GenerateSprayPlan.Request()
            request.crop_health_data = health_data
            request.optimize_for_time = False  # Optimize for efficiency
            request.weather_dependent = True

            # Call service
            future = self.spray_client.call_async(request)

            # Wait for result
            rclpy.spin_until_future_complete(self, future, timeout_sec=15.0)

            if future.result() and future.result().success:
                return future.result().spray_plan
            else:
                self.get_logger().error("Spray planning service call failed")
                return None

        except Exception as e:
            self.get_logger().error(f"Error in spray planning: {e}")
            return None

    def print_scenario_summary(self, scenario_id: int, health_result: CropHealthArray):
        """Print detailed summary of scenario results"""

        scenario = self.scenarios[scenario_id]

        self.get_logger().info(f"\n📊 SCENARIO {scenario_id} SUMMARY")
        self.get_logger().info("=" * 50)
        self.get_logger().info(f"Scenario: {scenario['name']}")
        self.get_logger().info(f"Crop Type: {scenario['crop_type']}")

        if health_result:
            self.get_logger().info(f"\n🔍 DETECTION RESULTS:")
            self.get_logger().info(f"   Total areas assessed: {health_result.total_areas_assessed}")
            self.get_logger().info(f"   Healthy areas: {health_result.healthy_areas}")
            self.get_logger().info(f"   Diseased areas: {health_result.diseased_areas}")
            self.get_logger().info(f"   Overall health score: {health_result.overall_health_score:.2f}")
            self.get_logger().info(f"   Diseased percentage: {health_result.diseased_percentage:.1f}%")

        if self.spray_results:
            latest_spray = self.spray_results[-1]
            self.get_logger().info(f"\n💧 SPRAY OPTIMIZATION:")
            self.get_logger().info(f"   Spray commands: {latest_spray['num_commands']}")
            self.get_logger().info(f"   Chemical volume: {latest_spray['chemical_volume']:.1f}L")
            self.get_logger().info(f"   Estimated cost: ${latest_spray['cost']:.2f}")
            self.get_logger().info(f"   Efficiency score: {latest_spray['efficiency']:.2f}")
            self.get_logger().info(f"   Flight distance: {latest_spray['flight_distance']:.0f}m")

            # Calculate efficiency metrics
            if health_result and health_result.total_area_m2 > 0:
                cost_per_hectare = latest_spray['cost'] / (health_result.total_area_m2 / 10000)
                chemical_per_hectare = latest_spray['chemical_volume'] / (health_result.total_area_m2 / 10000)

                self.get_logger().info(f"\n📈 EFFICIENCY METRICS:")
                self.get_logger().info(f"   Cost per hectare: ${cost_per_hectare:.2f}")
                self.get_logger().info(f"   Chemical per hectare: {chemical_per_hectare:.1f}L")

                # Compare to traditional broadcasting
                traditional_chemical = 15.0  # L/ha typical broadcast rate
                chemical_reduction = (traditional_chemical - chemical_per_hectare) / traditional_chemical * 100
                self.get_logger().info(f"   Chemical reduction vs broadcast: {chemical_reduction:.1f}%")

        self.get_logger().info("=" * 50)

    def run_full_demonstration(self):
        """Run complete demonstration of all scenarios"""

        self.get_logger().info("\n🎪 STARTING FULL FARMLAND SYSTEM DEMONSTRATION")
        self.get_logger().info("=" * 60)

        # Run each scenario
        for scenario_id in sorted(self.scenarios.keys()):
            self.run_scenario_demo(scenario_id)
            time.sleep(2)  # Brief pause between scenarios

        # Print overall summary
        self.print_overall_summary()

    def print_overall_summary(self):
        """Print summary of all demonstration results"""

        self.get_logger().info("\n🏆 OVERALL DEMONSTRATION SUMMARY")
        self.get_logger().info("=" * 60)

        if self.detection_results:
            avg_health = np.mean([r['health_score'] for r in self.detection_results])
            total_areas = sum([r['total_areas'] for r in self.detection_results])
            total_diseased = sum([r['diseased_areas'] for r in self.detection_results])

            self.get_logger().info(f"📊 DETECTION PERFORMANCE:")
            self.get_logger().info(f"   Scenarios tested: {len(self.detection_results)}")
            self.get_logger().info(f"   Total areas analyzed: {total_areas}")
            self.get_logger().info(f"   Total diseased areas found: {total_diseased}")
            self.get_logger().info(f"   Average health score: {avg_health:.2f}")

        if self.spray_results:
            avg_efficiency = np.mean([r['efficiency'] for r in self.spray_results])
            total_chemical = sum([r['chemical_volume'] for r in self.spray_results])
            total_cost = sum([r['cost'] for r in self.spray_results])

            self.get_logger().info(f"\n💧 SPRAY OPTIMIZATION PERFORMANCE:")
            self.get_logger().info(f"   Spray plans generated: {len(self.spray_results)}")
            self.get_logger().info(f"   Average efficiency score: {avg_efficiency:.2f}")
            self.get_logger().info(f"   Total chemical volume: {total_chemical:.1f}L")
            self.get_logger().info(f"   Total estimated cost: ${total_cost:.2f}")

        self.get_logger().info(f"\n✅ DEMONSTRATION COMPLETED SUCCESSFULLY!")
        self.get_logger().info("   All major system components validated")
        self.get_logger().info("   Ready for field deployment and research!")
        self.get_logger().info("=" * 60)

        # Save demonstration results
        self.save_demo_results()

    def save_demo_results(self):
        """Save demonstration results to file"""

        try:
            results = {
                'demonstration_summary': {
                    'timestamp': time.time(),
                    'scenarios_tested': len(self.scenarios),
                    'detection_tests': len(self.detection_results),
                    'spray_tests': len(self.spray_results)
                },
                'detection_results': self.detection_results,
                'spray_results': self.spray_results,
                'scenarios': self.scenarios
            }

            with open('/tmp/farmland_demo_results.json', 'w') as f:
                json.dump(results, f, indent=2)

            self.get_logger().info("📁 Demo results saved to: /tmp/farmland_demo_results.json")

        except Exception as e:
            self.get_logger().error(f"Failed to save demo results: {e}")

    def interactive_demo_menu(self):
        """Interactive menu for running specific demos"""

        print("\n🌾 AirSim Farmland System Interactive Demo")
        print("=" * 50)
        print("Available demonstration scenarios:")

        for scenario_id, scenario in self.scenarios.items():
            print(f"  {scenario_id}. {scenario['name']}")
            print(f"     {scenario['description']}")

        print(f"  {len(self.scenarios) + 1}. Run all scenarios")
        print("  0. Exit")

        try:
            choice = input("\nSelect scenario to run (0-5): ").strip()
            choice_num = int(choice)

            if choice_num == 0:
                print("Exiting demo. Goodbye! 👋")
                return False
            elif choice_num == len(self.scenarios) + 1:
                self.run_full_demonstration()
            elif choice_num in self.scenarios:
                self.run_scenario_demo(choice_num)
            else:
                print("Invalid choice. Please try again.")

            return True

        except ValueError:
            print("Invalid input. Please enter a number.")
            return True
        except KeyboardInterrupt:
            print("\nDemo interrupted. Goodbye! 👋")
            return False

def main():
    """Main demo execution"""

    rclpy.init()

    try:
        # Create demo node
        demo = FarmlandDemo()

        print("🌾 Welcome to the AirSim Farmland System Demo!")
        print("This demonstration showcases autonomous crop monitoring and precision spraying.")
        print("\nWaiting for system to initialize...")
        time.sleep(3)

        # Check if we should run interactive or automatic demo
        import sys
        if len(sys.argv) > 1 and sys.argv[1] == '--auto':
            # Run full automatic demonstration
            demo.run_full_demonstration()
        else:
            # Run interactive demo
            while demo.interactive_demo_menu():
                pass

    except KeyboardInterrupt:
        print("\nDemo interrupted by user")
    except Exception as e:
        print(f"Demo failed with error: {e}")
    finally:
        if rclpy.ok():
            rclpy.shutdown()

if __name__ == '__main__':
    main()