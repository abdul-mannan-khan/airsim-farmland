#pragma once

#include <rclcpp/rclcpp.hpp>
#include <sensor_msgs/msg/image.hpp>
#include <sensor_msgs/msg/point_cloud2.hpp>
#include <geometry_msgs/msg/pose_stamped.hpp>
#include <nav_msgs/msg/odometry.hpp>
#include <std_msgs/msg/string.hpp>
#include <cv_bridge/cv_bridge.h>
#include <opencv2/opencv.hpp>
#include <tf2_ros/transform_listener.h>
#include <tf2_ros/buffer.h>

#include "airsim_farmland/msg/crop_health.hpp"
#include "airsim_farmland/msg/crop_health_array.hpp"
#include "airsim_farmland/msg/spray_command.hpp"
#include "airsim_farmland/msg/spray_plan.hpp"
#include "airsim_farmland/msg/farmland_map.hpp"
#include "airsim_farmland/msg/drone_status.hpp"

#include "airsim_farmland/srv/analyze_crop_health.hpp"
#include "airsim_farmland/srv/generate_spray_plan.hpp"
#include "airsim_farmland/srv/update_farmland_map.hpp"

namespace airsim_farmland
{

class FarmlandMonitor : public rclcpp::Node
{
public:
  explicit FarmlandMonitor(const rclcpp::NodeOptions & options = rclcpp::NodeOptions());
  ~FarmlandMonitor();

  // Main control methods
  void startMission(const std::string& mission_type);
  void pauseMission();
  void resumeMission();
  void abortMission();

private:
  // Core functionality
  void initializeParameters();
  void setupSubscribers();
  void setupPublishers();
  void setupServices();
  void setupTimers();

  // Callback functions
  void imageCallback(const sensor_msgs::msg::Image::SharedPtr msg);
  void depthCallback(const sensor_msgs::msg::Image::SharedPtr msg);
  void pointCloudCallback(const sensor_msgs::msg::PointCloud2::SharedPtr msg);
  void odometryCallback(const nav_msgs::msg::Odometry::SharedPtr msg);
  void droneStatusCallback(const airsim_farmland::msg::DroneStatus::SharedPtr msg);

  // Timer callbacks
  void missionTimer();
  void healthMonitorTimer();
  void statusPublishTimer();

  // Service callbacks
  void analyzeCropHealthService(
    const std::shared_ptr<airsim_farmland::srv::AnalyzeCropHealth::Request> request,
    std::shared_ptr<airsim_farmland::srv::AnalyzeCropHealth::Response> response);

  void generateSprayPlanService(
    const std::shared_ptr<airsim_farmland::srv::GenerateSprayPlan::Request> request,
    std::shared_ptr<airsim_farmland::srv::GenerateSprayPlan::Response> response);

  void updateFarmlandMapService(
    const std::shared_ptr<airsim_farmland::srv::UpdateFarmlandMap::Request> request,
    std::shared_ptr<airsim_farmland::srv::UpdateFarmlandMap::Response> response);

  // Core processing methods
  bool processCropImage(const cv::Mat& image, const geometry_msgs::msg::Point& location);
  airsim_farmland::msg::CropHealth assessCropHealth(const cv::Mat& image, const cv::Mat& depth = cv::Mat());
  void updateFarmlandMap(const airsim_farmland::msg::CropHealth& health_data);
  void generateSprayCommands(const airsim_farmland::msg::CropHealthArray& health_array);

  // Utility methods
  geometry_msgs::msg::Point getCurrentPosition();
  bool isHealthyCrop(const cv::Mat& crop_region);
  std::string identifyDisease(const cv::Mat& crop_region);
  float calculateVegetationIndex(const cv::Mat& image);
  void publishVisualization();

  // ROS2 components
  // Subscribers
  rclcpp::Subscription<sensor_msgs::msg::Image>::SharedPtr rgb_image_sub_;
  rclcpp::Subscription<sensor_msgs::msg::Image>::SharedPtr depth_image_sub_;
  rclcpp::Subscription<sensor_msgs::msg::PointCloud2>::SharedPtr pointcloud_sub_;
  rclcpp::Subscription<nav_msgs::msg::Odometry>::SharedPtr odometry_sub_;
  rclcpp::Subscription<airsim_farmland::msg::DroneStatus>::SharedPtr drone_status_sub_;

  // Publishers
  rclcpp::Publisher<airsim_farmland::msg::CropHealthArray>::SharedPtr crop_health_pub_;
  rclcpp::Publisher<airsim_farmland::msg::SprayPlan>::SharedPtr spray_plan_pub_;
  rclcpp::Publisher<airsim_farmland::msg::DroneStatus>::SharedPtr drone_status_pub_;
  rclcpp::Publisher<sensor_msgs::msg::Image>::SharedPtr processed_image_pub_;
  rclcpp::Publisher<visualization_msgs::msg::MarkerArray>::SharedPtr visualization_pub_;

  // Services
  rclcpp::Service<airsim_farmland::srv::AnalyzeCropHealth>::SharedPtr analyze_health_srv_;
  rclcpp::Service<airsim_farmland::srv::GenerateSprayPlan>::SharedPtr generate_plan_srv_;
  rclcpp::Service<airsim_farmland::srv::UpdateFarmlandMap>::SharedPtr update_map_srv_;

  // Timers
  rclcpp::TimerBase::SharedPtr mission_timer_;
  rclcpp::TimerBase::SharedPtr health_monitor_timer_;
  rclcpp::TimerBase::SharedPtr status_publish_timer_;

  // TF2
  std::shared_ptr<tf2_ros::TransformListener> tf_listener_;
  std::shared_ptr<tf2_ros::Buffer> tf_buffer_;

  // Member variables
  std::string mission_id_;
  std::string current_mission_type_;
  bool mission_active_;
  bool emergency_mode_;

  // Current data
  cv::Mat current_rgb_image_;
  cv::Mat current_depth_image_;
  geometry_msgs::msg::Point current_position_;
  airsim_farmland::msg::FarmlandMap farmland_map_;
  airsim_farmland::msg::DroneStatus current_drone_status_;

  // Processing parameters
  double vegetation_threshold_;
  double disease_confidence_threshold_;
  int min_crop_area_pixels_;
  std::string crop_type_;
  bool use_ml_detection_;
  std::string ml_model_path_;

  // Mission parameters
  double flight_altitude_;
  double coverage_overlap_;
  double max_flight_speed_;
  int max_mission_time_minutes_;

  // Safety parameters
  double min_battery_level_;
  double max_wind_speed_;
  double emergency_landing_battery_;
};

} // namespace airsim_farmland