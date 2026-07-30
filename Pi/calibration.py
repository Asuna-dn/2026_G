#!/usr/bin/env python3
"""Persistent frequency-dependent amplitude and phase calibration."""

from __future__ import annotations

import json
import os
import tempfile
from dataclasses import dataclass, field
from pathlib import Path
from typing import List

import numpy as np

from protocol import SAMPLE_RATE

DEFAULT_ADC_FS_MVPP = 2250.0
DEFAULT_MV_PER_CODE = (DEFAULT_ADC_FS_MVPP / 2.0) / 32768.0


@dataclass
class CalibrationPoint:
    frequency_hz: float
    mv_per_code: float
    phase_deg: float = 0.0


@dataclass
class Calibration:
    version: int = 1
    sample_rate: int = SAMPLE_RATE
    adc_full_scale_mvpp: float = DEFAULT_ADC_FS_MVPP
    zero_code: float = 0.0
    analog_gain: float = 1.0
    points: List[CalibrationPoint] = field(default_factory=list)
    calibrated: bool = False

    @classmethod
    def load(cls, path: Path) -> "Calibration":
        if not path.exists():
            return cls()
        try:
            raw = json.loads(path.read_text(encoding="utf-8"))
            points = [CalibrationPoint(
                float(item["frequency_hz"]), float(item["mv_per_code"]),
                float(item.get("phase_deg", 0.0)))
                for item in raw.get("points", [])]
            return cls(
                version=int(raw.get("version", 1)),
                sample_rate=int(raw.get("sample_rate", SAMPLE_RATE)),
                adc_full_scale_mvpp=float(raw.get("adc_full_scale_mvpp",
                                                   DEFAULT_ADC_FS_MVPP)),
                zero_code=float(raw.get("zero_code", 0.0)),
                analog_gain=float(raw.get("analog_gain", 1.0)),
                points=sorted(points, key=lambda p: p.frequency_hz),
                calibrated=bool(raw.get("calibrated", bool(points))),
            )
        except (OSError, ValueError, KeyError, TypeError) as exc:
            raise RuntimeError(f"无法读取标定文件 {path}: {exc}") from exc

    def save(self, path: Path) -> None:
        payload = {
            "version": self.version,
            "sample_rate": self.sample_rate,
            "adc_full_scale_mvpp": self.adc_full_scale_mvpp,
            "zero_code": self.zero_code,
            "analog_gain": self.analog_gain,
            "calibrated": self.calibrated,
            "points": [vars(point) for point in sorted(
                self.points, key=lambda p: p.frequency_hz)],
        }
        path.parent.mkdir(parents=True, exist_ok=True)
        fd, temp_name = tempfile.mkstemp(prefix=path.name, suffix=".tmp",
                                         dir=str(path.parent))
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                json.dump(payload, handle, ensure_ascii=False, indent=2)
                handle.write("\n")
            os.replace(temp_name, path)
        finally:
            if os.path.exists(temp_name):
                os.unlink(temp_name)

    def _interp(self, frequency_hz: float, attr: str, default: float) -> float:
        if not self.points:
            return default
        x = np.asarray([p.frequency_hz for p in self.points], dtype=float)
        y = np.asarray([getattr(p, attr) for p in self.points], dtype=float)
        return float(np.interp(frequency_hz, x, y, left=y[0], right=y[-1]))

    def mv_per_code(self, frequency_hz: float) -> float:
        default = (self.adc_full_scale_mvpp / 2.0) / 32768.0
        gain = max(abs(self.analog_gain), 1e-12)
        # Frequency points are established with a known voltage at the whole
        # instrument input and therefore already include front-end gain.  The
        # explicit analog gain is used only by the uncalibrated fallback.
        if self.points:
            return self._interp(frequency_hz, "mv_per_code", default)
        return default / gain

    def phase_radians(self, frequency_hz: float) -> float:
        degrees = self._interp(frequency_hz, "phase_deg", 0.0)
        return float(np.deg2rad(degrees))

    def mv_per_code_array(self, frequencies_hz: np.ndarray) -> np.ndarray:
        frequencies = np.asarray(frequencies_hz, dtype=float)
        if not self.points:
            return np.full_like(frequencies, self.mv_per_code(0.0))
        x = np.asarray([p.frequency_hz for p in self.points], dtype=float)
        y = np.asarray([p.mv_per_code for p in self.points], dtype=float)
        return np.interp(frequencies, x, y, left=y[0], right=y[-1])

    def set_zero(self, zero_code: float) -> None:
        self.zero_code = float(zero_code)
        self.calibrated = True

    def set_amplitude_point(self, frequency_hz: float,
                            mv_per_code: float) -> None:
        if frequency_hz <= 0 or mv_per_code <= 0:
            raise ValueError("频率和mV/code必须大于0")
        replacement = CalibrationPoint(float(frequency_hz),
                                       float(mv_per_code), 0.0)
        for index, point in enumerate(self.points):
            if abs(point.frequency_hz - frequency_hz) < 0.5:
                replacement.phase_deg = point.phase_deg
                self.points[index] = replacement
                break
        else:
            self.points.append(replacement)
        self.points.sort(key=lambda p: p.frequency_hz)
        self.calibrated = True
