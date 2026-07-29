#!/usr/bin/env python3
"""Raspberry Pi GUI for receiving and displaying FPGA UDP sample frames."""

import socket
import threading
import tkinter as tk
from pathlib import Path
from tkinter import messagebox, ttk

LOCAL_IP = "192.168.0.3"
FPGA_IP = "192.168.0.2"
UDP_PORT = 8080
FPGA_MAC = bytes.fromhex("00 0A 35 01 FE C0")
FRAME_COMMAND = bytes.fromhex("00 01 00 02")
MAX_SAMPLES = 16384
CAPTURE_RETRIES = 3


def make_query_command() -> bytes:
    return bytes.fromhex("00 00 01 00 01 00 00 00 00 00 00")


def make_sample_command(sample_count: int) -> bytes:
    # eth_cmd accepts UDP payloads up to 19 bytes (UDP total length < 28).
    # For the fixed 16384-point test the least-significant byte is zero, so
    # the legacy decoder's unused final-byte bug does not affect this request.
    payload = bytearray(19)
    payload[0] = 0x00
    payload[1:5] = FRAME_COMMAND
    payload[5:11] = FPGA_MAC
    payload[11:15] = b"\x00\x00\x00\x00"
    payload[15:19] = sample_count.to_bytes(4, "big")
    return bytes(payload)


class FpgaWaveformApp(tk.Tk):
    def __init__(self) -> None:
        super().__init__()
        self.title("FPGA UDP Waveform Viewer")
        self.geometry("1050x650")
        self.minsize(800, 500)

        self.samples: list[int] = []
        self.busy = False
        self.sample_count = tk.IntVar(value=MAX_SAMPLES)
        self.byte_order = tk.StringVar(value="big")
        self.status = tk.StringVar(value="Ready. Configure eth0, then click Query FPGA or Acquire.")
        self.info = tk.StringVar(value="FPGA: 192.168.0.2:8080")

        controls = ttk.Frame(self, padding=10)
        controls.pack(fill=tk.X)
        ttk.Button(controls, text="Query FPGA", command=self.query_fpga).pack(side=tk.LEFT)
        ttk.Button(controls, text="Acquire waveform", command=self.acquire).pack(side=tk.LEFT, padx=(8, 0))
        ttk.Label(controls, text="Samples:").pack(side=tk.LEFT, padx=(20, 4))
        count = ttk.Spinbox(controls, from_=512, to=MAX_SAMPLES, increment=512,
                            textvariable=self.sample_count, width=8)
        count.pack(side=tk.LEFT)
        ttk.Label(controls, text="Byte order:").pack(side=tk.LEFT, padx=(20, 4))
        ttk.Combobox(controls, textvariable=self.byte_order, state="readonly", width=10,
                     values=("big", "little")).pack(side=tk.LEFT)
        ttk.Button(controls, text="Redraw", command=self.draw_waveform).pack(side=tk.LEFT, padx=(8, 0))

        ttk.Label(self, textvariable=self.info, padding=(10, 0)).pack(anchor=tk.W)
        self.canvas = tk.Canvas(self, background="#10151c", highlightthickness=0)
        self.canvas.pack(fill=tk.BOTH, expand=True, padx=10, pady=10)
        self.canvas.bind("<Configure>", lambda _event: self.draw_waveform())
        ttk.Label(self, textvariable=self.status, relief=tk.SUNKEN, anchor=tk.W,
                  padding=(8, 4)).pack(fill=tk.X)
        self.draw_waveform()

    def set_status(self, message: str) -> None:
        self.status.set(message)

    def query_fpga(self) -> None:
        if self.busy:
            return
        self.busy = True
        self.set_status("Querying FPGA...")
        threading.Thread(target=self._query_worker, daemon=True).start()

    def _query_worker(self) -> None:
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                sock.bind((LOCAL_IP, UDP_PORT))
                sock.settimeout(3.0)
                sock.sendto(make_query_command(), (FPGA_IP, UDP_PORT))
                data, _ = sock.recvfrom(2048)
            if len(data) != 27:
                raise RuntimeError(f"unexpected query response length: {len(data)}")
            mac = ":".join(f"{value:02X}" for value in data[5:11])
            ip = ".".join(str(value) for value in data[11:15])
            rate = int.from_bytes(data[19:23], "big")
            depth = int.from_bytes(data[23:27], "big")
            self.after(0, self._query_done, f"FPGA {ip}, MAC {mac}, {rate} Sa/s, depth {depth}")
        except Exception as exc:  # displayed in the GUI, not silently lost in the thread
            self.after(0, self._failed, str(exc))

    def _query_done(self, message: str) -> None:
        self.busy = False
        self.info.set(message)
        self.set_status("FPGA query succeeded.")

    def acquire(self) -> None:
        if self.busy:
            return
        count = int(self.sample_count.get())
        if count < 512 or count > MAX_SAMPLES or count % 512:
            messagebox.showerror("Invalid sample count", "Use a multiple of 512 from 512 to 16384.")
            return
        self.busy = True
        self.set_status(f"Requesting {count} samples...")
        threading.Thread(target=self._acquire_worker, args=(count,), daemon=True).start()

    def _acquire_worker(self, sample_count: int) -> None:
        expected = sample_count * 2
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                sock.bind((LOCAL_IP, UDP_PORT))
                sock.settimeout(5.0)
                for attempt in range(1, CAPTURE_RETRIES + 1):
                    raw = bytearray()
                    packets = 0
                    self.after(0, self.set_status,
                               f"Capture request {attempt}/{CAPTURE_RETRIES}: waiting for ADC/BRAM...")
                    sock.sendto(make_sample_command(sample_count), (FPGA_IP, UDP_PORT))
                    try:
                        while len(raw) < expected:
                            data, source = sock.recvfrom(2048)
                            if source[0] != FPGA_IP or source[1] != UDP_PORT:
                                continue
                            if len(data) != 1029 or data[1:5] != FRAME_COMMAND:
                                continue
                            # Each accepted datagram contains exactly 512
                            # samples. Rejecting malformed frames prevents a
                            # partial/corrupt acquisition from being displayed.
                            raw.extend(data[5:])
                            packets += 1
                            self.after(0, self.set_status,
                                       f"Receiving attempt {attempt}: {packets} packets, "
                                       f"{len(raw)}/{expected} bytes")
                        break
                    except socket.timeout:
                        if attempt == CAPTURE_RETRIES:
                            raise RuntimeError(
                                f"capture timed out after {CAPTURE_RETRIES} attempts; "
                                f"last attempt received {len(raw)}/{expected} bytes"
                            )
                        # A retry requests a new complete ping-pong bank. Late
                        # datagrams are drained so two acquisitions cannot mix.
                        sock.setblocking(False)
                        try:
                            while True:
                                sock.recvfrom(2048)
                        except BlockingIOError:
                            pass
                        finally:
                            sock.settimeout(5.0)
            raw = raw[:expected]
            Path(__file__).with_name("last_capture.bin").write_bytes(raw)
            order = self.byte_order.get()
            samples = [int.from_bytes(raw[i:i + 2], order, signed=True)
                       for i in range(0, len(raw), 2)]
            self.after(0, self._acquire_done, samples, packets)
        except Exception as exc:
            self.after(0, self._failed, str(exc))

    def _acquire_done(self, samples: list[int], packets: int) -> None:
        self.samples = samples
        self.busy = False
        self.draw_waveform()
        self.set_status(f"Received {len(samples)} samples in {packets} UDP packets; saved last_capture.bin")

    def _failed(self, message: str) -> None:
        self.busy = False
        self.set_status(f"Error: {message}")
        messagebox.showerror("FPGA UDP error", message)

    def draw_waveform(self) -> None:
        canvas = self.canvas
        canvas.delete("all")
        width = max(canvas.winfo_width(), 2)
        height = max(canvas.winfo_height(), 2)
        mid_y = height / 2
        canvas.create_line(0, mid_y, width, mid_y, fill="#4b5563")
        canvas.create_line(0, 0, 0, height, fill="#4b5563")
        if not self.samples:
            canvas.create_text(width / 2, height / 2, fill="#cbd5e1",
                               text="No waveform captured. Click Acquire waveform.")
            return

        visible = min(len(self.samples), width * 2)
        step = max(1, len(self.samples) // visible)
        points = self.samples[::step]
        peak = max(1, max(abs(value) for value in points))
        xy: list[float] = []
        for index, value in enumerate(points):
            x = index * (width - 1) / max(1, len(points) - 1)
            y = mid_y - value * (height * 0.44) / peak
            xy.extend((x, y))
        if len(xy) >= 4:
            canvas.create_line(*xy, fill="#22d3ee", width=1)
        canvas.create_text(8, 8, anchor=tk.NW, fill="#cbd5e1",
                           text=f"{len(self.samples)} samples | peak = {peak} | {self.byte_order.get()}-endian")


if __name__ == "__main__":
    FpgaWaveformApp().mainloop()
