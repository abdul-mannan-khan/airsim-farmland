#pragma once

#include <opencv2/opencv.hpp>
#include <string>
#include <vector>
#include <memory>
#include "airsim_farmland/msg/crop_health.hpp"

namespace airsim_farmland
{

enum class CropHealthStatus
{
  HEALTHY = 0,
  DISEASED = 1,
  PEST_DAMAGE = 2,
  NUTRIENT_DEFICIENCY = 3,
  WATER_STRESS = 4
};

struct CropRegion
{
  cv::Rect bounding_box;
  cv::Mat mask;
  std::vector<cv::Point> contour;
  float area_m2;
  cv::Point2f center;
};

struct HealthAnalysis
{
  CropHealthStatus status;
  float confidence;
  std::string disease_type;
  std::vector<std::string> symptoms;
  float vegetation_index;
  float health_score;
  std::vector<std::string> recommended_treatments;
  int urgency_level;
};

class CropHealthDetector
{
public:
  CropHealthDetector();
  ~CropHealthDetector();

  // Main detection methods
  std::vector<CropRegion> detectCropRegions(const cv::Mat& image);
  HealthAnalysis analyzeCropHealth(const cv::Mat& crop_image);
  airsim_farmland::msg::CropHealth processFullImage(
    const cv::Mat& rgb_image,
    const cv::Mat& depth_image = cv::Mat(),
    const cv::Mat& multispectral_image = cv::Mat());

  // Configuration methods
  void setCropType(const std::string& crop_type);
  void setHealthThresholds(float vegetation_threshold, float disease_threshold);
  void enableMLModel(bool enable, const std::string& model_path = "");
  void setAnalysisLevel(const std::string& level); // "basic", "detailed", "comprehensive"

  // Vegetation analysis
  float calculateNDVI(const cv::Mat& rgb_image, const cv::Mat& nir_image = cv::Mat());
  float calculateVegetationIndex(const cv::Mat& rgb_image);
  float calculateCanopyCoverage(const cv::Mat& image);

  // Disease detection methods
  bool detectDisease(const cv::Mat& crop_region, std::string& disease_type, float& confidence);
  bool detectPestDamage(const cv::Mat& crop_region, std::vector<std::string>& pest_types);
  bool detectNutrientDeficiency(const cv::Mat& crop_region, std::string& deficiency_type);
  bool detectWaterStress(const cv::Mat& crop_region);

  // Color and texture analysis
  std::vector<float> extractColorFeatures(const cv::Mat& image);
  float calculateTextureScore(const cv::Mat& image);
  cv::Scalar calculateMeanColor(const cv::Mat& image);
  std::vector<float> calculateColorHistogram(const cv::Mat& image);

  // Machine learning integration
  bool loadMLModel(const std::string& model_path);
  HealthAnalysis mlClassifyCropHealth(const cv::Mat& crop_image);
  std::vector<float> extractMLFeatures(const cv::Mat& image);

private:
  // Internal processing methods
  cv::Mat preprocessImage(const cv::Mat& image);
  cv::Mat enhanceContrast(const cv::Mat& image);
  cv::Mat removeNoise(const cv::Mat& image);
  std::vector<cv::Point> findCropContours(const cv::Mat& image);
  cv::Mat createVegetationMask(const cv::Mat& rgb_image);

  // Disease-specific detection methods
  bool detectLeafSpots(const cv::Mat& image);
  bool detectYellowing(const cv::Mat& image);
  bool detectWilting(const cv::Mat& image);
  bool detectInsectDamage(const cv::Mat& image);
  bool detectFungalInfection(const cv::Mat& image);

  // Color analysis helpers
  bool isHealthyGreen(const cv::Scalar& color);
  bool hasYellowing(const cv::Mat& image);
  bool hasBrowning(const cv::Mat& image);
  float calculateGreenness(const cv::Mat& image);

  // Configuration parameters
  std::string crop_type_;
  std::string analysis_level_;
  float vegetation_threshold_;
  float disease_confidence_threshold_;
  int min_region_area_;
  bool use_ml_model_;
  std::string ml_model_path_;

  // ML model components (placeholder for actual implementation)
  std::shared_ptr<void> ml_model_; // Replace with actual ML framework
  bool ml_model_loaded_;

  // Color thresholds for different conditions
  struct ColorThresholds
  {
    cv::Scalar healthy_green_min;
    cv::Scalar healthy_green_max;
    cv::Scalar disease_yellow_min;
    cv::Scalar disease_yellow_max;
    cv::Scalar stress_brown_min;
    cv::Scalar stress_brown_max;
  } color_thresholds_;

  // Texture analysis parameters
  int glcm_distance_;
  std::vector<int> glcm_angles_;

  // Processing parameters
  double gaussian_blur_sigma_;
  int morphology_kernel_size_;
  double contour_min_area_;
  double contour_approximation_epsilon_;
};

// Utility functions
std::string healthStatusToString(CropHealthStatus status);
CropHealthStatus stringToHealthStatus(const std::string& status_str);
cv::Mat visualizeDetection(const cv::Mat& original_image,
                          const std::vector<CropRegion>& regions,
                          const std::vector<HealthAnalysis>& analyses);

} // namespace airsim_farmland