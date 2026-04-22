cmake_minimum_required(VERSION 3.5)
project(airsim_farmland)

# Default to C++17
if(NOT CMAKE_CXX_STANDARD)
  set(CMAKE_CXX_STANDARD 17)
endif()

if(CMAKE_COMPILER_IS_GNUCXX OR CMAKE_CXX_COMPILER_ID MATCHES "Clang")
  add_compile_options(-Wall -Wextra -Wpedantic)
endif()

# Find dependencies
find_package(ament_cmake REQUIRED)
find_package(ament_cmake_python REQUIRED)
find_package(rclcpp REQUIRED)
find_package(rclpy REQUIRED)
find_package(std_msgs REQUIRED)
find_package(geometry_msgs REQUIRED)
find_package(sensor_msgs REQUIRED)
find_package(nav_msgs REQUIRED)
find_package(visualization_msgs REQUIRED)
find_package(tf2 REQUIRED)
find_package(tf2_ros REQUIRED)
find_package(tf2_geometry_msgs REQUIRED)
find_package(cv_bridge REQUIRED)
find_package(image_transport REQUIRED)
find_package(image_geometry REQUIRED)
find_package(rosidl_default_generators REQUIRED)

# Find OpenCV
find_package(OpenCV REQUIRED)

# Find Eigen3
find_package(Eigen3 REQUIRED)

# Custom message generation
set(msg_files
  "msg/CropHealth.msg"
  "msg/CropHealthArray.msg"
  "msg/SprayCommand.msg"
  "msg/SprayPlan.msg"
  "msg/FarmlandMap.msg"
  "msg/DroneStatus.msg"
)

set(srv_files
  "srv/AnalyzeCropHealth.srv"
  "srv/GenerateSprayPlan.srv"
  "srv/UpdateFarmlandMap.srv"
)

rosidl_generate_interfaces(${PROJECT_NAME}
  ${msg_files}
  ${srv_files}
  DEPENDENCIES std_msgs geometry_msgs sensor_msgs
)

# Include directories
include_directories(
  include
  ${OpenCV_INCLUDE_DIRS}
  ${EIGEN3_INCLUDE_DIR}
)

# Create library for crop health detection
add_library(crop_health_detection
  src/crop_health_detector.cpp
  src/image_processor.cpp
  src/ml_classifier.cpp
)

ament_target_dependencies(crop_health_detection
  rclcpp
  sensor_msgs
  cv_bridge
  std_msgs
  geometry_msgs
)

target_link_libraries(crop_health_detection
  ${OpenCV_LIBS}
)

rosidl_get_typesupport_target(cpp_typesupport_target ${PROJECT_NAME} "rosidl_typesupport_cpp")
target_link_libraries(crop_health_detection "${cpp_typesupport_target}")

# Create library for precision spraying
add_library(precision_spraying
  src/spray_controller.cpp
  src/spray_planner.cpp
  src/pesticide_selector.cpp
)

ament_target_dependencies(precision_spraying
  rclcpp
  geometry_msgs
  std_msgs
  nav_msgs
)

target_link_libraries(precision_spraying "${cpp_typesupport_target}")

# Create library for farmland navigation
add_library(farmland_navigation
  src/farmland_navigator.cpp
  src/path_planner.cpp
  src/obstacle_avoidance.cpp
)

ament_target_dependencies(farmland_navigation
  rclcpp
  geometry_msgs
  nav_msgs
  sensor_msgs
  tf2
  tf2_ros
)

target_link_libraries(farmland_navigation "${cpp_typesupport_target}")

# Main farmland monitoring node
add_executable(farmland_monitor_node
  src/farmland_monitor_node.cpp
  src/farmland_monitor.cpp
)

ament_target_dependencies(farmland_monitor_node
  rclcpp
  std_msgs
  sensor_msgs
  geometry_msgs
  nav_msgs
  visualization_msgs
  tf2
  tf2_ros
)

target_link_libraries(farmland_monitor_node
  crop_health_detection
  precision_spraying
  farmland_navigation
  "${cpp_typesupport_target}"
)

# AirSim interface node
add_executable(airsim_interface_node
  src/airsim_interface_node.cpp
  src/airsim_interface.cpp
)

ament_target_dependencies(airsim_interface_node
  rclcpp
  std_msgs
  sensor_msgs
  geometry_msgs
  nav_msgs
)

target_link_libraries(airsim_interface_node "${cpp_typesupport_target}")

# Data logger node for research
add_executable(data_logger_node
  src/data_logger_node.cpp
  src/data_logger.cpp
)

ament_target_dependencies(data_logger_node
  rclcpp
  std_msgs
  sensor_msgs
  geometry_msgs
)

target_link_libraries(data_logger_node "${cpp_typesupport_target}")

# Install targets
install(TARGETS
  crop_health_detection
  precision_spraying
  farmland_navigation
  farmland_monitor_node
  airsim_interface_node
  data_logger_node
  DESTINATION lib/${PROJECT_NAME}
)

# Install header files
install(DIRECTORY include/
  DESTINATION include/
)

# Install launch files
install(DIRECTORY launch
  DESTINATION share/${PROJECT_NAME}
)

# Install config files
install(DIRECTORY config
  DESTINATION share/${PROJECT_NAME}
)

# Install Python scripts
install(PROGRAMS
  scripts/crop_health_analyzer.py
  scripts/spray_optimizer.py
  scripts/data_processor.py
  scripts/ml_trainer.py
  scripts/results_visualizer.py
  DESTINATION lib/${PROJECT_NAME}
)

# Install Python package
ament_python_install_package(${PROJECT_NAME})

if(BUILD_TESTING)
  find_package(ament_lint_auto REQUIRED)
  ament_lint_auto_find_test_dependencies()
endif()

ament_export_dependencies(rosidl_default_runtime)
ament_package()