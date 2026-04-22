# Single crop health assessment
std_msgs/Header header

# Spatial information
geometry_msgs/Point location          # GPS/world coordinates
geometry_msgs/Polygon crop_area       # Detected crop boundary
float32 area_m2                       # Area in square meters

# Health assessment
int32 health_status                   # 0=healthy, 1=diseased, 2=pest_damage, 3=nutrient_deficiency, 4=water_stress
float32 health_confidence             # Confidence score 0.0-1.0
string disease_type                   # Specific disease if detected
string[] symptoms                     # List of observed symptoms

# Visual characteristics
sensor_msgs/Image crop_image          # RGB image of the crop area
float32 vegetation_index              # NDVI or similar vegetation index
float32[] color_histogram             # Color distribution analysis
float32 texture_score                 # Texture analysis score

# Environmental data
float32 soil_moisture                 # Estimated soil moisture (if available)
float32 canopy_coverage              # Percentage of canopy coverage
float32 plant_density                # Plants per square meter

# Recommended actions
string[] recommended_treatments       # List of recommended treatments
int32 urgency_level                  # 1=low, 2=medium, 3=high, 4=critical
float32 estimated_yield_loss         # Potential yield loss percentage