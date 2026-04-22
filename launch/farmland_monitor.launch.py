#!/usr/bin/env python3

import os
from launch import LaunchDescription
from launch.actions import DeclareLaunchArgument, IncludeLaunchDescription
from launch.conditions import IfCondition
from launch.launch_description_sources import PythonLaunchDescriptionSource
from launch.substitutions import LaunchConfiguration, PathJoinSubstitution
from launch_ros.actions import Node
from launch_ros.substitutions import FindPackageShare

def generate_launch_description():
    # Get package directory
    pkg_airsim_farmland = FindPackageShare('airsim_farmland')

    # Launch arguments
    declare_drone_id = DeclareLaunchArgument(
        'drone_id',
        default_value='farmland_drone_1',
        description='Unique identifier for the drone'
    )

    declare_farm_id = DeclareLaunchArgument(
        'farm_id',
        default_value='test_farm',
        description='Farm identification'
    )

    declare_crop_type = DeclareLaunchArgument(
        'crop_type',
        default_value='corn',
        description='Type of crop being monitored (corn, wheat, soy, etc.)'
    )

    declare_use_simulation = DeclareLaunchArgument(
        'use_simulation',
        default_value='true',
        description='Use AirSim simulation or real drone'
    )

    declare_ml_model_path = DeclareLaunchArgument(
        'ml_model_path',
        default_value='',
        description='Path to machine learning model for crop health detection'
    )

    declare_config_file = DeclareLaunchArgument(
        'config_file',
        default_value=PathJoinSubstitution([
            pkg_airsim_farmland, 'config', 'farmland_monitor.yaml'
        ]),
        description='Path to configuration file'
    )

    declare_rviz_config = DeclareLaunchArgument(
        'rviz_config',
        default_value=PathJoinSubstitution([
            pkg_airsim_farmland, 'config', 'farmland_monitor.rviz'
        ]),
        description='Path to RViz configuration file'
    )

    declare_enable_rviz = DeclareLaunchArgument(
        'enable_rviz',
        default_value='true',
        description='Enable RViz visualization'
    )

    # Main farmland monitor node
    farmland_monitor_node = Node(
        package='airsim_farmland',
        executable='farmland_monitor_node',
        name='farmland_monitor',
        namespace=LaunchConfiguration('drone_id'),
        parameters=[
            LaunchConfiguration('config_file'),
            {
                'drone_id': LaunchConfiguration('drone_id'),
                'farm_id': LaunchConfiguration('farm_id'),
                'crop_type': LaunchConfiguration('crop_type'),
                'use_simulation': LaunchConfiguration('use_simulation'),
                'ml_model_path': LaunchConfiguration('ml_model_path'),
                'use_ml_detection': True,
                'analysis_level': 'comprehensive',
                'flight_altitude': 30.0,
                'coverage_overlap': 0.3,
                'max_flight_speed': 5.0,
                'vegetation_threshold': 0.4,
                'disease_confidence_threshold': 0.7,
            }
        ],
        output='screen',
        emulate_tty=True
    )

    # AirSim interface node (only if using simulation)
    airsim_interface_node = Node(
        package='airsim_farmland',
        executable='airsim_interface_node',
        name='airsim_interface',
        namespace=LaunchConfiguration('drone_id'),
        parameters=[
            {
                'drone_id': LaunchConfiguration('drone_id'),
                'airsim_ip': '127.0.0.1',
                'airsim_port': 41451,
                'vehicle_name': LaunchConfiguration('drone_id'),
            }
        ],
        condition=IfCondition(LaunchConfiguration('use_simulation')),
        output='screen'
    )

    # Data logger node for research
    data_logger_node = Node(
        package='airsim_farmland',
        executable='data_logger_node',
        name='data_logger',
        namespace=LaunchConfiguration('drone_id'),
        parameters=[
            {
                'drone_id': LaunchConfiguration('drone_id'),
                'farm_id': LaunchConfiguration('farm_id'),
                'log_directory': '/tmp/farmland_logs',
                'log_images': True,
                'log_health_data': True,
                'log_spray_commands': True,
                'compress_logs': True,
            }
        ],
        output='screen'
    )

    # Crop health analyzer (Python node)
    crop_health_analyzer = Node(
        package='airsim_farmland',
        executable='crop_health_analyzer.py',
        name='crop_health_analyzer',
        namespace=LaunchConfiguration('drone_id'),
        parameters=[
            {
                'crop_type': LaunchConfiguration('crop_type'),
                'ml_model_path': LaunchConfiguration('ml_model_path'),
                'enable_advanced_analysis': True,
                'save_analysis_results': True,
            }
        ],
        output='screen'
    )

    # Spray optimizer (Python node)
    spray_optimizer = Node(
        package='airsim_farmland',
        executable='spray_optimizer.py',
        name='spray_optimizer',
        namespace=LaunchConfiguration('drone_id'),
        parameters=[
            {
                'drone_id': LaunchConfiguration('drone_id'),
                'max_flight_time_min': 25.0,
                'chemical_capacity_l': 10.0,
                'spray_width_m': 3.0,
                'optimize_for_time': False,
                'weather_dependent': True,
            }
        ],
        output='screen'
    )

    # RViz for visualization
    rviz_node = Node(
        package='rviz2',
        executable='rviz2',
        name='rviz2',
        arguments=['-d', LaunchConfiguration('rviz_config')],
        condition=IfCondition(LaunchConfiguration('enable_rviz')),
        output='screen'
    )

    # Transform publishers for coordinate frames
    base_link_to_camera = Node(
        package='tf2_ros',
        executable='static_transform_publisher',
        name='base_to_camera_publisher',
        arguments=[
            '0.1', '0', '-0.05',  # x, y, z
            '0', '0', '0', '1',   # qx, qy, qz, qw
            'base_link', 'camera_link'
        ],
        namespace=LaunchConfiguration('drone_id')
    )

    return LaunchDescription([
        # Launch arguments
        declare_drone_id,
        declare_farm_id,
        declare_crop_type,
        declare_use_simulation,
        declare_ml_model_path,
        declare_config_file,
        declare_rviz_config,
        declare_enable_rviz,

        # Nodes
        farmland_monitor_node,
        airsim_interface_node,
        data_logger_node,
        crop_health_analyzer,
        spray_optimizer,
        rviz_node,
        base_link_to_camera,
    ])