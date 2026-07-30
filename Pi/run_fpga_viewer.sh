#!/usr/bin/env bash
# Terminal launcher for the G26A measurement GUI. Network setup is permanent
# and is performed once by install_pi.sh.
set -Eeuo pipefail

PROJECT_DIR="/home/asuna/Proj/2026_G/Pi"

if [[ ! -f "$PROJECT_DIR/fpga_waveform_gui.py" ]]; then
    echo "Missing $PROJECT_DIR/fpga_waveform_gui.py" >&2
    read -r -p "Press Enter to close..."
    exit 1
fi

cd "$PROJECT_DIR"
exec python3 fpga_waveform_gui.py
