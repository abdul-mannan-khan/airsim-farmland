# 🚀 Deploy AirSim Farmland to Vast.ai RIGHT NOW

## One-Command Deployment

```bash
# Navigate to project
cd ~/ros2_ws/src/airsim_farmland

# Deploy to Vast.ai (you'll need to create a free account first)
./deploy_to_vastai_simple.sh
```

## Prerequisites (2 minutes setup)

### Step 1: Create Vast.ai Account
1. Go to [vast.ai](https://vast.ai)
2. Sign up (free account)
3. Add $10-20 credit (costs ~$0.50/hour for demo)

### Step 2: Install Vast.ai CLI
```bash
pip3 install vastai

# Set API key (from vast.ai account settings)
vastai set api-key YOUR_API_KEY_HERE
```

## Deployment Process (5 minutes total)

### What the script will do:
1. **Find GPU instance** (RTX 3080/3090)
2. **Create cloud server** (~$0.50/hour)
3. **Deploy farmland system** 
4. **Record demo video** (2 minutes)
5. **Provide access links**

### Expected Output:
```
🌾 AirSim Farmland Demo is Ready!
================================

🌐 Access the demo:
   URL: http://[instance-ip]:8080/vnc.html
   Password: farmland123

📹 Demo video location:
   /tmp/farmland_demo.mp4 (inside container)
   
🔑 SSH access:
   ssh root@[instance-ip] -p [port]

💰 Instance costs: ~$0.30-0.50/hour

🛑 To stop when done:
   vastai stop [instance_id]
   vastai destroy [instance_id]
```

## Get Your Demo Video

### Option 1: Direct Download
```bash
# After deployment completes, download video:
scp -P [ssh_port] root@[instance_ip]:/tmp/farmland_demo.mp4 ./demo_video.mp4
```

### Option 2: Web Access
1. Open: http://[instance-ip]:8080/vnc.html
2. Password: farmland123
3. Navigate to /tmp/farmland_demo.mp4
4. Right-click → Download

## Total Cost
- **Setup**: Free
- **Demo run**: $0.25-0.50 (5-10 minutes)
- **Video creation**: Already included

## Support
If anything fails:
1. Check vastai CLI: `vastai --help`
2. Check balance: `vastai show user`
3. List instances: `vastai show instances`
4. Stop instance: `vastai stop [id]`

---

**Ready to see your AI-powered farmland system in action! 🌾🚁**