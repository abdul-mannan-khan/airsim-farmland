# Comprehensive farmland map with all relevant information
std_msgs/Header header

# Farm identification
string farm_id
string farm_name
string owner_name
geometry_msgs/Point farm_center      # GPS coordinates of farm center

# Field information
string[] field_names
geometry_msgs/Polygon[] field_boundaries
string[] crop_types                  # Crop type for each field
builtin_interfaces/Time[] planting_dates
builtin_interfaces/Time[] harvest_dates

# Infrastructure
geometry_msgs/Point[] buildings      # Farm buildings, houses
geometry_msgs/Point[] water_sources  # Wells, irrigation systems
geometry_msgs/Polygon[] roads        # Farm roads and paths
geometry_msgs/Polygon[] restricted_areas  # No-fly zones

# Environmental features
geometry_msgs/Polygon[] water_bodies # Ponds, streams, drainage
geometry_msgs/Polygon[] tree_lines   # Tree lines and windbreaks
geometry_msgs/Point[] weather_stations

# Historical data
CropHealthArray[] historical_health  # Previous health assessments
float32[] historical_yields         # Yield data per field
string[] pest_history               # Historical pest issues
string[] disease_history            # Historical disease issues

# Current conditions
float32[] current_soil_moisture     # Per field
float32[] current_ndvi_values      # Vegetation index per field
float32[] current_canopy_coverage  # Per field

# Operational data
geometry_msgs/Point[] drone_bases   # Drone takeoff/landing points
geometry_msgs/Point[] supply_points # Chemical/fuel supply locations
geometry_msgs/Polygon[] emergency_zones # Emergency landing areas