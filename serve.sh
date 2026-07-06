#!/usr/bin/env bash
# Serve pocketvm locally. Open http://<your-lan-ip>:8000 on the phone/iPad
# (same Wi-Fi). No backend logic — any static file server works.
set -euo pipefail
cd "$(dirname "$0")"
python3 -m http.server 8000 --bind 0.0.0.0
