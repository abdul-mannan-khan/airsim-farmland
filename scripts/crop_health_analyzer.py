#!/usr/bin/env python3

"""
Crop Health Analyzer Node
Advanced machine learning-based crop health detection for precision agriculture
"""

import rclpy
from rclpy.node import Node
from rclpy.qos import QoSProfile, ReliabilityPolicy, DurabilityPolicy
import cv2
import numpy as np
import logging
from pathlib import Path
import yaml
import json
from typing import List, Dict, Tuple, Optional
import time

# ROS2 message types
from sensor_msgs.msg import Image
from geometry_msgs.msg import Point, Polygon
from std_msgs.msg import Header, String
from cv_bridge import CvBridge

# Custom messages
from airsim_farmland.msg import CropHealth, CropHealthArray
from airsim_farmland.srv import AnalyzeCropHealth

# Machine learning imports
try:
    import torch
    import torchvision.transforms as transforms
    from PIL import Image as PILImage
    TORCH_AVAILABLE = True
except ImportError:
    TORCH_AVAILABLE = False
    logging.warning("PyTorch not available, using traditional CV methods only")

try:
    import onnxruntime as ort
    ONNX_AVAILABLE = True
except ImportError:
    ONNX_AVAILABLE = False
    logging.warning("ONNX Runtime not available, using traditional CV methods only")

class CropHealthAnalyzer(Node):
    """
    Advanced crop health analyzer using computer vision and machine learning
    """

    def __init__(self):
        super().__init__('crop_health_analyzer')

        # Initialize logging
        logging.basicConfig(level=logging.INFO)
        self.logger = logging.getLogger(__name__)

        # Parameters
        self.declare_parameters()
        self.load_parameters()

        # Initialize components
        self.cv_bridge = CvBridge()
        self.setup_ml_models()
        self.setup_image_processing()

        # ROS2 setup
        self.setup_publishers()
        self.setup_subscribers()
        self.setup_services()

        # State variables
        self.current_rgb_image = None
        self.current_depth_image = None
        self.processing_active = False

        self.logger.info("Crop Health Analyzer initialized successfully")

    def declare_parameters(self):
        """Declare ROS2 parameters"""
        self.declare_parameter('crop_type', 'corn')
        self.declare_parameter('ml_model_path', '')
        self.declare_parameter('enable_advanced_analysis', True)
        self.declare_parameter('save_analysis_results', True)
        self.declare_parameter('confidence_threshold', 0.7)
        self.declare_parameter('min_crop_area', 100)
        self.declare_parameter('vegetation_threshold', 0.4)
        self.declare_parameter('analysis_resolution', [1024, 768])
        self.declare_parameter('enable_gpu', True)

    def load_parameters(self):
        """Load parameters from ROS2 parameter server"""
        self.crop_type = self.get_parameter('crop_type').value
        self.ml_model_path = self.get_parameter('ml_model_path').value
        self.enable_advanced_analysis = self.get_parameter('enable_advanced_analysis').value
        self.save_analysis_results = self.get_parameter('save_analysis_results').value
        self.confidence_threshold = self.get_parameter('confidence_threshold').value
        self.min_crop_area = self.get_parameter('min_crop_area').value
        self.vegetation_threshold = self.get_parameter('vegetation_threshold').value
        self.analysis_resolution = self.get_parameter('analysis_resolution').value
        self.enable_gpu = self.get_parameter('enable_gpu').value

        # Color thresholds for different conditions (HSV)
        self.color_thresholds = {
            'healthy_green': {'min': np.array([35, 50, 50]), 'max': np.array([85, 255, 255])},
            'diseased_yellow': {'min': np.array([15, 100, 100]), 'max': np.array([35, 255, 255])},
            'stress_brown': {'min': np.array([5, 50, 20]), 'max': np.array([25, 200, 150])},
            'pest_damage': {'min': np.array([0, 50, 50]), 'max': np.array([15, 255, 200])}
        }

    def setup_ml_models(self):
        """Initialize machine learning models"""
        self.ml_model = None
        self.onnx_session = None

        if self.ml_model_path and Path(self.ml_model_path).exists():
            try:
                if self.ml_model_path.endswith('.onnx') and ONNX_AVAILABLE:
                    # Load ONNX model
                    providers = ['CUDAExecutionProvider', 'CPUExecutionProvider'] if self.enable_gpu else ['CPUExecutionProvider']
                    self.onnx_session = ort.InferenceSession(self.ml_model_path, providers=providers)
                    self.logger.info(f"Loaded ONNX model: {self.ml_model_path}")

                elif self.ml_model_path.endswith('.pth') and TORCH_AVAILABLE:
                    # Load PyTorch model
                    device = torch.device('cuda' if self.enable_gpu and torch.cuda.is_available() else 'cpu')
                    self.ml_model = torch.load(self.ml_model_path, map_location=device)
                    self.ml_model.eval()
                    self.logger.info(f"Loaded PyTorch model: {self.ml_model_path}")

            except Exception as e:
                self.logger.error(f"Failed to load ML model: {e}")

        # Disease classification mapping
        self.disease_classes = {
            0: 'healthy',
            1: 'corn_leaf_blight',
            2: 'corn_rust',
            3: 'corn_smut',
            4: 'bacterial_wilt',
            5: 'viral_mosaic',
            6: 'nutrient_deficiency',
            7: 'water_stress',
            8: 'pest_damage'
        }

    def setup_image_processing(self):
        """Setup image processing parameters"""
        # Image preprocessing transforms
        if TORCH_AVAILABLE:
            self.transforms = transforms.Compose([
                transforms.Resize(tuple(self.analysis_resolution)),
                transforms.ToTensor(),
                transforms.Normalize(mean=[0.485, 0.456, 0.406], std=[0.229, 0.224, 0.225])
            ])

        # Morphological kernels
        self.erosion_kernel = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (3, 3))
        self.dilation_kernel = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (5, 5))

        # Edge detection parameters
        self.canny_low = 50
        self.canny_high = 150

    def setup_publishers(self):
        """Setup ROS2 publishers"""
        qos = QoSProfile(
            reliability=ReliabilityPolicy.RELIABLE,
            durability=DurabilityPolicy.TRANSIENT_LOCAL,
            depth=10
        )

        self.crop_health_pub = self.create_publisher(
            CropHealthArray,
            'crop_health_assessment',
            qos
        )

        self.processed_image_pub = self.create_publisher(
            Image,
            'processed_image',
            qos
        )

        self.analysis_status_pub = self.create_publisher(
            String,
            'analysis_status',
            qos
        )

    def setup_subscribers(self):
        """Setup ROS2 subscribers"""
        qos = QoSProfile(
            reliability=ReliabilityPolicy.RELIABLE,
            depth=10
        )

        self.rgb_image_sub = self.create_subscription(
            Image,
            'camera/image_raw',
            self.rgb_image_callback,
            qos
        )

        self.depth_image_sub = self.create_subscription(
            Image,
            'camera/depth/image_raw',
            self.depth_image_callback,
            qos
        )

    def setup_services(self):
        """Setup ROS2 services"""
        self.analyze_service = self.create_service(
            AnalyzeCropHealth,
            'analyze_crop_health',
            self.analyze_crop_health_service
        )

    def rgb_image_callback(self, msg: Image):
        """Callback for RGB image data"""
        try:
            self.current_rgb_image = self.cv_bridge.imgmsg_to_cv2(msg, 'bgr8')
            if not self.processing_active:
                self.process_current_images()
        except Exception as e:
            self.logger.error(f"Error processing RGB image: {e}")

    def depth_image_callback(self, msg: Image):
        """Callback for depth image data"""
        try:
            self.current_depth_image = self.cv_bridge.imgmsg_to_cv2(msg, 'passthrough')
        except Exception as e:
            self.logger.error(f"Error processing depth image: {e}")

    def process_current_images(self):
        """Process the current images for crop health analysis"""
        if self.current_rgb_image is None:
            return

        self.processing_active = True
        start_time = time.time()

        try:
            # Analyze crop health
            health_assessment = self.analyze_image(
                self.current_rgb_image,
                self.current_depth_image
            )

            # Publish results
            self.crop_health_pub.publish(health_assessment)

            # Create and publish processed image
            processed_image = self.create_visualization(
                self.current_rgb_image,
                health_assessment
            )

            processed_msg = self.cv_bridge.cv2_to_imgmsg(processed_image, 'bgr8')
            self.processed_image_pub.publish(processed_msg)

            # Publish status
            processing_time = time.time() - start_time
            status_msg = String()
            status_msg.data = f"Analysis completed in {processing_time:.2f}s, found {len(health_assessment.crops)} crop regions"
            self.analysis_status_pub.publish(status_msg)

        except Exception as e:
            self.logger.error(f"Error in image processing: {e}")

        finally:
            self.processing_active = False

    def analyze_image(self, rgb_image: np.ndarray, depth_image: Optional[np.ndarray] = None) -> CropHealthArray:
        """
        Main image analysis function

        Args:
            rgb_image: RGB image array
            depth_image: Optional depth image array

        Returns:
            CropHealthArray with health assessment results
        """
        # Preprocess image
        processed_image = self.preprocess_image(rgb_image)

        # Detect crop regions
        crop_regions = self.detect_crop_regions(processed_image)

        # Analyze each region
        crop_health_list = []
        for region in crop_regions:
            if region['area'] > self.min_crop_area:
                health = self.analyze_crop_region(rgb_image, region, depth_image)
                crop_health_list.append(health)

        # Create summary
        health_array = CropHealthArray()
        health_array.header.stamp = self.get_clock().now().to_msg()
        health_array.header.frame_id = 'camera_link'
        health_array.crops = crop_health_list

        # Calculate statistics
        health_array.total_areas_assessed = len(crop_health_list)
        health_array.healthy_areas = sum(1 for crop in crop_health_list if crop.health_status == 0)
        health_array.diseased_areas = sum(1 for crop in crop_health_list if crop.health_status == 1)
        health_array.pest_damaged_areas = sum(1 for crop in crop_health_list if crop.health_status == 2)
        health_array.nutrient_deficient_areas = sum(1 for crop in crop_health_list if crop.health_status == 3)
        health_array.water_stressed_areas = sum(1 for crop in crop_health_list if crop.health_status == 4)

        total_area = sum(crop.area_m2 for crop in crop_health_list)
        diseased_area = sum(crop.area_m2 for crop in crop_health_list if crop.health_status != 0)
        health_array.total_area_m2 = total_area
        health_array.diseased_percentage = (diseased_area / total_area * 100) if total_area > 0 else 0.0

        if crop_health_list:
            health_array.overall_health_score = sum(1.0 - crop.health_status * 0.25 for crop in crop_health_list) / len(crop_health_list)
        else:
            health_array.overall_health_score = 0.0

        return health_array

    def preprocess_image(self, image: np.ndarray) -> np.ndarray:
        """Preprocess image for analysis"""
        # Resize to analysis resolution
        resized = cv2.resize(image, tuple(self.analysis_resolution))

        # Enhance contrast
        lab = cv2.cvtColor(resized, cv2.COLOR_BGR2LAB)
        l, a, b = cv2.split(lab)
        l = cv2.createCLAHE(clipLimit=2.0, tileGridSize=(8, 8)).apply(l)
        enhanced = cv2.merge([l, a, b])
        enhanced = cv2.cvtColor(enhanced, cv2.COLOR_LAB2BGR)

        # Reduce noise
        denoised = cv2.bilateralFilter(enhanced, 9, 75, 75)

        return denoised

    def detect_crop_regions(self, image: np.ndarray) -> List[Dict]:
        """Detect individual crop regions in the image"""
        # Convert to HSV for better color segmentation
        hsv = cv2.cvtColor(image, cv2.COLOR_BGR2HSV)

        # Create vegetation mask
        vegetation_mask = self.create_vegetation_mask(hsv)

        # Clean up mask
        vegetation_mask = cv2.erode(vegetation_mask, self.erosion_kernel, iterations=1)
        vegetation_mask = cv2.dilate(vegetation_mask, self.dilation_kernel, iterations=2)

        # Find contours
        contours, _ = cv2.findContours(vegetation_mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)

        regions = []
        for contour in contours:
            area = cv2.contourArea(contour)
            if area > self.min_crop_area:
                # Get bounding rectangle
                x, y, w, h = cv2.boundingRect(contour)

                # Calculate region properties
                center = (x + w//2, y + h//2)

                region = {
                    'contour': contour,
                    'bbox': (x, y, w, h),
                    'area': area,
                    'center': center,
                    'mask': None
                }

                # Create individual mask for this region
                mask = np.zeros(vegetation_mask.shape, dtype=np.uint8)
                cv2.fillPoly(mask, [contour], 255)
                region['mask'] = mask

                regions.append(region)

        return regions

    def create_vegetation_mask(self, hsv_image: np.ndarray) -> np.ndarray:
        """Create a mask for vegetation areas"""
        # Combine healthy green and some yellowing
        green_mask = cv2.inRange(hsv_image,
                                self.color_thresholds['healthy_green']['min'],
                                self.color_thresholds['healthy_green']['max'])

        yellow_mask = cv2.inRange(hsv_image,
                                 self.color_thresholds['diseased_yellow']['min'],
                                 self.color_thresholds['diseased_yellow']['max'])

        # Combine masks
        vegetation_mask = cv2.bitwise_or(green_mask, yellow_mask)

        return vegetation_mask

    def analyze_crop_region(self, rgb_image: np.ndarray, region: Dict, depth_image: Optional[np.ndarray] = None) -> CropHealth:
        """Analyze individual crop region for health assessment"""
        # Extract region from image
        x, y, w, h = region['bbox']
        crop_roi = rgb_image[y:y+h, x:x+w]

        # Create CropHealth message
        health = CropHealth()
        health.header.stamp = self.get_clock().now().to_msg()
        health.header.frame_id = 'camera_link'

        # Set location (placeholder - would need actual GPS coordinates)
        health.location.x = float(x + w//2)
        health.location.y = float(y + h//2)
        health.location.z = 0.0

        # Set area (convert from pixels to m2 - placeholder conversion)
        health.area_m2 = float(region['area'] * 0.0001)  # Rough conversion

        # Analyze health using multiple methods
        traditional_analysis = self.traditional_health_analysis(crop_roi)

        if self.onnx_session or self.ml_model:
            ml_analysis = self.ml_health_analysis(crop_roi)
            # Combine traditional and ML analysis
            health.health_status = ml_analysis.get('status', traditional_analysis['status'])
            health.health_confidence = max(traditional_analysis['confidence'], ml_analysis.get('confidence', 0.0))
            health.disease_type = ml_analysis.get('disease_type', traditional_analysis['disease_type'])
        else:
            health.health_status = traditional_analysis['status']
            health.health_confidence = traditional_analysis['confidence']
            health.disease_type = traditional_analysis['disease_type']

        # Calculate vegetation index
        health.vegetation_index = self.calculate_ndvi_approximation(crop_roi)

        # Analyze color histogram
        health.color_histogram = self.calculate_color_histogram(crop_roi).tolist()

        # Calculate texture score
        health.texture_score = self.calculate_texture_score(crop_roi)

        # Set symptoms based on analysis
        health.symptoms = traditional_analysis.get('symptoms', [])

        # Determine recommended treatments
        health.recommended_treatments = self.determine_treatments(health.health_status, health.disease_type)

        # Set urgency level
        health.urgency_level = self.calculate_urgency(health.health_status, health.health_confidence)

        return health

    def traditional_health_analysis(self, crop_image: np.ndarray) -> Dict:
        """Traditional computer vision-based health analysis"""
        hsv = cv2.cvtColor(crop_image, cv2.COLOR_BGR2HSV)

        # Analyze color distribution
        healthy_pixels = cv2.inRange(hsv,
                                   self.color_thresholds['healthy_green']['min'],
                                   self.color_thresholds['healthy_green']['max'])

        diseased_pixels = cv2.inRange(hsv,
                                    self.color_thresholds['diseased_yellow']['min'],
                                    self.color_thresholds['diseased_yellow']['max'])

        brown_pixels = cv2.inRange(hsv,
                                 self.color_thresholds['stress_brown']['min'],
                                 self.color_thresholds['stress_brown']['max'])

        total_pixels = crop_image.shape[0] * crop_image.shape[1]
        healthy_ratio = np.sum(healthy_pixels > 0) / total_pixels
        diseased_ratio = np.sum(diseased_pixels > 0) / total_pixels
        brown_ratio = np.sum(brown_pixels > 0) / total_pixels

        # Determine health status
        if healthy_ratio > 0.7:
            status = 0  # Healthy
            confidence = healthy_ratio
            disease_type = 'none'
            symptoms = []
        elif diseased_ratio > 0.3:
            status = 1  # Diseased
            confidence = diseased_ratio
            disease_type = 'leaf_yellowing'
            symptoms = ['yellowing', 'chlorosis']
        elif brown_ratio > 0.2:
            status = 4  # Water stress
            confidence = brown_ratio
            disease_type = 'water_stress'
            symptoms = ['browning', 'wilting']
        else:
            status = 3  # Nutrient deficiency
            confidence = max(diseased_ratio, brown_ratio)
            disease_type = 'nutrient_deficiency'
            symptoms = ['discoloration']

        return {
            'status': status,
            'confidence': confidence,
            'disease_type': disease_type,
            'symptoms': symptoms
        }

    def ml_health_analysis(self, crop_image: np.ndarray) -> Dict:
        """Machine learning-based health analysis"""
        if self.onnx_session:
            return self.onnx_inference(crop_image)
        elif self.ml_model:
            return self.pytorch_inference(crop_image)
        else:
            return {}

    def onnx_inference(self, crop_image: np.ndarray) -> Dict:
        """ONNX model inference"""
        try:
            # Preprocess image for model
            resized = cv2.resize(crop_image, (224, 224))
            normalized = resized.astype(np.float32) / 255.0
            normalized = np.transpose(normalized, (2, 0, 1))  # HWC to CHW
            input_data = np.expand_dims(normalized, axis=0)  # Add batch dimension

            # Run inference
            input_name = self.onnx_session.get_inputs()[0].name
            outputs = self.onnx_session.run(None, {input_name: input_data})

            # Process outputs
            predictions = outputs[0][0]  # Remove batch dimension
            predicted_class = np.argmax(predictions)
            confidence = float(np.max(predictions))

            return {
                'status': int(predicted_class),
                'confidence': confidence,
                'disease_type': self.disease_classes.get(predicted_class, 'unknown')
            }

        except Exception as e:
            self.logger.error(f"ONNX inference error: {e}")
            return {}

    def pytorch_inference(self, crop_image: np.ndarray) -> Dict:
        """PyTorch model inference"""
        try:
            if not TORCH_AVAILABLE:
                return {}

            # Preprocess image
            pil_image = PILImage.fromarray(cv2.cvtColor(crop_image, cv2.COLOR_BGR2RGB))
            input_tensor = self.transforms(pil_image).unsqueeze(0)

            # Run inference
            with torch.no_grad():
                outputs = self.ml_model(input_tensor)
                predictions = torch.nn.functional.softmax(outputs, dim=1)
                predicted_class = torch.argmax(predictions, dim=1).item()
                confidence = torch.max(predictions).item()

            return {
                'status': int(predicted_class),
                'confidence': float(confidence),
                'disease_type': self.disease_classes.get(predicted_class, 'unknown')
            }

        except Exception as e:
            self.logger.error(f"PyTorch inference error: {e}")
            return {}

    def calculate_ndvi_approximation(self, image: np.ndarray) -> float:
        """Calculate approximate NDVI using visible light"""
        # Convert to float
        img_float = image.astype(np.float32) / 255.0

        # Extract channels (BGR format)
        blue = img_float[:, :, 0]
        green = img_float[:, :, 1]
        red = img_float[:, :, 2]

        # Approximate NDVI using visible channels
        # This is not true NDVI but a useful vegetation index
        numerator = green - red
        denominator = green + red + 1e-8  # Add small value to avoid division by zero

        ndvi_approx = np.mean(numerator / denominator)

        return float(np.clip(ndvi_approx, -1.0, 1.0))

    def calculate_color_histogram(self, image: np.ndarray) -> np.ndarray:
        """Calculate color histogram for the image"""
        # Convert to HSV
        hsv = cv2.cvtColor(image, cv2.COLOR_BGR2HSV)

        # Calculate histogram for each channel
        hist_h = cv2.calcHist([hsv], [0], None, [50], [0, 180])
        hist_s = cv2.calcHist([hsv], [1], None, [50], [0, 256])
        hist_v = cv2.calcHist([hsv], [2], None, [50], [0, 256])

        # Normalize histograms
        hist_h = hist_h.flatten() / np.sum(hist_h)
        hist_s = hist_s.flatten() / np.sum(hist_s)
        hist_v = hist_v.flatten() / np.sum(hist_v)

        # Concatenate histograms
        combined_hist = np.concatenate([hist_h, hist_s, hist_v])

        return combined_hist

    def calculate_texture_score(self, image: np.ndarray) -> float:
        """Calculate texture score using local binary patterns or similar"""
        # Convert to grayscale
        gray = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY)

        # Calculate gradient magnitude
        grad_x = cv2.Sobel(gray, cv2.CV_64F, 1, 0, ksize=3)
        grad_y = cv2.Sobel(gray, cv2.CV_64F, 0, 1, ksize=3)
        gradient_magnitude = np.sqrt(grad_x**2 + grad_y**2)

        # Calculate texture score as standard deviation of gradients
        texture_score = np.std(gradient_magnitude)

        return float(texture_score)

    def determine_treatments(self, health_status: int, disease_type: str) -> List[str]:
        """Determine recommended treatments based on health assessment"""
        treatments = []

        if health_status == 0:  # Healthy
            treatments = ['continue_monitoring']
        elif health_status == 1:  # Diseased
            if 'blight' in disease_type.lower():
                treatments = ['fungicide_application', 'improve_air_circulation']
            elif 'rust' in disease_type.lower():
                treatments = ['fungicide_spray', 'remove_infected_plants']
            else:
                treatments = ['general_fungicide', 'disease_identification']
        elif health_status == 2:  # Pest damage
            treatments = ['insecticide_application', 'biological_control']
        elif health_status == 3:  # Nutrient deficiency
            treatments = ['fertilizer_application', 'soil_testing']
        elif health_status == 4:  # Water stress
            treatments = ['irrigation_adjustment', 'mulching']

        return treatments

    def calculate_urgency(self, health_status: int, confidence: float) -> int:
        """Calculate urgency level (1=low, 2=medium, 3=high, 4=critical)"""
        if health_status == 0:  # Healthy
            return 1
        elif confidence < 0.5:  # Low confidence
            return 1
        elif health_status in [3, 4]:  # Nutrient deficiency, water stress
            return 2 if confidence > 0.7 else 1
        elif health_status == 2:  # Pest damage
            return 3 if confidence > 0.8 else 2
        elif health_status == 1:  # Disease
            return 4 if confidence > 0.9 else 3
        else:
            return 2

    def create_visualization(self, original_image: np.ndarray, health_assessment: CropHealthArray) -> np.ndarray:
        """Create visualization of health assessment results"""
        vis_image = original_image.copy()

        # Color map for health status
        health_colors = {
            0: (0, 255, 0),      # Healthy - Green
            1: (0, 0, 255),      # Diseased - Red
            2: (0, 165, 255),    # Pest damage - Orange
            3: (0, 255, 255),    # Nutrient deficiency - Yellow
            4: (128, 0, 128)     # Water stress - Purple
        }

        for crop in health_assessment.crops:
            # Draw bounding box
            x = int(crop.location.x - 50)  # Approximate bbox from center
            y = int(crop.location.y - 50)
            w = h = 100  # Fixed size for visualization

            color = health_colors.get(crop.health_status, (255, 255, 255))
            cv2.rectangle(vis_image, (x, y), (x + w, y + h), color, 2)

            # Add text label
            label = f"{crop.disease_type} ({crop.health_confidence:.2f})"
            cv2.putText(vis_image, label, (x, y - 10), cv2.FONT_HERSHEY_SIMPLEX, 0.5, color, 1)

        return vis_image

    def analyze_crop_health_service(self, request, response):
        """Service callback for crop health analysis"""
        try:
            # Convert ROS image to OpenCV
            rgb_image = self.cv_bridge.imgmsg_to_cv2(request.rgb_image, 'bgr8')

            depth_image = None
            if request.depth_image.data:
                depth_image = self.cv_bridge.imgmsg_to_cv2(request.depth_image, 'passthrough')

            # Perform analysis
            start_time = time.time()
            health_assessment = self.analyze_image(rgb_image, depth_image)
            processing_time = time.time() - start_time

            # Fill response
            response.health_assessment = health_assessment
            response.success = True
            response.message = f"Analysis completed successfully"
            response.processing_time_sec = processing_time
            response.areas_detected = len(health_assessment.crops)

        except Exception as e:
            response.success = False
            response.message = f"Analysis failed: {str(e)}"
            self.logger.error(f"Service call failed: {e}")

        return response

def main(args=None):
    """Main entry point"""
    rclpy.init(args=args)

    try:
        analyzer = CropHealthAnalyzer()
        rclpy.spin(analyzer)
    except KeyboardInterrupt:
        pass
    except Exception as e:
        logging.error(f"Unexpected error: {e}")
    finally:
        if rclpy.ok():
            rclpy.shutdown()

if __name__ == '__main__':
    main()