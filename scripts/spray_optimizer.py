#!/usr/bin/env python3

"""
Precision Spray Optimizer
Intelligent spray planning and execution for autonomous crop treatment
"""

import rclpy
from rclpy.node import Node
from rclpy.qos import QoSProfile, ReliabilityPolicy, DurabilityPolicy
import numpy as np
import logging
import json
import time
from pathlib import Path
from typing import List, Dict, Tuple, Optional
import yaml
from dataclasses import dataclass
from scipy.spatial.distance import cdist
from scipy.optimize import minimize

# ROS2 message types
from geometry_msgs.msg import Point, Polygon, PoseStamped
from nav_msgs.msg import Path
from std_msgs.msg import Header, String, Float32
from visualization_msgs.msg import Marker, MarkerArray

# Custom messages
from airsim_farmland.msg import (
    CropHealth, CropHealthArray, SprayCommand, SprayPlan,
    FarmlandMap, DroneStatus
)
from airsim_farmland.srv import GenerateSprayPlan

@dataclass
class Chemical:
    """Chemical properties and usage parameters"""
    name: str
    type: str  # fungicide, insecticide, herbicide, fertilizer
    concentration_ppm: float
    application_rate_l_ha: float
    effectiveness_duration_hours: float
    weather_delay_hours: float
    target_diseases: List[str]
    cost_per_liter: float
    safety_buffer_m: float

@dataclass
class WeatherCondition:
    """Weather conditions for spray optimization"""
    wind_speed_ms: float
    wind_direction_deg: float
    temperature_c: float
    humidity_percent: float
    precipitation_mm_hr: float
    pressure_hpa: float

@dataclass
class SprayArea:
    """Individual area requiring treatment"""
    center: Tuple[float, float]
    polygon: List[Tuple[float, float]]
    area_m2: float
    health_status: int
    disease_type: str
    urgency: int
    confidence: float

class SprayOptimizer(Node):
    """
    Advanced spray planning and optimization system
    """

    def __init__(self):
        super().__init__('spray_optimizer')

        # Initialize logging
        logging.basicConfig(level=logging.INFO)
        self.logger = logging.getLogger(__name__)

        # Parameters
        self.declare_parameters()
        self.load_parameters()
        self.load_chemical_database()

        # Initialize optimization components
        self.setup_optimization_parameters()

        # ROS2 setup
        self.setup_publishers()
        self.setup_subscribers()
        self.setup_services()
        self.setup_timers()

        # State variables
        self.current_crop_health = None
        self.current_drone_status = None
        self.current_weather = WeatherCondition(0, 0, 20, 50, 0, 1013.25)
        self.farmland_map = None
        self.active_spray_plan = None

        self.logger.info("Spray Optimizer initialized successfully")

    def declare_parameters(self):
        """Declare ROS2 parameters"""
        self.declare_parameter('drone_id', 'farmland_drone_1')
        self.declare_parameter('max_flight_time_min', 25.0)
        self.declare_parameter('chemical_capacity_l', 10.0)
        self.declare_parameter('spray_width_m', 3.0)
        self.declare_parameter('optimize_for_time', False)
        self.declare_parameter('weather_dependent', True)
        self.declare_parameter('safety_buffer_m', 5.0)
        self.declare_parameter('min_spray_height_m', 2.0)
        self.declare_parameter('max_spray_height_m', 5.0)
        self.declare_parameter('max_wind_speed_ms', 8.0)
        self.declare_parameter('chemical_database_path', '')

    def load_parameters(self):
        """Load parameters from ROS2 parameter server"""
        self.drone_id = self.get_parameter('drone_id').value
        self.max_flight_time_min = self.get_parameter('max_flight_time_min').value
        self.chemical_capacity_l = self.get_parameter('chemical_capacity_l').value
        self.spray_width_m = self.get_parameter('spray_width_m').value
        self.optimize_for_time = self.get_parameter('optimize_for_time').value
        self.weather_dependent = self.get_parameter('weather_dependent').value
        self.safety_buffer_m = self.get_parameter('safety_buffer_m').value
        self.min_spray_height_m = self.get_parameter('min_spray_height_m').value
        self.max_spray_height_m = self.get_parameter('max_spray_height_m').value
        self.max_wind_speed_ms = self.get_parameter('max_wind_speed_ms').value
        self.chemical_database_path = self.get_parameter('chemical_database_path').value

    def load_chemical_database(self):
        """Load chemical database with properties and usage guidelines"""
        self.chemicals = {
            'fungicide_copper_sulfate': Chemical(
                name='Copper Sulfate',
                type='fungicide',
                concentration_ppm=500,
                application_rate_l_ha=2.0,
                effectiveness_duration_hours=168,  # 1 week
                weather_delay_hours=4,
                target_diseases=['corn_leaf_blight', 'rust', 'bacterial_wilt'],
                cost_per_liter=15.50,
                safety_buffer_m=10.0
            ),
            'insecticide_pyrethrin': Chemical(
                name='Pyrethrin',
                type='insecticide',
                concentration_ppm=300,
                application_rate_l_ha=1.5,
                effectiveness_duration_hours=336,  # 2 weeks
                weather_delay_hours=6,
                target_diseases=['pest_damage', 'aphid_infestation'],
                cost_per_liter=28.75,
                safety_buffer_m=15.0
            ),
            'fertilizer_nitrogen': Chemical(
                name='Liquid Nitrogen',
                type='fertilizer',
                concentration_ppm=1000,
                application_rate_l_ha=5.0,
                effectiveness_duration_hours=720,  # 30 days
                weather_delay_hours=2,
                target_diseases=['nutrient_deficiency', 'yellowing'],
                cost_per_liter=8.25,
                safety_buffer_m=5.0
            ),
            'herbicide_glyphosate': Chemical(
                name='Glyphosate',
                type='herbicide',
                concentration_ppm=750,
                application_rate_l_ha=3.0,
                effectiveness_duration_hours=504,  # 3 weeks
                weather_delay_hours=12,
                target_diseases=['weed_infestation'],
                cost_per_liter=12.00,
                safety_buffer_m=20.0
            ),
            'water_supplement': Chemical(
                name='Water Supplement',
                type='water',
                concentration_ppm=0,
                application_rate_l_ha=10.0,
                effectiveness_duration_hours=24,
                weather_delay_hours=0,
                target_diseases=['water_stress', 'drought_stress'],
                cost_per_liter=0.50,
                safety_buffer_m=2.0
            )
        }

        # Load custom chemical database if provided
        if self.chemical_database_path and Path(self.chemical_database_path).exists():
            try:
                with open(self.chemical_database_path, 'r') as f:
                    custom_chemicals = yaml.safe_load(f)
                    # Add custom chemicals to database
                    for name, props in custom_chemicals.items():
                        self.chemicals[name] = Chemical(**props)
            except Exception as e:
                self.logger.warning(f"Failed to load custom chemical database: {e}")

    def setup_optimization_parameters(self):
        """Setup optimization parameters and constraints"""
        # Flight parameters
        self.cruise_speed_ms = 10.0
        self.spray_speed_ms = 5.0
        self.takeoff_landing_time_s = 120.0
        self.refill_time_s = 300.0

        # Optimization weights
        self.weights = {
            'time': 0.3,
            'cost': 0.3,
            'effectiveness': 0.25,
            'safety': 0.15
        }

        if self.optimize_for_time:
            self.weights['time'] = 0.5
            self.weights['cost'] = 0.2

        # Weather constraints
        self.weather_constraints = {
            'max_wind_speed_ms': self.max_wind_speed_ms,
            'min_temperature_c': 5.0,
            'max_temperature_c': 35.0,
            'max_humidity_percent': 95.0,
            'max_precipitation_mm_hr': 0.1
        }

    def setup_publishers(self):
        """Setup ROS2 publishers"""
        qos = QoSProfile(
            reliability=ReliabilityPolicy.RELIABLE,
            durability=DurabilityPolicy.TRANSIENT_LOCAL,
            depth=10
        )

        self.spray_plan_pub = self.create_publisher(
            SprayPlan,
            'spray_plan',
            qos
        )

        self.spray_commands_pub = self.create_publisher(
            SprayCommand,
            'spray_commands',
            qos
        )

        self.optimization_status_pub = self.create_publisher(
            String,
            'optimization_status',
            qos
        )

        self.visualization_pub = self.create_publisher(
            MarkerArray,
            'spray_visualization',
            qos
        )

        self.efficiency_metrics_pub = self.create_publisher(
            String,
            'efficiency_metrics',
            qos
        )

    def setup_subscribers(self):
        """Setup ROS2 subscribers"""
        qos = QoSProfile(
            reliability=ReliabilityPolicy.RELIABLE,
            depth=10
        )

        self.crop_health_sub = self.create_subscription(
            CropHealthArray,
            'crop_health_assessment',
            self.crop_health_callback,
            qos
        )

        self.drone_status_sub = self.create_subscription(
            DroneStatus,
            'drone_status',
            self.drone_status_callback,
            qos
        )

        self.weather_sub = self.create_subscription(
            String,
            'weather_data',
            self.weather_callback,
            qos
        )

    def setup_services(self):
        """Setup ROS2 services"""
        self.generate_plan_service = self.create_service(
            GenerateSprayPlan,
            'generate_spray_plan',
            self.generate_spray_plan_service
        )

    def setup_timers(self):
        """Setup ROS2 timers"""
        # Optimization update timer
        self.optimization_timer = self.create_timer(
            30.0,  # 30 seconds
            self.optimization_timer_callback
        )

        # Metrics publication timer
        self.metrics_timer = self.create_timer(
            10.0,  # 10 seconds
            self.publish_metrics
        )

    def crop_health_callback(self, msg: CropHealthArray):
        """Callback for crop health assessment data"""
        self.current_crop_health = msg

        # Auto-generate spray plan if significant health issues detected
        if msg.diseased_percentage > 10.0:  # More than 10% diseased
            self.logger.info(f"Health issues detected: {msg.diseased_percentage:.1f}% diseased areas")
            self.generate_automatic_spray_plan(msg)

    def drone_status_callback(self, msg: DroneStatus):
        """Callback for drone status updates"""
        self.current_drone_status = msg

    def weather_callback(self, msg: String):
        """Callback for weather data updates"""
        try:
            weather_data = json.loads(msg.data)
            self.current_weather = WeatherCondition(
                wind_speed_ms=weather_data.get('wind_speed', 0.0),
                wind_direction_deg=weather_data.get('wind_direction', 0.0),
                temperature_c=weather_data.get('temperature', 20.0),
                humidity_percent=weather_data.get('humidity', 50.0),
                precipitation_mm_hr=weather_data.get('precipitation', 0.0),
                pressure_hpa=weather_data.get('pressure', 1013.25)
            )
        except Exception as e:
            self.logger.error(f"Error parsing weather data: {e}")

    def generate_automatic_spray_plan(self, health_data: CropHealthArray):
        """Automatically generate spray plan based on health assessment"""
        try:
            # Extract spray areas from health data
            spray_areas = self.extract_spray_areas(health_data)

            if not spray_areas:
                return

            # Generate optimized spray plan
            spray_plan = self.optimize_spray_plan(spray_areas)

            # Publish the plan
            self.spray_plan_pub.publish(spray_plan)

            # Update status
            status_msg = String()
            status_msg.data = f"Generated automatic spray plan with {len(spray_plan.spray_commands)} commands"
            self.optimization_status_pub.publish(status_msg)

        except Exception as e:
            self.logger.error(f"Error in automatic spray plan generation: {e}")

    def extract_spray_areas(self, health_data: CropHealthArray) -> List[SprayArea]:
        """Extract areas requiring treatment from health assessment"""
        spray_areas = []

        for crop in health_data.crops:
            if crop.health_status != 0:  # Not healthy
                # Convert ROS geometry to spray area
                center = (crop.location.x, crop.location.y)

                # Create polygon from crop area (simplified as circle for now)
                radius = np.sqrt(crop.area_m2 / np.pi)
                polygon = self.create_circle_polygon(center, radius, 8)

                spray_area = SprayArea(
                    center=center,
                    polygon=polygon,
                    area_m2=crop.area_m2,
                    health_status=crop.health_status,
                    disease_type=crop.disease_type,
                    urgency=crop.urgency_level,
                    confidence=crop.health_confidence
                )

                spray_areas.append(spray_area)

        return spray_areas

    def create_circle_polygon(self, center: Tuple[float, float], radius: float, num_points: int) -> List[Tuple[float, float]]:
        """Create a circular polygon approximation"""
        angles = np.linspace(0, 2 * np.pi, num_points, endpoint=False)
        points = []

        for angle in angles:
            x = center[0] + radius * np.cos(angle)
            y = center[1] + radius * np.sin(angle)
            points.append((x, y))

        return points

    def optimize_spray_plan(self, spray_areas: List[SprayArea]) -> SprayPlan:
        """Generate optimized spray plan using advanced algorithms"""
        start_time = time.time()

        # Check weather constraints
        if not self.check_weather_constraints():
            return self.create_delayed_spray_plan(spray_areas)

        # Group areas by treatment type
        treatment_groups = self.group_by_treatment(spray_areas)

        # Optimize each treatment group
        optimized_commands = []
        total_distance = 0.0
        total_time = 0.0

        for chemical_type, areas in treatment_groups.items():
            if not areas:
                continue

            # Select optimal chemical
            chemical = self.select_chemical(chemical_type, areas)

            # Optimize flight path for this chemical
            flight_path, spray_commands = self.optimize_flight_path(areas, chemical)

            # Calculate metrics
            group_distance = self.calculate_path_distance(flight_path)
            group_time = self.estimate_spray_time(spray_commands, flight_path)

            total_distance += group_distance
            total_time += group_time
            optimized_commands.extend(spray_commands)

        # Create spray plan message
        spray_plan = SprayPlan()
        spray_plan.header.stamp = self.get_clock().now().to_msg()
        spray_plan.header.frame_id = 'map'
        spray_plan.mission_id = f"auto_spray_{int(time.time())}"
        spray_plan.spray_commands = optimized_commands

        # Add path planning information
        spray_plan.total_flight_distance_m = total_distance
        spray_plan.estimated_total_time.sec = int(total_time)
        spray_plan.estimated_total_time.nanosec = int((total_time % 1) * 1e9)

        # Calculate resource requirements
        spray_plan.total_chemical_volume_l = sum(cmd.application_rate * cmd.area_m2 / 10000 for cmd in optimized_commands)
        spray_plan.estimated_battery_cycles = int(np.ceil(total_time / (self.max_flight_time_min * 60)))

        # Calculate efficiency metrics
        total_area = sum(area.area_m2 for area in spray_areas)
        spray_plan.coverage_percentage = 100.0  # Assuming full coverage
        spray_plan.efficiency_score = self.calculate_efficiency_score(spray_plan, total_area)
        spray_plan.estimated_cost = self.calculate_treatment_cost(optimized_commands)

        # Set optimal timing
        spray_plan.optimal_start_time = self.calculate_optimal_start_time()

        optimization_time = time.time() - start_time
        self.logger.info(f"Spray plan optimized in {optimization_time:.2f}s")

        return spray_plan

    def check_weather_constraints(self) -> bool:
        """Check if current weather conditions are suitable for spraying"""
        constraints = self.weather_constraints

        if self.current_weather.wind_speed_ms > constraints['max_wind_speed_ms']:
            self.logger.warning(f"Wind speed too high: {self.current_weather.wind_speed_ms:.1f} m/s")
            return False

        if self.current_weather.temperature_c < constraints['min_temperature_c']:
            self.logger.warning(f"Temperature too low: {self.current_weather.temperature_c:.1f}°C")
            return False

        if self.current_weather.temperature_c > constraints['max_temperature_c']:
            self.logger.warning(f"Temperature too high: {self.current_weather.temperature_c:.1f}°C")
            return False

        if self.current_weather.humidity_percent > constraints['max_humidity_percent']:
            self.logger.warning(f"Humidity too high: {self.current_weather.humidity_percent:.1f}%")
            return False

        if self.current_weather.precipitation_mm_hr > constraints['max_precipitation_mm_hr']:
            self.logger.warning(f"Precipitation detected: {self.current_weather.precipitation_mm_hr:.1f} mm/hr")
            return False

        return True

    def group_by_treatment(self, spray_areas: List[SprayArea]) -> Dict[str, List[SprayArea]]:
        """Group spray areas by required treatment type"""
        treatment_groups = {}

        for area in spray_areas:
            treatment_type = self.determine_treatment_type(area.health_status, area.disease_type)

            if treatment_type not in treatment_groups:
                treatment_groups[treatment_type] = []

            treatment_groups[treatment_type].append(area)

        return treatment_groups

    def determine_treatment_type(self, health_status: int, disease_type: str) -> str:
        """Determine the required treatment type based on health status and disease"""
        if health_status == 1:  # Diseased
            if 'blight' in disease_type.lower() or 'rust' in disease_type.lower():
                return 'fungicide'
            elif 'bacterial' in disease_type.lower():
                return 'antibiotic'
            else:
                return 'fungicide'  # Default for diseases
        elif health_status == 2:  # Pest damage
            return 'insecticide'
        elif health_status == 3:  # Nutrient deficiency
            return 'fertilizer'
        elif health_status == 4:  # Water stress
            return 'water'
        else:
            return 'general'

    def select_chemical(self, treatment_type: str, areas: List[SprayArea]) -> Chemical:
        """Select optimal chemical for treatment type"""
        suitable_chemicals = [
            chem for chem in self.chemicals.values()
            if chem.type == treatment_type
        ]

        if not suitable_chemicals:
            # Fallback to general purpose if no specific chemical found
            suitable_chemicals = list(self.chemicals.values())

        if not suitable_chemicals:
            raise ValueError(f"No suitable chemical found for treatment type: {treatment_type}")

        # Score chemicals based on effectiveness and cost
        best_chemical = None
        best_score = -1

        for chemical in suitable_chemicals:
            # Calculate effectiveness score
            effectiveness = sum(
                1.0 if any(disease in chemical.target_diseases for disease in [area.disease_type])
                else 0.5 for area in areas
            ) / len(areas)

            # Calculate cost per hectare
            cost_per_ha = chemical.cost_per_liter * chemical.application_rate_l_ha

            # Combined score (higher is better)
            score = effectiveness * 0.7 - (cost_per_ha / 100.0) * 0.3

            if score > best_score:
                best_score = score
                best_chemical = chemical

        return best_chemical

    def optimize_flight_path(self, areas: List[SprayArea], chemical: Chemical) -> Tuple[List[Point], List[SprayCommand]]:
        """Optimize flight path and generate spray commands"""
        # Sort areas by urgency and proximity
        sorted_areas = self.sort_areas_for_optimal_path(areas)

        flight_path = []
        spray_commands = []

        current_position = Point(x=0.0, y=0.0, z=self.max_spray_height_m)  # Start position
        flight_path.append(current_position)

        for area in sorted_areas:
            # Navigate to area
            target_position = Point(
                x=area.center[0],
                y=area.center[1],
                z=self.calculate_optimal_spray_height(area, chemical)
            )
            flight_path.append(target_position)

            # Create spray command
            spray_command = self.create_spray_command(area, chemical, target_position)
            spray_commands.append(spray_command)

            current_position = target_position

        # Return to home
        home_position = Point(x=0.0, y=0.0, z=self.max_spray_height_m)
        flight_path.append(home_position)

        return flight_path, spray_commands

    def sort_areas_for_optimal_path(self, areas: List[SprayArea]) -> List[SprayArea]:
        """Sort areas for optimal flight path using TSP-like optimization"""
        if len(areas) <= 1:
            return areas

        # Extract positions
        positions = np.array([area.center for area in areas])

        # Calculate distance matrix
        distance_matrix = cdist(positions, positions)

        # Simple nearest neighbor heuristic for TSP
        unvisited = list(range(len(areas)))
        path_indices = [0]  # Start from first area
        unvisited.remove(0)

        while unvisited:
            current_idx = path_indices[-1]
            nearest_idx = min(unvisited, key=lambda x: distance_matrix[current_idx][x])
            path_indices.append(nearest_idx)
            unvisited.remove(nearest_idx)

        # Sort by urgency within proximity groups
        sorted_areas = []
        for idx in path_indices:
            sorted_areas.append(areas[idx])

        # Further sort by urgency if distances are similar
        sorted_areas.sort(key=lambda x: (x.urgency), reverse=True)

        return sorted_areas

    def calculate_optimal_spray_height(self, area: SprayArea, chemical: Chemical) -> float:
        """Calculate optimal spray height based on area and chemical properties"""
        base_height = (self.min_spray_height_m + self.max_spray_height_m) / 2

        # Adjust based on wind conditions
        wind_adjustment = min(self.current_weather.wind_speed_ms * 0.2, 1.0)
        height = base_height + wind_adjustment

        # Adjust based on chemical properties
        if chemical.type == 'herbicide':
            height += 0.5  # Higher for herbicides to improve coverage
        elif chemical.type == 'insecticide':
            height -= 0.3  # Lower for insecticides for better penetration

        # Ensure within limits
        return max(self.min_spray_height_m, min(height, self.max_spray_height_m))

    def create_spray_command(self, area: SprayArea, chemical: Chemical, position: Point) -> SprayCommand:
        """Create spray command for a specific area"""
        command = SprayCommand()
        command.header.stamp = self.get_clock().now().to_msg()
        command.header.frame_id = 'map'

        # Target location
        command.target_location = position

        # Spray area (simplified as polygon)
        polygon = Polygon()
        for point in area.polygon:
            p = Point()
            p.x = point[0]
            p.y = point[1]
            p.z = 0.0
            polygon.points.append(p)
        command.spray_area = polygon
        command.area_m2 = area.area_m2

        # Chemical parameters
        command.chemical_type = chemical.type
        command.chemical_name = chemical.name
        command.concentration = chemical.concentration_ppm
        command.application_rate = chemical.application_rate_l_ha
        command.spray_height = position.z
        command.spray_speed = self.spray_speed_ms

        # Environmental conditions
        command.wind_speed = self.current_weather.wind_speed_ms
        command.wind_direction = self.current_weather.wind_direction_deg
        command.temperature = self.current_weather.temperature_c
        command.humidity = self.current_weather.humidity_percent

        # Safety parameters
        command.buffer_zone_m = chemical.safety_buffer_m
        command.drift_control_required = self.current_weather.wind_speed_ms > 3.0

        # Mission parameters
        command.priority = area.urgency
        command.weather_dependent = self.weather_dependent

        return command

    def calculate_path_distance(self, flight_path: List[Point]) -> float:
        """Calculate total flight distance for a path"""
        total_distance = 0.0

        for i in range(1, len(flight_path)):
            prev_point = flight_path[i-1]
            curr_point = flight_path[i]

            dx = curr_point.x - prev_point.x
            dy = curr_point.y - prev_point.y
            dz = curr_point.z - prev_point.z

            distance = np.sqrt(dx**2 + dy**2 + dz**2)
            total_distance += distance

        return total_distance

    def estimate_spray_time(self, spray_commands: List[SprayCommand], flight_path: List[Point]) -> float:
        """Estimate total time required for spraying mission"""
        # Flight time
        total_distance = self.calculate_path_distance(flight_path)
        flight_time = total_distance / self.cruise_speed_ms

        # Spray time
        spray_time = 0.0
        for command in spray_commands:
            spray_area_time = command.area_m2 / (self.spray_width_m * self.spray_speed_ms)
            spray_time += spray_area_time

        # Add takeoff/landing and setup time
        total_time = flight_time + spray_time + self.takeoff_landing_time_s

        return total_time

    def calculate_efficiency_score(self, spray_plan: SprayPlan, total_area: float) -> float:
        """Calculate overall efficiency score for the spray plan"""
        # Time efficiency (lower is better)
        time_efficiency = 1.0 - min(spray_plan.estimated_total_time.sec / (self.max_flight_time_min * 60 * 2), 1.0)

        # Coverage efficiency
        coverage_efficiency = spray_plan.coverage_percentage / 100.0

        # Cost efficiency (inverse of cost per hectare)
        cost_per_hectare = spray_plan.estimated_cost / (total_area / 10000.0)
        cost_efficiency = 1.0 / (1.0 + cost_per_hectare / 100.0)

        # Flight efficiency (area covered per distance flown)
        flight_efficiency = total_area / max(spray_plan.total_flight_distance_m, 1.0)
        flight_efficiency = min(flight_efficiency / 10.0, 1.0)  # Normalize

        # Weighted combination
        efficiency_score = (
            time_efficiency * 0.3 +
            coverage_efficiency * 0.3 +
            cost_efficiency * 0.2 +
            flight_efficiency * 0.2
        )

        return max(0.0, min(1.0, efficiency_score))

    def calculate_treatment_cost(self, spray_commands: List[SprayCommand]) -> float:
        """Calculate total cost for all spray commands"""
        total_cost = 0.0

        for command in spray_commands:
            # Find chemical in database
            chemical = None
            for chem in self.chemicals.values():
                if chem.name == command.chemical_name:
                    chemical = chem
                    break

            if chemical:
                volume_needed = command.application_rate * command.area_m2 / 10000.0  # Convert to hectares
                chemical_cost = volume_needed * chemical.cost_per_liter
                total_cost += chemical_cost

        return total_cost

    def calculate_optimal_start_time(self):
        """Calculate optimal start time based on weather patterns"""
        # Simple heuristic: start in 30 minutes if conditions are good
        current_time = self.get_clock().now()
        start_time = builtin_interfaces.msg.Time()
        start_time.sec = current_time.sec + 1800  # 30 minutes from now
        start_time.nanosec = current_time.nanosec
        return start_time

    def create_delayed_spray_plan(self, spray_areas: List[SprayArea]) -> SprayPlan:
        """Create a delayed spray plan due to weather constraints"""
        spray_plan = SprayPlan()
        spray_plan.header.stamp = self.get_clock().now().to_msg()
        spray_plan.header.frame_id = 'map'
        spray_plan.mission_id = f"delayed_spray_{int(time.time())}"

        # Empty commands for now - will be rescheduled
        spray_plan.spray_commands = []

        # Set delayed start time (e.g., 4 hours from now)
        current_time = self.get_clock().now()
        start_time = builtin_interfaces.msg.Time()
        start_time.sec = current_time.sec + 14400  # 4 hours delay
        start_time.nanosec = current_time.nanosec
        spray_plan.optimal_start_time = start_time

        # Add weather requirements
        spray_plan.weather_requirements = [
            f"Wind speed < {self.weather_constraints['max_wind_speed_ms']} m/s",
            f"No precipitation",
            f"Temperature {self.weather_constraints['min_temperature_c']}-{self.weather_constraints['max_temperature_c']}°C"
        ]

        return spray_plan

    def optimization_timer_callback(self):
        """Periodic optimization updates"""
        if self.current_crop_health and self.active_spray_plan:
            # Check if conditions have changed significantly
            if self.should_reoptimize():
                self.logger.info("Conditions changed, reoptimizing spray plan")
                self.generate_automatic_spray_plan(self.current_crop_health)

    def should_reoptimize(self) -> bool:
        """Determine if spray plan should be reoptimized"""
        # Check weather changes
        if not self.check_weather_constraints():
            return True

        # Check for new high-priority areas
        if self.current_crop_health:
            high_priority_areas = sum(1 for crop in self.current_crop_health.crops if crop.urgency_level >= 3)
            if high_priority_areas > 0:
                return True

        return False

    def publish_metrics(self):
        """Publish optimization metrics"""
        if self.active_spray_plan:
            metrics = {
                'efficiency_score': self.active_spray_plan.efficiency_score,
                'estimated_cost': self.active_spray_plan.estimated_cost,
                'coverage_percentage': self.active_spray_plan.coverage_percentage,
                'flight_distance_m': self.active_spray_plan.total_flight_distance_m,
                'chemical_volume_l': self.active_spray_plan.total_chemical_volume_l
            }

            metrics_msg = String()
            metrics_msg.data = json.dumps(metrics, indent=2)
            self.efficiency_metrics_pub.publish(metrics_msg)

    def generate_spray_plan_service(self, request, response):
        """Service callback for spray plan generation"""
        try:
            # Extract spray areas from request
            spray_areas = self.extract_spray_areas(request.crop_health_data)

            # Generate optimized plan
            start_time = time.time()
            spray_plan = self.optimize_spray_plan(spray_areas)
            planning_time = time.time() - start_time

            # Update active plan
            self.active_spray_plan = spray_plan

            # Fill response
            response.spray_plan = spray_plan
            response.success = True
            response.message = "Spray plan generated successfully"
            response.planning_time_sec = planning_time
            response.estimated_effectiveness = spray_plan.efficiency_score
            response.estimated_cost = spray_plan.estimated_cost

            # Add any warnings
            response.planning_warnings = []
            if not self.check_weather_constraints():
                response.planning_warnings.append("Weather conditions not optimal for spraying")

        except Exception as e:
            response.success = False
            response.message = f"Plan generation failed: {str(e)}"
            self.logger.error(f"Service call failed: {e}")

        return response

def main(args=None):
    """Main entry point"""
    rclpy.init(args=args)

    try:
        optimizer = SprayOptimizer()
        rclpy.spin(optimizer)
    except KeyboardInterrupt:
        pass
    except Exception as e:
        logging.error(f"Unexpected error: {e}")
    finally:
        if rclpy.ok():
            rclpy.shutdown()

if __name__ == '__main__':
    main()