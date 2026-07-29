# Raspberry Pi waveform viewer

`fpga_waveform_gui.py` is a dependency-free Tkinter upper-computer program.
It queries the FPGA, requests a fixed 512-to-16384 sample capture, saves the
raw bytes as `last_capture.bin`, and renders the samples in a local window.
The receiver validates the FPGA address and packet shape, retries a complete
capture up to three times, and discards stale packets before a retry.

Copy this entire `Pi` directory to:

```text
/home/asuna/Proj/2026_G/Pi
```

Then, on the Raspberry Pi, run the one-time installer:

```bash
chmod +x /home/asuna/Proj/2026_G/Pi/install_pi.sh
/home/asuna/Proj/2026_G/Pi/install_pi.sh
```

The installer creates a persistent NetworkManager connection named `fpga-link`
for `eth0=192.168.0.3/24`, keeps Wi-Fi as the default route, and places the
desktop launcher in `~/Desktop`.  Double-click **FPGA Waveform Viewer** after
that; no sudo prompt is needed. Append `--autostart` to open the GUI after
every desktop login.
