#!/usr/bin/env python3
"""One-shot FPGA query/capture diagnostic without the Qt GUI."""

from __future__ import annotations

import sys
import time

import numpy as np

from protocol import SAMPLE_RATE, UdpFpgaClient


def main() -> int:
    client = UdpFpgaClient()
    try:
        print("[1/2] 查询 FPGA 192.168.0.2:8080 ...", flush=True)
        started = time.monotonic()
        info = client.query()
        print(f"查询成功 ({(time.monotonic() - started) * 1000:.1f} ms): {info}")

        print("[2/2] 请求 16384 点完整帧 ...", flush=True)
        started = time.monotonic()
        samples, frame_id, request_id = client.capture_frame()
        elapsed_ms = (time.monotonic() - started) * 1000
        print(f"采集成功 ({elapsed_ms:.1f} ms): request_id={request_id}, "
              f"frame_id={frame_id}, points={samples.size}, "
              f"min={int(samples.min())}, max={int(samples.max())}")
        centered = samples.astype(float) - float(np.mean(samples))
        window = np.hanning(samples.size)
        amplitude = 2.0 * np.abs(np.fft.rfft(centered * window)) / np.sum(window)
        frequency = np.fft.rfftfreq(samples.size, 1.0 / SAMPLE_RATE)
        dominant = int(np.argmax(amplitude[1:])) + 1
        print(f"原始均值={float(np.mean(samples)):.3f} code, "
              f"时域RMS={float(np.sqrt(np.mean(centered ** 2))):.3f} code")
        print(f"全频带最强分量={frequency[dominant] / 1000:.3f} kHz, "
              f"峰值={amplitude[dominant]:.3f} code")
        return 0
    except Exception as exc:
        print(f"诊断失败: {type(exc).__name__}: {exc}", file=sys.stderr)
        return 1
    finally:
        client.close()


if __name__ == "__main__":
    raise SystemExit(main())
