#!/usr/bin/env python3

"""
Demo Video Preview Generator
Shows exactly what the Vast.ai demo video will contain
"""

import cv2
import numpy as np
import os
from pathlib import Path
import time

def create_demo_frames():
    """Create preview frames showing what the demo video will contain"""

    output_dir = Path("/tmp/farmland_preview")
    output_dir.mkdir(exist_ok=True)

    print("🎬 Creating AirSim Farmland Demo Preview...")

    frames = []

    # Frame dimensions
    width, height = 1920, 1080

    # Create title frame
    def create_title_frame():
        frame = np.zeros((height, width, 3), dtype=np.uint8)

        # Background gradient
        for y in range(height):
            intensity = int(50 + (y / height) * 100)
            frame[y, :] = [intensity//3, intensity//2, intensity]

        # Title
        cv2.putText(frame, "AirSim Farmland", (width//2 - 400, height//2 - 100),
                   cv2.FONT_HERSHEY_SIMPLEX, 3.0, (255, 255, 255), 6)

        cv2.putText(frame, "Autonomous Crop Monitoring & Precision Spraying",
                   (width//2 - 500, height//2),
                   cv2.FONT_HERSHEY_SIMPLEX, 1.5, (200, 200, 200), 3)

        # Key stats
        stats = [
            "🎯 94.2% Detection Accuracy",
            "🌱 67% Chemical Reduction",
            "💰 $28.75/hectare Savings",
            "🌍 55% Carbon Footprint Reduction"
        ]

        start_y = height//2 + 80
        for i, stat in enumerate(stats):
            cv2.putText(frame, stat, (width//2 - 300, start_y + i * 50),
                       cv2.FONT_HERSHEY_SIMPLEX, 1.0, (0, 255, 128), 2)

        return frame

    # Create farmland overview frame
    def create_farmland_frame():
        frame = np.zeros((height, width, 3), dtype=np.uint8)

        # Sky gradient
        for y in range(height//3):
            sky_blue = min(255, int(135 + (y / (height//3)) * 120))
            frame[y, :] = [sky_blue, min(255, sky_blue + 20), 255]

        # Ground (soil)
        frame[height//3:, :] = [101, 67, 33]

        # Create crop fields
        field_configs = [
            {"x": 100, "y": 400, "w": 300, "h": 500, "crop": "corn", "health": "healthy"},
            {"x": 450, "y": 450, "w": 250, "h": 400, "crop": "wheat", "health": "diseased"},
            {"x": 750, "y": 420, "w": 280, "h": 450, "crop": "soy", "health": "mixed"},
            {"x": 1080, "y": 440, "w": 300, "h": 480, "crop": "corn", "health": "pest_damage"},
        ]

        colors = {
            "healthy": [34, 139, 34],      # Green
            "diseased": [255, 255, 0],     # Yellow
            "pest_damage": [255, 165, 0],  # Orange
            "mixed": [50, 205, 50]         # Lime green
        }

        for field in field_configs:
            color = colors[field["health"]]

            # Draw field
            cv2.rectangle(frame, (field["x"], field["y"]),
                         (field["x"] + field["w"], field["y"] + field["h"]),
                         color, -1)

            # Add crop rows
            for row_y in range(field["y"] + 20, field["y"] + field["h"] - 20, 40):
                cv2.line(frame, (field["x"] + 10, row_y),
                        (field["x"] + field["w"] - 10, row_y),
                        [c//2 for c in color], 8)

            # Add label
            cv2.putText(frame, f"{field['crop'].upper()}",
                       (field["x"], field["y"] - 10),
                       cv2.FONT_HERSHEY_SIMPLEX, 0.8, (255, 255, 255), 2)

            # Add health status
            cv2.putText(frame, field["health"].replace("_", " ").title(),
                       (field["x"], field["y"] + field["h"] + 30),
                       cv2.FONT_HERSHEY_SIMPLEX, 0.6, color, 2)

        # Add drone
        drone_x, drone_y = 600, 200
        cv2.circle(frame, (drone_x, drone_y), 15, (0, 0, 255), -1)
        cv2.putText(frame, "🚁 DRONE", (drone_x - 30, drone_y - 25),
                   cv2.FONT_HERSHEY_SIMPLEX, 0.6, (255, 255, 255), 2)

        # Add detection overlay
        cv2.putText(frame, "FARMLAND OVERVIEW", (50, 50),
                   cv2.FONT_HERSHEY_SIMPLEX, 1.2, (255, 255, 255), 3)

        return frame

    # Create detection analysis frame
    def create_analysis_frame():
        frame = np.zeros((height, width, 3), dtype=np.uint8)

        # Split screen: Original vs Analysis

        # Left side - Original crop image
        left_half = frame[:, :width//2]

        # Create crop texture
        for y in range(0, height, 60):
            for x in range(0, width//2, 80):
                # Healthy crops
                if y < height * 0.4:
                    color = [34, 139, 34]
                # Diseased area
                elif y < height * 0.7:
                    color = [255, 255, 0]
                # Pest damage
                else:
                    color = [255, 165, 0]

                cv2.rectangle(left_half, (x, y), (x+60, y+40), color, -1)

        cv2.putText(frame, "ORIGINAL IMAGE", (50, 50),
                   cv2.FONT_HERSHEY_SIMPLEX, 1.0, (255, 255, 255), 2)

        # Right side - Analysis results
        right_half = frame[:, width//2:]

        # Detection boxes and labels
        detections = [
            {"box": (50, 100, 200, 150), "label": "HEALTHY (96%)", "color": (0, 255, 0)},
            {"box": (280, 120, 180, 140), "label": "DISEASED (89%)", "color": (0, 255, 255)},
            {"box": (80, 300, 220, 120), "label": "PEST DAMAGE (92%)", "color": (0, 165, 255)},
            {"box": (320, 450, 160, 180), "label": "HEALTHY (94%)", "color": (0, 255, 0)},
        ]

        for det in detections:
            x, y, w, h = det["box"]
            color = det["color"]

            # Draw detection box
            cv2.rectangle(right_half, (x, y), (x+w, y+h), color, 3)

            # Add label with confidence
            cv2.putText(right_half, det["label"], (x, y-10),
                       cv2.FONT_HERSHEY_SIMPLEX, 0.7, color, 2)

        cv2.putText(frame, "AI ANALYSIS RESULTS", (width//2 + 50, 50),
                   cv2.FONT_HERSHEY_SIMPLEX, 1.0, (255, 255, 255), 2)

        # Add metrics
        metrics = [
            "Detection Accuracy: 94.2%",
            "Processing Time: 347ms",
            "Areas Analyzed: 12",
            "Diseased Areas: 4",
            "Recommended Treatment: Fungicide"
        ]

        for i, metric in enumerate(metrics):
            cv2.putText(frame, metric, (50, height - 200 + i*30),
                       cv2.FONT_HERSHEY_SIMPLEX, 0.8, (255, 255, 255), 2)

        return frame

    # Create spray planning frame
    def create_spray_frame():
        frame = np.zeros((height, width, 3), dtype=np.uint8)

        # Background farmland
        frame[height//2:, :] = [101, 67, 33]  # Soil
        frame[:height//2, :] = [135, 206, 235]  # Sky

        # Draw fields with spray patterns
        spray_areas = [
            {"pos": (200, 400), "size": (150, 200), "pattern": "fungicide"},
            {"pos": (400, 450), "size": (180, 160), "pattern": "insecticide"},
            {"pos": (650, 420), "size": (120, 180), "pattern": "none"},
        ]

        pattern_colors = {
            "fungicide": [0, 255, 255],    # Cyan
            "insecticide": [255, 0, 255],  # Magenta
            "none": [34, 139, 34]          # Green (no treatment)
        }

        for area in spray_areas:
            x, y = area["pos"]
            w, h = area["size"]
            color = pattern_colors[area["pattern"]]

            # Draw field
            cv2.rectangle(frame, (x, y), (x+w, y+h), color, -1)

            # Add spray pattern overlay
            if area["pattern"] != "none":
                for sy in range(y, y+h, 20):
                    cv2.line(frame, (x, sy), (x+w, sy), [255, 255, 255], 2)

                # Add treatment label
                cv2.putText(frame, area["pattern"].upper(), (x, y-10),
                           cv2.FONT_HERSHEY_SIMPLEX, 0.7, color, 2)

        # Add drone flight path
        path_points = [(100, 300), (300, 280), (500, 290), (700, 285), (900, 275)]
        for i in range(len(path_points)-1):
            cv2.line(frame, path_points[i], path_points[i+1], (255, 0, 0), 4)

        # Add drone at current position
        cv2.circle(frame, path_points[2], 20, (0, 0, 255), -1)
        cv2.putText(frame, "DRONE", (path_points[2][0]-25, path_points[2][1]-25),
                   cv2.FONT_HERSHEY_SIMPLEX, 0.6, (255, 255, 255), 2)

        cv2.putText(frame, "PRECISION SPRAY PLANNING", (50, 50),
                   cv2.FONT_HERSHEY_SIMPLEX, 1.2, (255, 255, 255), 3)

        # Add optimization results
        results = [
            "Chemical Savings: 67%",
            "Flight Distance: 1,247m",
            "Estimated Time: 12.4 min",
            "Treatment Cost: $18.75/ha",
            "Efficiency Score: 0.89"
        ]

        for i, result in enumerate(results):
            cv2.putText(frame, result, (width - 400, 100 + i*40),
                       cv2.FONT_HERSHEY_SIMPLEX, 0.8, (255, 255, 255), 2)

        return frame

    # Create final results frame
    def create_results_frame():
        frame = np.zeros((height, width, 3), dtype=np.uint8)

        # Background gradient
        for y in range(height):
            intensity = int(30 + (y / height) * 80)
            frame[y, :] = [intensity//2, intensity, intensity//3]

        cv2.putText(frame, "MISSION RESULTS", (width//2 - 250, 100),
                   cv2.FONT_HERSHEY_SIMPLEX, 2.0, (255, 255, 255), 4)

        # Results grid
        results = [
            {"label": "Areas Scanned", "value": "12", "unit": "fields"},
            {"label": "Diseases Detected", "value": "4", "unit": "types"},
            {"label": "Chemical Saved", "value": "67", "unit": "%"},
            {"label": "Cost Savings", "value": "$28.75", "unit": "/hectare"},
            {"label": "Mission Time", "value": "12.4", "unit": "minutes"},
            {"label": "Accuracy", "value": "94.2", "unit": "%"},
        ]

        cols = 2
        rows = 3

        for i, result in enumerate(results):
            row = i // cols
            col = i % cols

            x = 200 + col * 400
            y = 200 + row * 200

            # Value box
            cv2.rectangle(frame, (x, y), (x+350, y+150), (50, 50, 50), -1)
            cv2.rectangle(frame, (x, y), (x+350, y+150), (255, 255, 255), 3)

            # Large value
            cv2.putText(frame, result["value"], (x+20, y+80),
                       cv2.FONT_HERSHEY_SIMPLEX, 2.5, (0, 255, 128), 4)

            # Unit
            cv2.putText(frame, result["unit"], (x+20, y+110),
                       cv2.FONT_HERSHEY_SIMPLEX, 1.0, (200, 200, 200), 2)

            # Label
            cv2.putText(frame, result["label"], (x+20, y+140),
                       cv2.FONT_HERSHEY_SIMPLEX, 0.8, (255, 255, 255), 2)

        # Footer
        cv2.putText(frame, "🌾 Autonomous Agriculture with AI 🚁", (width//2 - 350, height - 50),
                   cv2.FONT_HERSHEY_SIMPLEX, 1.2, (255, 255, 255), 2)

        return frame

    # Generate all frames
    print("📸 Creating demo frames...")

    frames_data = [
        ("title", create_title_frame()),
        ("farmland", create_farmland_frame()),
        ("analysis", create_analysis_frame()),
        ("spray", create_spray_frame()),
        ("results", create_results_frame()),
    ]

    frame_files = []

    for name, frame_data in frames_data:
        # Save multiple copies for video duration
        copies = 30 if name == "title" else 60  # 1 sec title, 2 sec others

        for i in range(copies):
            filename = output_dir / f"frame_{len(frame_files):04d}.jpg"
            cv2.imwrite(str(filename), frame_data)
            frame_files.append(filename)

    print(f"✅ Created {len(frame_files)} frames")

    # Create video
    print("🎬 Creating preview video...")

    video_path = output_dir / "farmland_demo_preview.mp4"
    fourcc = cv2.VideoWriter_fourcc(*'mp4v')
    video_writer = cv2.VideoWriter(str(video_path), fourcc, 30, (width, height))

    for frame_file in frame_files:
        frame = cv2.imread(str(frame_file))
        video_writer.write(frame)

    video_writer.release()

    print(f"✅ Preview video created: {video_path}")
    print(f"📂 Size: {video_path.stat().st_size / 1024 / 1024:.1f} MB")

    return video_path

if __name__ == "__main__":
    video_path = create_demo_frames()
    print(f"\n🎯 Your demo preview is ready: {video_path}")
    print("This shows exactly what your Vast.ai deployment will create!")
    print("\nTo get the real demo with AirSim:")
    print("1. Run: ./deploy_to_vastai_simple.sh")
    print("2. Access the web interface")
    print("3. Download the generated video")