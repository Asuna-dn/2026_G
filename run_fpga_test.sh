#!/usr/bin/env bash
# Double-click target for the Raspberry Pi FPGA UDP test.
set -Eeuo pipefail

IFACE="eth0"
PI_CIDR="192.168.0.3/24"
PROJECT_DIR="/home/asuna/Proj/2026_G"

if [[ ! -d "$PROJECT_DIR" ]]; then
    echo "Error: project directory does not exist: $PROJECT_DIR" >&2
    read -r -p "Press Enter to close..."
    exit 1
fi

echo "Configuring $IFACE as $PI_CIDR ..."
sudo ip link set dev "$IFACE" up
sudo ip -4 addr flush dev "$IFACE"
sudo ip -4 addr add "$PI_CIDR" dev "$IFACE"
sudo ip neigh flush dev "$IFACE" || true

echo "Starting FPGA UDP client..."
cd "$PROJECT_DIR"
python3 new.py
python3 read_fixed_samples.py

echo
read -r -p "Program exited. Press Enter to close..."
