#!/usr/bin/env python3
"""Raspberry Pi SPI mode-0 loopback test for spi_echo_top."""

import argparse
import sys

import spidev


def main() -> int:
    parser = argparse.ArgumentParser(description="Test FPGA SPI one-byte echo")
    parser.add_argument("--bus", type=int, default=0)
    parser.add_argument("--cs", type=int, default=0)
    parser.add_argument("--speed", type=int, default=500_000)
    args = parser.parse_args()

    tx = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88]
    expected = [0xA5] + tx[:-1]
    spi = spidev.SpiDev()
    try:
        spi.open(args.bus, args.cs)
        spi.mode = 0
        spi.bits_per_word = 8
        spi.max_speed_hz = args.speed
        rx = spi.xfer2(tx)  # CS stays low for the whole transaction.

        print("TX      :", " ".join(f"{x:02X}" for x in tx))
        print("RX      :", " ".join(f"{x:02X}" for x in rx))
        print("EXPECTED:", " ".join(f"{x:02X}" for x in expected))
        if rx == expected:
            print("PASS: FPGA SPI loopback")
            return 0

        for index, (actual, want) in enumerate(zip(rx, expected)):
            if actual != want:
                print(f"byte {index}: expected 0x{want:02X}, got 0x{actual:02X}")
        return 1
    except FileNotFoundError:
        print(f"SPI device /dev/spidev{args.bus}.{args.cs} not found", file=sys.stderr)
        return 2
    except PermissionError:
        print("No permission to access SPI; try enabling SPI or running with sudo", file=sys.stderr)
        return 3
    except Exception as exc:  # hardware/library errors should be visible to CI/user
        print(f"SPI test error: {exc}", file=sys.stderr)
        return 4
    finally:
        spi.close()


if __name__ == "__main__":
    raise SystemExit(main())
