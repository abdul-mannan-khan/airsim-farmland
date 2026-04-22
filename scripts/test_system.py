#!/usr/bin/env python3

"""
AirSim Farmland System Test Script
Validates all major components and functionality
"""

import rclpy
from rclpy.node import Node
from rclpy.executors import MultiThreadedExecutor
import sys
import time
import logging
import json
import numpy as np
from typing import Dict, List
import threading

# ROS2 messages
from std_msgs.msg import String
from sensor_msgs.msg import Image
from geometry_msgs.msg import Point

# Custom messages
from airsim_farmland.msg import CropHealth, CropHealthArray, DroneStatus, SprayPlan
from airsim_farmland.srv import AnalyzeCropHealth, GenerateSprayPlan

class SystemTester(Node):
    """Comprehensive system testing node"""

    def __init__(self):
        super().__init__('system_tester')

        # Test results storage
        self.test_results = {}
        self.test_passed = 0
        self.test_failed = 0

        # Setup logging
        logging.basicConfig(level=logging.INFO)
        self.logger = logging.getLogger(__name__)

        # Test flags
        self.crop_health_received = False
        self.spray_plan_received = False
        self.drone_status_received = False

        # Setup subscribers for testing
        self.setup_test_subscribers()

        self.logger.info("System Tester initialized")

    def setup_test_subscribers(self):
        """Setup subscribers to monitor system outputs"""

        self.crop_health_sub = self.create_subscription(
            CropHealthArray,
            '/farmland_drone_1/crop_health_assessment',
            self.crop_health_callback,
            10
        )

        self.spray_plan_sub = self.create_subscription(
            SprayPlan,
            '/farmland_drone_1/spray_plan',
            self.spray_plan_callback,
            10
        )

        self.drone_status_sub = self.create_subscription(
            DroneStatus,
            '/farmland_drone_1/drone_status',
            self.drone_status_callback,
            10
        )

    def crop_health_callback(self, msg):
        """Callback for crop health assessments"""
        self.crop_health_received = True
        self.last_health_msg = msg
        self.logger.info(f"Received crop health assessment: {len(msg.crops)} areas assessed")

    def spray_plan_callback(self, msg):
        """Callback for spray plans"""
        self.spray_plan_received = True
        self.last_spray_plan = msg
        self.logger.info(f"Received spray plan: {len(msg.spray_commands)} commands")

    def drone_status_callback(self, msg):
        """Callback for drone status"""
        self.drone_status_received = True
        self.last_drone_status = msg
        self.logger.info(f"Received drone status: {msg.current_task}")

    def test_node_availability(self) -> bool:
        """Test 1: Check if required nodes are running"""
        self.logger.info("=== Test 1: Node Availability ===")

        try:
            # Get list of active nodes
            node_names = self.get_node_names()

            required_nodes = [
                '/farmland_monitor',
                '/crop_health_analyzer',
                '/spray_optimizer'
            ]

            missing_nodes = []
            for node in required_nodes:
                if not any(node in name for name in node_names):
                    missing_nodes.append(node)

            if missing_nodes:
                self.logger.error(f"Missing required nodes: {missing_nodes}")
                self.record_test_result("node_availability", False, f"Missing: {missing_nodes}")
                return False
            else:
                self.logger.info("✓ All required nodes are running")
                self.record_test_result("node_availability", True, "All nodes present")
                return True

        except Exception as e:
            self.logger.error(f"Error checking nodes: {e}")
            self.record_test_result("node_availability", False, f"Error: {e}")
            return False

    def test_topic_availability(self) -> bool:
        """Test 2: Check if required topics are available"""
        self.logger.info("=== Test 2: Topic Availability ===")

        try:
            # Get list of active topics
            topic_names_and_types = self.get_topic_names_and_types()
            topic_names = [name for name, _ in topic_names_and_types]

            required_topics = [
                '/farmland_drone_1/crop_health_assessment',
                '/farmland_drone_1/spray_plan',
                '/farmland_drone_1/drone_status'
            ]

            missing_topics = []
            for topic in required_topics:
                if topic not in topic_names:
                    missing_topics.append(topic)

            if missing_topics:
                self.logger.error(f"Missing required topics: {missing_topics}")
                self.record_test_result("topic_availability", False, f"Missing: {missing_topics}")
                return False
            else:
                self.logger.info("✓ All required topics are available")
                self.record_test_result("topic_availability", True, "All topics present")
                return True

        except Exception as e:
            self.logger.error(f"Error checking topics: {e}")
            self.record_test_result("topic_availability", False, f"Error: {e}")
            return False

    def test_service_availability(self) -> bool:
        """Test 3: Check if required services are available"""
        self.logger.info("=== Test 3: Service Availability ===")

        try:
            # Get list of available services
            service_names = self.get_service_names_and_types()
            service_list = [name for name, _ in service_names]

            required_services = [
                '/farmland_drone_1/analyze_crop_health',
                '/farmland_drone_1/generate_spray_plan'
            ]

            missing_services = []
            for service in required_services:
                if service not in service_list:
                    missing_services.append(service)

            if missing_services:
                self.logger.error(f"Missing required services: {missing_services}")
                self.record_test_result("service_availability", False, f"Missing: {missing_services}")
                return False
            else:
                self.logger.info("✓ All required services are available")
                self.record_test_result("service_availability", True, "All services present")
                return True

        except Exception as e:
            self.logger.error(f"Error checking services: {e}")
            self.record_test_result("service_availability", False, f"Error: {e}")
            return False

    def test_message_flow(self) -> bool:
        """Test 4: Check if messages are being published"""
        self.logger.info("=== Test 4: Message Flow ===")

        try:
            # Reset flags
            self.crop_health_received = False
            self.spray_plan_received = False
            self.drone_status_received = False

            # Wait for messages
            timeout = 30.0  # 30 seconds timeout
            start_time = time.time()

            while time.time() - start_time < timeout:
                rclpy.spin_once(self, timeout_sec=1.0)

                # Check if we've received key messages
                if self.crop_health_received and self.drone_status_received:
                    break

            # Evaluate results
            results = []
            if self.crop_health_received:
                results.append("✓ Crop health messages received")
            else:
                results.append("✗ No crop health messages")

            if self.drone_status_received:
                results.append("✓ Drone status messages received")
            else:
                results.append("✗ No drone status messages")

            success = self.crop_health_received and self.drone_status_received

            self.logger.info(f"Message flow test: {', '.join(results)}")
            self.record_test_result("message_flow", success, ", ".join(results))
            return success

        except Exception as e:
            self.logger.error(f"Error in message flow test: {e}")
            self.record_test_result("message_flow", False, f"Error: {e}")
            return False

    def test_crop_health_analysis(self) -> bool:
        """Test 5: Test crop health analysis functionality"""
        self.logger.info("=== Test 5: Crop Health Analysis ===")

        try:
            # Create test service client
            client = self.create_client(AnalyzeCropHealth, '/farmland_drone_1/analyze_crop_health')

            if not client.wait_for_service(timeout_sec=10.0):
                self.logger.error("Crop health analysis service not available")
                self.record_test_result("crop_health_analysis", False, "Service not available")
                return False

            # Create test request with dummy image data
            request = AnalyzeCropHealth.Request()

            # Create a dummy RGB image (small test image)
            test_image = Image()
            test_image.header.stamp = self.get_clock().now().to_msg()
            test_image.height = 100
            test_image.width = 100
            test_image.encoding = "rgb8"
            test_image.step = 300
            test_image.data = [128] * (100 * 100 * 3)  # Gray image

            request.rgb_image = test_image
            request.crop_type = "corn"
            request.use_ml_model = True
            request.analysis_level = "basic"

            # Call service
            self.logger.info("Calling crop health analysis service...")
            future = client.call_async(request)

            # Wait for response
            timeout = 15.0
            start_time = time.time()
            while rclpy.ok() and not future.done():
                if time.time() - start_time > timeout:
                    self.logger.error("Service call timeout")
                    self.record_test_result("crop_health_analysis", False, "Timeout")
                    return False
                rclpy.spin_once(self, timeout_sec=0.1)

            response = future.result()

            if response.success:
                self.logger.info(f"✓ Crop health analysis successful: {len(response.health_assessment.crops)} areas detected")
                self.record_test_result("crop_health_analysis", True,
                                      f"Success: {len(response.health_assessment.crops)} areas")
                return True
            else:
                self.logger.error(f"Crop health analysis failed: {response.message}")
                self.record_test_result("crop_health_analysis", False, response.message)
                return False

        except Exception as e:
            self.logger.error(f"Error in crop health analysis test: {e}")
            self.record_test_result("crop_health_analysis", False, f"Error: {e}")
            return False

    def test_spray_plan_generation(self) -> bool:
        """Test 6: Test spray plan generation"""
        self.logger.info("=== Test 6: Spray Plan Generation ===")

        try:
            # Create test service client
            client = self.create_client(GenerateSprayPlan, '/farmland_drone_1/generate_spray_plan')

            if not client.wait_for_service(timeout_sec=10.0):
                self.logger.error("Spray plan generation service not available")
                self.record_test_result("spray_plan_generation", False, "Service not available")
                return False

            # Create test request with dummy health data
            request = GenerateSprayPlan.Request()

            # Create dummy crop health data
            health_array = CropHealthArray()
            health_array.header.stamp = self.get_clock().now().to_msg()

            # Add a diseased crop area
            crop_health = CropHealth()
            crop_health.location = Point(x=10.0, y=10.0, z=0.0)
            crop_health.area_m2 = 100.0
            crop_health.health_status = 1  # Diseased
            crop_health.disease_type = "leaf_blight"
            crop_health.health_confidence = 0.85
            crop_health.urgency_level = 2

            health_array.crops = [crop_health]
            health_array.total_areas_assessed = 1
            health_array.diseased_areas = 1

            request.crop_health_data = health_array
            request.optimize_for_time = True
            request.weather_dependent = True

            # Call service
            self.logger.info("Calling spray plan generation service...")
            future = client.call_async(request)

            # Wait for response
            timeout = 20.0
            start_time = time.time()
            while rclpy.ok() and not future.done():
                if time.time() - start_time > timeout:
                    self.logger.error("Service call timeout")
                    self.record_test_result("spray_plan_generation", False, "Timeout")
                    return False
                rclpy.spin_once(self, timeout_sec=0.1)

            response = future.result()

            if response.success:
                plan = response.spray_plan
                self.logger.info(f"✓ Spray plan generated: {len(plan.spray_commands)} commands, "
                               f"cost: ${response.estimated_cost:.2f}")
                self.record_test_result("spray_plan_generation", True,
                                      f"Success: {len(plan.spray_commands)} commands")
                return True
            else:
                self.logger.error(f"Spray plan generation failed: {response.message}")
                self.record_test_result("spray_plan_generation", False, response.message)
                return False

        except Exception as e:
            self.logger.error(f"Error in spray plan generation test: {e}")
            self.record_test_result("spray_plan_generation", False, f"Error: {e}")
            return False

    def test_performance_metrics(self) -> bool:
        """Test 7: Basic performance metrics"""
        self.logger.info("=== Test 7: Performance Metrics ===")

        try:
            # Test message latency if we have received messages
            if hasattr(self, 'last_health_msg'):
                msg_time = self.last_health_msg.header.stamp
                current_time = self.get_clock().now().to_msg()

                latency_sec = (current_time.sec - msg_time.sec) + \
                             (current_time.nanosec - msg_time.nanosec) / 1e9

                self.logger.info(f"Message latency: {latency_sec:.3f} seconds")

                # Good latency is < 2 seconds
                if latency_sec < 2.0:
                    result = f"✓ Good latency: {latency_sec:.3f}s"
                    success = True
                else:
                    result = f"⚠ High latency: {latency_sec:.3f}s"
                    success = False

                self.record_test_result("performance_metrics", success, result)
                return success
            else:
                self.logger.warning("No health messages received for performance test")
                self.record_test_result("performance_metrics", False, "No messages to test")
                return False

        except Exception as e:
            self.logger.error(f"Error in performance metrics test: {e}")
            self.record_test_result("performance_metrics", False, f"Error: {e}")
            return False

    def record_test_result(self, test_name: str, passed: bool, details: str):
        """Record test result"""
        self.test_results[test_name] = {
            'passed': passed,
            'details': details,
            'timestamp': time.time()
        }

        if passed:
            self.test_passed += 1
        else:
            self.test_failed += 1

    def run_all_tests(self):
        """Run all system tests"""
        self.logger.info("========================================")
        self.logger.info("  AirSim Farmland System Test Suite")
        self.logger.info("========================================")

        # List of all tests
        tests = [
            self.test_node_availability,
            self.test_topic_availability,
            self.test_service_availability,
            self.test_message_flow,
            self.test_crop_health_analysis,
            self.test_spray_plan_generation,
            self.test_performance_metrics
        ]

        # Run each test
        for test_func in tests:
            try:
                test_func()
                time.sleep(1)  # Brief pause between tests
            except Exception as e:
                self.logger.error(f"Test {test_func.__name__} failed with exception: {e}")
                self.record_test_result(test_func.__name__, False, f"Exception: {e}")

        # Print summary
        self.print_test_summary()

    def print_test_summary(self):
        """Print comprehensive test summary"""
        self.logger.info("\n========================================")
        self.logger.info("           TEST SUMMARY")
        self.logger.info("========================================")

        total_tests = self.test_passed + self.test_failed
        success_rate = (self.test_passed / total_tests * 100) if total_tests > 0 else 0

        self.logger.info(f"Total Tests Run: {total_tests}")
        self.logger.info(f"Tests Passed: {self.test_passed}")
        self.logger.info(f"Tests Failed: {self.test_failed}")
        self.logger.info(f"Success Rate: {success_rate:.1f}%")

        self.logger.info("\nDetailed Results:")
        for test_name, result in self.test_results.items():
            status = "✓ PASS" if result['passed'] else "✗ FAIL"
            self.logger.info(f"  {test_name:25} | {status:8} | {result['details']}")

        if self.test_failed == 0:
            self.logger.info("\n🎉 ALL TESTS PASSED! System is ready for operation.")
        else:
            self.logger.info(f"\n⚠️  {self.test_failed} tests failed. Please check the system configuration.")

        # Save results to file
        self.save_test_results()

    def save_test_results(self):
        """Save test results to JSON file"""
        try:
            results = {
                'summary': {
                    'total_tests': self.test_passed + self.test_failed,
                    'passed': self.test_passed,
                    'failed': self.test_failed,
                    'success_rate': (self.test_passed / (self.test_passed + self.test_failed) * 100)
                                  if (self.test_passed + self.test_failed) > 0 else 0,
                    'timestamp': time.time()
                },
                'detailed_results': self.test_results
            }

            with open('/tmp/farmland_system_test_results.json', 'w') as f:
                json.dump(results, f, indent=2)

            self.logger.info("Test results saved to: /tmp/farmland_system_test_results.json")

        except Exception as e:
            self.logger.error(f"Failed to save test results: {e}")

def main():
    """Main test execution"""
    rclpy.init()

    try:
        # Create tester node
        tester = SystemTester()

        # Give system time to initialize
        print("Waiting for system initialization...")
        time.sleep(5)

        # Run all tests
        tester.run_all_tests()

        # Return appropriate exit code
        if tester.test_failed == 0:
            sys.exit(0)  # Success
        else:
            sys.exit(1)  # Failure

    except KeyboardInterrupt:
        print("\nTest interrupted by user")
        sys.exit(130)
    except Exception as e:
        print(f"Test suite failed with error: {e}")
        sys.exit(1)
    finally:
        if rclpy.ok():
            rclpy.shutdown()

if __name__ == '__main__':
    main()