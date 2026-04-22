# Array of crop health assessments
std_msgs/Header header

# Farm identification
string farm_id
string field_name
geometry_msgs/Polygon field_boundary

# Health assessments
CropHealth[] crops

# Summary statistics
int32 total_areas_assessed
int32 healthy_areas
int32 diseased_areas
int32 pest_damaged_areas
int32 nutrient_deficient_areas
int32 water_stressed_areas
float32 overall_health_score         # 0.0-1.0, average health
float32 total_area_m2               # Total assessed area
float32 diseased_percentage         # Percentage of area with issues