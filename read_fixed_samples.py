#!/usr/bin/env python3
"""Request the fixed BRAM sample source and save the UDP payload as raw words."""

import socket
import sys
from pathlib import Path

LOCAL_IP = "192.168.0.3"
FPGA_IP = "192.168.0.2"
UDP_PORT = 8080
FPGA_MAC = bytes.fromhex("00 0A 35 01 FE C0")
SAMPLE_COUNT = 16384
FRAME_HEADER = bytes.fromhex("00 01 00 02")


def make_read_command(sample_count: int) -> bytes:
    # eth_cmd has one registered RAM-read delay and historically consumes the
    # sample-count LSB at byte 19.  Byte 18 is retained and byte 19 repeats
    # the LSB for compatibility with the existing FPGA command decoder.
    payload = bytearray(20)
    payload[0] = 0x00
    payload[1:5] = FRAME_HEADER
    payload[5:11] = FPGA_MAC
    payload[11:15] = b"\x00\x00\x00\x00"  # channel selection
    payload[15:19] = sample_count.to_bytes(4, "big")
    payload[19] = sample_count & 0xFF
    return bytes(payload)


def main() -> int:
    expected_bytes = SAMPLE_COUNT * 2
    samples = bytearray()
    packets = 0

    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.bind((LOCAL_IP, UDP_PORT))
        sock.settimeout(5.0)

        command = make_read_command(SAMPLE_COUNT)
        print(f"Requesting {SAMPLE_COUNT} samples from {FPGA_IP}:{UDP_PORT}")
        sock.sendto(command, (FPGA_IP, UDP_PORT))

        try:
            while len(samples) < expected_bytes:
                data, source = sock.recvfrom(2048)
                if source[0] != FPGA_IP:
                    continue
                if len(data) != 1029 or data[1:5] != FRAME_HEADER:
                    print(f"Ignoring unexpected UDP frame: {len(data)} bytes")
                    continue
                samples.extend(data[5:])
                packets += 1
                print(f"Received {packets:2d} packets, {len(samples)}/{expected_bytes} bytes")
        except TimeoutError:
            print(f"Timed out after {packets} packets and {len(samples)} bytes", file=sys.stderr)
            return 1

    samples = samples[:expected_bytes]
    output = Path(__file__).with_name("fixed_samples.bin")
    output.write_bytes(samples)

    words_be = [int.from_bytes(samples[i:i + 2], "big") for i in range(0, min(32, len(samples)), 2)]
    words_le = [int.from_bytes(samples[i:i + 2], "little") for i in range(0, min(32, len(samples)), 2)]
    print(f"Saved {len(samples)} bytes to {output}")
    print("First 16 words (big-endian):", " ".join(f"{word:04X}" for word in words_be))
    print("First 16 words (little-endian):", " ".join(f"{word:04X}" for word in words_le))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
