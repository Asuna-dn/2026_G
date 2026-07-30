#!/usr/bin/env bash
# One-time Raspberry Pi installation for the G26A measurement application.
set -Eeuo pipefail

IFACE="eth0"
CONNECTION_NAME="fpga-link"
PI_CIDR="192.168.0.3/24"
PROJECT_DIR="/home/asuna/Proj/2026_G/Pi"
DESKTOP_FILE="$PROJECT_DIR/FPGA_Waveform_Viewer.desktop"
DESKTOP_DIR="$(xdg-user-dir DESKTOP 2>/dev/null || printf '%s/Desktop' "$HOME")"

if [[ ! -f "$PROJECT_DIR/fpga_waveform_gui.py" || ! -f "$DESKTOP_FILE" ]]; then
    echo "Expected Pi files are missing from $PROJECT_DIR" >&2
    exit 1
fi
sudo apt-get update
sudo apt-get install -y network-manager python3-pyqt5 python3-pyqtgraph python3-numpy

if ! command -v nmcli >/dev/null 2>&1; then
    echo "NetworkManager (nmcli) installation failed." >&2
    exit 1
fi

# Files copied from Windows may carry CRLF line endings.
sed -i 's/\r$//' "$PROJECT_DIR"/*.sh "$PROJECT_DIR"/*.desktop "$PROJECT_DIR"/*.py
chmod 755 "$PROJECT_DIR/run_fpga_viewer.sh" "$PROJECT_DIR/install_pi.sh"

# Replace only the dedicated FPGA direct-link profile.  never-default keeps
# Wi-Fi as the normal Internet/VNC route.
sudo nmcli connection delete "$CONNECTION_NAME" >/dev/null 2>&1 || true
sudo nmcli connection add type ethernet ifname "$IFACE" con-name "$CONNECTION_NAME" \
    ipv4.method manual ipv4.addresses "$PI_CIDR" ipv4.never-default yes \
    ipv6.method disabled connection.autoconnect yes connection.autoconnect-priority 100
sudo ip -4 addr flush dev "$IFACE"
sudo nmcli connection up "$CONNECTION_NAME"

mkdir -p "$DESKTOP_DIR"
rm -f "$DESKTOP_DIR/FPGA_UDP_Test.desktop"
install -m 755 "$DESKTOP_FILE" "$DESKTOP_DIR/FPGA_Waveform_Viewer.desktop"

if [[ "${1:-}" == "--autostart" ]]; then
    mkdir -p "$HOME/.config/autostart"
    install -m 755 "$DESKTOP_FILE" "$HOME/.config/autostart/FPGA_Waveform_Viewer.desktop"
    echo "GUI will also start automatically after desktop login."
fi

echo "Installation complete."
echo "Installed: PyQt5, pyqtgraph and NumPy."
echo "Persistent link: $IFACE = $PI_CIDR ($CONNECTION_NAME)"
echo "Desktop launcher: $DESKTOP_DIR/FPGA_Waveform_Viewer.desktop"
