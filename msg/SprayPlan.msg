# Complete spraying plan for a field or multiple areas
std_msgs/Header header

# Mission identification
string mission_id
string farm_id
string field_name

# Spray commands
SprayCommand[] spray_commands

# Flight path planning
geometry_msgs/PoseStamped[] waypoints # Drone flight path
nav_msgs/Path flight_path            # Complete flight trajectory
float32 total_flight_distance_m      # Total distance to fly
builtin_interfaces/Duration estimated_total_time

# Resource requirements
float32 total_chemical_volume_l      # Total chemical needed (liters)
float32 total_water_volume_l         # Total water needed (liters)
int32 estimated_battery_cycles       # Number of battery changes needed
int32 refill_stops                   # Number of chemical refill stops

# Optimization metrics
float32 coverage_percentage          # Percentage of target area covered
float32 overlap_percentage          # Spray overlap percentage
float32 efficiency_score            # Mission efficiency (0.0-1.0)
float32 estimated_cost              # Estimated cost in currency units

# Environmental considerations
builtin_interfaces/Time optimal_start_time  # Best time to start
builtin_interfaces/Time latest_completion   # Must complete by this time
string[] weather_requirements       # Required weather conditions
geometry_msgs/Polygon[] no_spray_zones     # Areas to avoid

# Safety and monitoring
geometry_msgs/Point[] emergency_landing_sites
string[] required_equipment         # Special equipment needed
bool human_supervision_required     # Requires operator oversight
string[] regulatory_compliance      # Compliance requirements met