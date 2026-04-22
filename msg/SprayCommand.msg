# Individual spray command for precision application
std_msgs/Header header

# Target location
geometry_msgs/Point target_location   # GPS/world coordinates
geometry_msgs/Polygon spray_area      # Area to be sprayed
float32 area_m2                       # Area in square meters

# Spray parameters
string chemical_type                  # Type of chemical (pesticide, fertilizer, etc.)
string chemical_name                  # Specific chemical name/brand
float32 concentration                 # Chemical concentration (mg/L or ppm)
float32 application_rate             # Application rate (L/ha)
float32 droplet_size                 # Target droplet size (microns)
float32 spray_height                 # Optimal spray height (meters)
float32 spray_speed                  # Drone speed during spraying (m/s)

# Environmental conditions
float32 wind_speed                   # m/s
float32 wind_direction              # degrees (0-360)
float32 temperature                 # Celsius
float32 humidity                    # Relative humidity (0-100%)

# Timing
builtin_interfaces/Time start_time   # When to start spraying
builtin_interfaces/Duration estimated_duration

# Safety and compliance
bool drift_control_required         # Enable drift control systems
float32 buffer_zone_m               # Buffer zone around sensitive areas
string[] safety_precautions         # List of safety measures
bool regulatory_approved            # Chemical approved for this crop/location

# Mission parameters
int32 priority                      # 1=low, 2=medium, 3=high, 4=emergency
bool weather_dependent              # Can wait for better weather
float32 effectiveness_window_hours  # Time window for optimal effectiveness