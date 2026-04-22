#!/usr/bin/env python3

"""
AirSim Farmland Environment Generator
Generates realistic farmland environments with various crop health states
"""

import json
import numpy as np
import matplotlib.pyplot as plt
from typing import Dict, List, Tuple
import yaml
from dataclasses import dataclass, asdict

@dataclass
class CropField:
    """Represents a crop field with health parameters"""
    name: str
    crop_type: str
    area_hectares: float
    center_position: Tuple[float, float]
    health_distribution: Dict[str, float]  # healthy, diseased, pest, nutrient, water
    growth_stage: str
    planting_date: str
    expected_harvest: str

@dataclass
class FarmEnvironment:
    """Complete farm environment configuration"""
    farm_name: str
    total_area_hectares: float
    fields: List[CropField]
    infrastructure: Dict
    weather_patterns: Dict
    soil_conditions: Dict

class EnvironmentGenerator:
    """Generate realistic farmland environments for AirSim"""

    def __init__(self):
        self.crop_types = {
            'corn': {
                'growth_stages': ['seedling', 'vegetative', 'reproductive', 'maturity'],
                'common_diseases': ['leaf_blight', 'rust', 'smut', 'bacterial_wilt'],
                'optimal_temp': (18, 30),  # Celsius
                'water_needs': 'high'
            },
            'wheat': {
                'growth_stages': ['tillering', 'stem_extension', 'heading', 'grain_filling'],
                'common_diseases': ['stripe_rust', 'powdery_mildew', 'septoria'],
                'optimal_temp': (15, 25),
                'water_needs': 'medium'
            },
            'soybean': {
                'growth_stages': ['emergence', 'flowering', 'pod_development', 'maturity'],
                'common_diseases': ['sudden_death', 'root_rot', 'downy_mildew'],
                'optimal_temp': (20, 30),
                'water_needs': 'medium'
            }
        }

        self.disease_patterns = {
            'healthy': 0.65,
            'diseased': 0.15,
            'pest_damage': 0.08,
            'nutrient_deficiency': 0.07,
            'water_stress': 0.05
        }

    def generate_farm_layout(self, farm_name: str, size_hectares: float,
                           num_fields: int = 6) -> FarmEnvironment:
        """Generate a complete farm layout"""

        fields = []

        # Calculate field sizes (varying sizes for realism)
        field_sizes = self._generate_field_sizes(size_hectares, num_fields)

        # Generate field positions in a grid layout
        positions = self._generate_field_positions(num_fields, size_hectares)

        # Create fields with different crops and health states
        for i in range(num_fields):
            field = self._generate_field(
                field_id=i,
                size=field_sizes[i],
                position=positions[i]
            )
            fields.append(field)

        # Create infrastructure
        infrastructure = self._generate_infrastructure(size_hectares)

        # Create weather patterns
        weather = self._generate_weather_patterns()

        # Create soil conditions
        soil = self._generate_soil_conditions(num_fields)

        return FarmEnvironment(
            farm_name=farm_name,
            total_area_hectares=size_hectares,
            fields=fields,
            infrastructure=infrastructure,
            weather_patterns=weather,
            soil_conditions=soil
        )

    def _generate_field_sizes(self, total_area: float, num_fields: int) -> List[float]:
        """Generate realistic field sizes"""
        # Base equal division with variation
        base_size = total_area / num_fields
        sizes = []

        for i in range(num_fields):
            # Add random variation (±30%)
            variation = np.random.uniform(0.7, 1.3)
            size = base_size * variation
            sizes.append(max(1.0, size))  # Minimum 1 hectare

        # Normalize to match total area
        scale_factor = total_area / sum(sizes)
        sizes = [s * scale_factor for s in sizes]

        return sizes

    def _generate_field_positions(self, num_fields: int,
                                total_area: float) -> List[Tuple[float, float]]:
        """Generate field center positions"""
        positions = []

        # Calculate grid dimensions
        grid_size = int(np.ceil(np.sqrt(num_fields)))
        field_spacing = np.sqrt(total_area) / grid_size

        for i in range(num_fields):
            row = i // grid_size
            col = i % grid_size

            x = col * field_spacing + np.random.uniform(-field_spacing*0.2, field_spacing*0.2)
            y = row * field_spacing + np.random.uniform(-field_spacing*0.2, field_spacing*0.2)

            positions.append((x, y))

        return positions

    def _generate_field(self, field_id: int, size: float,
                       position: Tuple[float, float]) -> CropField:
        """Generate individual field with crop and health data"""

        # Select random crop type
        crop_type = np.random.choice(list(self.crop_types.keys()))
        crop_info = self.crop_types[crop_type]

        # Generate health distribution with some variability
        health_dist = self.disease_patterns.copy()

        # Add field-specific variations
        if np.random.random() < 0.2:  # 20% chance of problem field
            # Increase disease/pest issues
            health_dist['healthy'] *= 0.7
            health_dist['diseased'] *= 2.0
            health_dist['pest_damage'] *= 1.5

        # Normalize to ensure sum = 1.0
        total = sum(health_dist.values())
        health_dist = {k: v/total for k, v in health_dist.items()}

        return CropField(
            name=f"Field_{field_id:02d}_{crop_type}",
            crop_type=crop_type,
            area_hectares=size,
            center_position=position,
            health_distribution=health_dist,
            growth_stage=np.random.choice(crop_info['growth_stages']),
            planting_date="2024-04-15",  # Spring planting
            expected_harvest="2024-09-15"  # Fall harvest
        )

    def _generate_infrastructure(self, farm_size: float) -> Dict:
        """Generate farm infrastructure"""
        return {
            "buildings": [
                {"type": "farmhouse", "position": (0, 0, 0)},
                {"type": "barn", "position": (50, 0, 0)},
                {"type": "equipment_shed", "position": (100, 0, 0)}
            ],
            "water_sources": [
                {"type": "well", "position": (25, 25, 0)},
                {"type": "irrigation_system", "coverage_area": farm_size * 0.8}
            ],
            "roads": [
                {"type": "main_access", "points": [(0, 0), (200, 0)]},
                {"type": "field_access", "points": [(100, 0), (100, 200)]}
            ],
            "drone_stations": [
                {"type": "landing_pad", "position": (10, 10, 0)},
                {"type": "charging_station", "position": (10, 15, 0)},
                {"type": "chemical_storage", "position": (15, 10, 0)}
            ]
        }

    def _generate_weather_patterns(self) -> Dict:
        """Generate seasonal weather patterns"""
        return {
            "spring": {
                "temperature_range": (10, 22),
                "humidity_range": (60, 80),
                "wind_speed_range": (2, 8),
                "precipitation_probability": 0.3
            },
            "summer": {
                "temperature_range": (18, 32),
                "humidity_range": (50, 75),
                "wind_speed_range": (1, 12),
                "precipitation_probability": 0.2
            },
            "fall": {
                "temperature_range": (8, 20),
                "humidity_range": (65, 85),
                "wind_speed_range": (3, 15),
                "precipitation_probability": 0.4
            }
        }

    def _generate_soil_conditions(self, num_fields: int) -> Dict:
        """Generate soil condition data"""
        soil_data = {}

        for i in range(num_fields):
            soil_data[f"field_{i}"] = {
                "ph": np.random.uniform(6.0, 7.5),
                "organic_matter_percent": np.random.uniform(2.5, 4.5),
                "nitrogen_ppm": np.random.uniform(20, 60),
                "phosphorus_ppm": np.random.uniform(15, 45),
                "potassium_ppm": np.random.uniform(100, 300),
                "moisture_percent": np.random.uniform(15, 35),
                "soil_type": np.random.choice(["clay", "loam", "sandy_loam"])
            }

        return soil_data

    def export_to_airsim(self, environment: FarmEnvironment,
                        output_path: str) -> None:
        """Export environment configuration for AirSim"""

        # Generate AirSim environment configuration
        airsim_config = {
            "environment_name": environment.farm_name,
            "terrain": {
                "size_meters": int(np.sqrt(environment.total_area_hectares * 10000)),
                "height_variation": 5.0,
                "texture_mapping": "farmland"
            },
            "fields": [],
            "objects": []
        }

        # Add fields
        for field in environment.fields:
            field_config = {
                "name": field.name,
                "crop_type": field.crop_type,
                "center_position": list(field.center_position) + [0],
                "size_meters": int(np.sqrt(field.area_hectares * 10000)),
                "health_distribution": field.health_distribution,
                "growth_stage": field.growth_stage
            }
            airsim_config["fields"].append(field_config)

        # Add infrastructure objects
        for building in environment.infrastructure["buildings"]:
            obj_config = {
                "type": "static_mesh",
                "mesh_name": building["type"],
                "position": building["position"],
                "scale": [1.0, 1.0, 1.0]
            }
            airsim_config["objects"].append(obj_config)

        # Save configuration
        with open(output_path, 'w') as f:
            json.dump(airsim_config, f, indent=2)

    def visualize_farm_layout(self, environment: FarmEnvironment,
                            save_path: str = None) -> None:
        """Create a visual representation of the farm layout"""

        fig, ax = plt.subplots(figsize=(12, 10))

        # Color map for crop types
        crop_colors = {
            'corn': 'gold',
            'wheat': 'wheat',
            'soybean': 'lightgreen'
        }

        # Plot fields
        for field in environment.fields:
            x, y = field.center_position
            size = np.sqrt(field.area_hectares) * 50  # Scale for visualization

            color = crop_colors.get(field.crop_type, 'gray')
            circle = plt.Circle((x, y), size, color=color, alpha=0.7)
            ax.add_patch(circle)

            # Add field label
            ax.text(x, y, f"{field.name}\n{field.crop_type}\n{field.area_hectares:.1f}ha",
                   ha='center', va='center', fontsize=8)

        # Plot infrastructure
        for building in environment.infrastructure["buildings"]:
            x, y, _ = building["position"]
            ax.plot(x, y, 's', markersize=10, color='brown', label=building["type"])

        for station in environment.infrastructure["drone_stations"]:
            x, y, _ = station["position"]
            ax.plot(x, y, '^', markersize=8, color='blue', label=station["type"])

        ax.set_xlabel('X Position (m)')
        ax.set_ylabel('Y Position (m)')
        ax.set_title(f'Farm Layout: {environment.farm_name}')
        ax.grid(True, alpha=0.3)
        ax.axis('equal')

        # Add legend
        handles, labels = ax.get_legend_handles_labels()
        by_label = dict(zip(labels, handles))
        ax.legend(by_label.values(), by_label.keys(), loc='upper right')

        if save_path:
            plt.savefig(save_path, dpi=300, bbox_inches='tight')

        plt.show()

    def generate_research_scenarios(self) -> List[FarmEnvironment]:
        """Generate multiple farm scenarios for research"""

        scenarios = []

        # Scenario 1: Small organic farm
        small_farm = self.generate_farm_layout(
            farm_name="SmallOrganicFarm",
            size_hectares=50,
            num_fields=4
        )
        scenarios.append(small_farm)

        # Scenario 2: Medium commercial farm
        medium_farm = self.generate_farm_layout(
            farm_name="MediumCommercialFarm",
            size_hectares=200,
            num_fields=8
        )
        scenarios.append(medium_farm)

        # Scenario 3: Large industrial farm
        large_farm = self.generate_farm_layout(
            farm_name="LargeIndustrialFarm",
            size_hectares=500,
            num_fields=15
        )
        scenarios.append(large_farm)

        # Scenario 4: Disease outbreak simulation
        disease_farm = self.generate_farm_layout(
            farm_name="DiseaseOutbreakFarm",
            size_hectares=100,
            num_fields=6
        )
        # Increase disease levels for this scenario
        for field in disease_farm.fields:
            field.health_distribution['healthy'] = 0.3
            field.health_distribution['diseased'] = 0.5
            field.health_distribution['pest_damage'] = 0.2

        scenarios.append(disease_farm)

        return scenarios

def main():
    """Generate example farm environments"""
    generator = EnvironmentGenerator()

    # Generate research scenarios
    scenarios = generator.generate_research_scenarios()

    # Export each scenario
    for i, scenario in enumerate(scenarios):
        # Export to JSON for AirSim
        output_path = f"scenario_{i+1}_{scenario.farm_name}.json"
        generator.export_to_airsim(scenario, output_path)

        # Create visualization
        viz_path = f"scenario_{i+1}_{scenario.farm_name}_layout.png"
        generator.visualize_farm_layout(scenario, viz_path)

        # Export to YAML for easy editing
        yaml_path = f"scenario_{i+1}_{scenario.farm_name}.yaml"
        with open(yaml_path, 'w') as f:
            yaml.dump(asdict(scenario), f, default_flow_style=False)

        print(f"Generated {scenario.farm_name}:")
        print(f"  - Total area: {scenario.total_area_hectares:.1f} hectares")
        print(f"  - Number of fields: {len(scenario.fields)}")
        print(f"  - Output files: {output_path}, {viz_path}, {yaml_path}")
        print()

if __name__ == "__main__":
    main()