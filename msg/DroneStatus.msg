# Current status of the farmland monitoring drone
std_msgs/Header header

# Drone identification
string drone_id
string mission_id

# Position and navigation
geometry_msgs/PoseStamped current_pose
geometry_msgs/TwistStamped current_velocity
nav_msgs/Path planned_path
geometry_msgs/PoseStamped target_pose
float32 distance_to_target_m

# Battery and power
float32 battery_percentage           # 0-100%
builtin_interfaces/Duration battery_time_remaining
bool battery_low_warning
bool return_to_base_required

# Spray system status
bool spray_system_enabled
float32 chemical_tank_level_l        # Liters remaining
float32 water_tank_level_l          # Liters remaining
float32 current_spray_rate          # Current application rate
bool spray_nozzles_operational
string active_chemical              # Currently loaded chemical

# Sensors status
bool camera_operational
bool gps_operational
bool imu_operational
bool altimeter_operational
bool weather_sensor_operational
int32 gps_satellites               # Number of GPS satellites
float32 gps_accuracy_m             # GPS accuracy in meters

# Mission status
string current_task                # Current task description
float32 mission_progress_percentage # 0-100%
int32 areas_scanned               # Number of areas scanned
int32 areas_sprayed              # Number of areas sprayed
builtin_interfaces/Duration mission_elapsed_time
builtin_interfaces/Duration estimated_time_remaining

# Health monitoring
float32[] motor_temperature_c     # Temperature of each motor
float32 cpu_temperature_c         # Onboard computer temperature
float32 total_flight_time_hours   # Total flight hours
int32 number_of_flights          # Total number of flights

# Communication
bool ground_station_connected
float32 signal_strength_db       # Signal strength
builtin_interfaces/Time last_heartbeat

# Warnings and alerts
string[] active_warnings         # Current warnings
string[] active_alerts          # Current alerts
bool emergency_mode             # Emergency mode active
string emergency_reason         # Reason for emergency if active