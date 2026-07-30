#!/usr/bin/env python3
"""FFT peak detection and simultaneous sinusoidal least-squares fitting."""

from __future__ import annotations

from dataclasses import dataclass
from typing import List, Optional

import numpy as np

from calibration import Calibration
from protocol import FRAME_SAMPLES, SAMPLE_RATE

MIN_FREQUENCY = 10_000.0
MAX_FREQUENCY = 500_000.0
MAX_COMPONENTS = 3


@dataclass(frozen=True)
class Component:
    frequency_hz: float
    amplitude_codes: float
    amplitude_mv_peak: float
    phase_rad: float


@dataclass
class AnalysisResult:
    valid: bool
    reason: str
    mean_code: float
    clipped: bool
    residual_ratio: float
    fundamental_hz: float
    rms_mv: float
    vpp_mv: float
    components: List[Component]
    spectrum_frequency_hz: np.ndarray
    spectrum_mv_peak: np.ndarray
    display_time_s: np.ndarray
    display_waveform_mv: np.ndarray


def _parabolic_offset(left: float, center: float, right: float) -> float:
    values = np.log(np.maximum([left, center, right], 1e-30))
    denominator = values[0] - 2.0 * values[1] + values[2]
    if abs(denominator) < 1e-15:
        return 0.0
    return float(np.clip(0.5 * (values[0] - values[2]) / denominator,
                         -1.0, 1.0))


def _tone_strength(signal: np.ndarray, time_axis: np.ndarray,
                   frequency_hz: float) -> float:
    phase = 2.0 * np.pi * frequency_hz * time_axis
    cosine = np.cos(phase)
    sine = np.sin(phase)
    return float(np.hypot(signal @ cosine, signal @ sine))


def _refine_frequency(signal: np.ndarray, time_axis: np.ndarray,
                      initial_hz: float, bin_hz: float) -> float:
    # Nine points cover the required +/- one-bin interval at 0.25-bin
    # spacing; the final parabola supplies sub-grid resolution while keeping
    # the Pi 4 analysis time below a 50 ms display frame budget.
    grid = np.unique(np.clip(
        initial_hz + np.linspace(-bin_hz, bin_hz, 9),
        MIN_FREQUENCY, MAX_FREQUENCY))
    power = np.asarray([_tone_strength(signal, time_axis, f) for f in grid])
    best = int(np.argmax(power))
    if best == 0 or best == len(grid) - 1:
        return float(grid[best])
    left_step = grid[best] - grid[best - 1]
    right_step = grid[best + 1] - grid[best]
    if not np.isclose(left_step, right_step, rtol=1e-9, atol=1e-9):
        return float(grid[best])
    offset = _parabolic_offset(power[best - 1], power[best], power[best + 1])
    return float(grid[best] + offset * left_step)


def _empty_result(reason: str, mean_code: float, clipped: bool,
                  frequencies: np.ndarray, spectrum: np.ndarray) -> AnalysisResult:
    return AnalysisResult(False, reason, mean_code, clipped, float("inf"),
                          0.0, 0.0, 0.0, [], frequencies, spectrum,
                          np.empty(0), np.empty(0))


def analyze_frame(samples: np.ndarray, calibration: Calibration,
                  display_periods: int = 1) -> AnalysisResult:
    raw = np.asarray(samples, dtype=np.float64)
    if raw.size != FRAME_SAMPLES:
        return _empty_result(f"采样点数错误：{raw.size}", float(np.mean(raw)),
                             False, np.empty(0), np.empty(0))

    mean_code = float(np.mean(raw))
    centered = raw - mean_code
    clipped = bool(np.any(raw >= 32760) or np.any(raw <= -32760))
    window = np.hanning(raw.size)
    fft_values = np.fft.rfft(centered * window)
    frequencies = np.fft.rfftfreq(raw.size, 1.0 / SAMPLE_RATE)
    bin_hz = SAMPLE_RATE / FRAME_SAMPLES
    amplitude_codes = (2.0 / np.sum(window)) * np.abs(fft_values)
    spectrum_mv = amplitude_codes * calibration.mv_per_code_array(frequencies)

    # Accept the FFT bin whose frequency cell overlaps a measurement-band
    # boundary. At 8.125 MSPS, 10 kHz is not a coherent FFT bin: the nearest
    # centre is 9.918 kHz even though its cell contains 10 kHz. Excluding that
    # bin would make a valid boundary-frequency signal disappear before the
    # subsequent interpolation/refinement stage.
    band = np.flatnonzero(
        (frequencies >= MIN_FREQUENCY - 0.5 * bin_hz) &
        (frequencies <= MAX_FREQUENCY + 0.5 * bin_hz))
    if band.size < 3:
        return _empty_result("分析频带为空", mean_code, clipped,
                             frequencies, spectrum_mv)
    # Keep the exact 10 kHz and 500 kHz boundary bins; their neighboring bin
    # may lie just outside the accepted measurement band but is still valid
    # for local-maximum detection and interpolation.
    local = band[(band > 0) & (band < amplitude_codes.size - 1)]
    peaks = local[(amplitude_codes[local] > amplitude_codes[local - 1]) &
                  (amplitude_codes[local] >= amplitude_codes[local + 1])]
    noise_floor = float(np.median(amplitude_codes[band]))
    threshold = max(noise_floor * 6.0, 2.0)
    peaks = peaks[amplitude_codes[peaks] >= threshold]

    # "Effective spectral line" also needs a level relative to the dominant
    # component. Without this gate, tiny clock/front-end spurs can enter the
    # top-three list and an unrelated lower-frequency spur is then mistaken
    # for the fundamental. The competition amplitude range permits a 5:1
    # component ratio, so a 5% gate retains legitimate components with margin.
    if peaks.size:
        relative_threshold = 0.05 * float(np.max(amplitude_codes[peaks]))
        peaks = peaks[amplitude_codes[peaks] >=
                      max(threshold, relative_threshold)]

    non_dc = amplitude_codes[1:]
    dominant_index = int(np.argmax(non_dc)) + 1
    dominant_frequency = float(frequencies[dominant_index])
    if 0 < dominant_index < amplitude_codes.size - 1:
        dominant_frequency += _parabolic_offset(
            amplitude_codes[dominant_index - 1],
            amplitude_codes[dominant_index],
            amplitude_codes[dominant_index + 1]) * bin_hz
    strongest_in_band = float(np.max(amplitude_codes[band]))
    dominant_out_of_band = (
        (dominant_frequency < MIN_FREQUENCY or
         dominant_frequency > MAX_FREQUENCY) and
        amplitude_codes[dominant_index] > max(3.0 * strongest_in_band,
                                               threshold)
    )
    if peaks.size == 0:
        reason = (f"主能量在分析带外（{dominant_frequency / 1000:.3f} kHz），"
                  "有效范围为10–500 kHz") if dominant_out_of_band else "未检测到可靠信号"
        return _empty_result(reason, mean_code, clipped,
                             frequencies, spectrum_mv)

    # Hann leakage creates small local sidelobe maxima around a strong tone.
    # Select by descending strength while suppressing a twelve-bin (6 kHz)
    # neighborhood so sidelobes are not reported as independent components.
    chosen = []
    for candidate in peaks[np.argsort(amplitude_codes[peaks])[::-1]]:
        if all(abs(int(candidate) - int(existing)) > 12 for existing in chosen):
            chosen.append(int(candidate))
            if len(chosen) == MAX_COMPONENTS:
                break
    selected = np.asarray(sorted(chosen), dtype=int)
    time_axis = np.arange(raw.size, dtype=np.float64) / SAMPLE_RATE
    refined = []
    for index in selected:
        offset = _parabolic_offset(amplitude_codes[index - 1],
                                   amplitude_codes[index],
                                   amplitude_codes[index + 1])
        coarse = frequencies[index] + offset * bin_hz
        refined.append(_refine_frequency(centered, time_axis, coarse, bin_hz))

    columns = []
    for frequency in refined:
        angle = 2.0 * np.pi * frequency * time_axis
        columns.extend((np.sin(angle), np.cos(angle)))
    columns.append(np.ones(raw.size))
    design = np.column_stack(columns)
    coefficients, _residuals, _rank, _singular = np.linalg.lstsq(
        design, centered, rcond=None)
    fitted = design @ coefficients
    signal_rms = float(np.sqrt(np.mean(fitted * fitted)))
    residual_rms = float(np.sqrt(np.mean((centered - fitted) ** 2)))
    residual_ratio = residual_rms / max(signal_rms, 1e-12)

    components: List[Component] = []
    for i, frequency in enumerate(refined):
        sine_coefficient = float(coefficients[2 * i])
        cosine_coefficient = float(coefficients[2 * i + 1])
        amplitude = float(np.hypot(sine_coefficient, cosine_coefficient))
        phase = float(np.arctan2(cosine_coefficient, sine_coefficient) +
                      calibration.phase_radians(frequency))
        components.append(Component(
            frequency, amplitude, amplitude * calibration.mv_per_code(frequency),
            phase,
        ))
    components.sort(key=lambda item: item.frequency_hz)

    # Apply the same criterion to fitted amplitudes, which are more accurate
    # than window-bin amplitudes when tones are not coherent with the FFT.
    if components:
        strongest_fit = max(item.amplitude_codes for item in components)
        components = [item for item in components
                      if item.amplitude_codes >= 0.05 * strongest_fit]

    # A strong signal outside the specified 10--500 kHz measurement band can
    # leak small sidelobes into the band. Report the actual condition instead
    # of presenting those sidelobes as three poorly fitted components.
    if clipped:
        reason = "ADC削顶"
    elif dominant_out_of_band:
        reason = (f"主能量在分析带外（{dominant_frequency / 1000:.3f} kHz），"
                  "有效范围为10–500 kHz")
    elif residual_ratio > 0.35:
        explained = 100.0 / (1.0 + residual_ratio * residual_ratio)
        reason = (f"拟合残差过大（仅解释{explained:.2f}%时域能量），"
                  "请检查输入频率、幅度或ADC数据顺序")
    elif not components or components[0].amplitude_codes < threshold:
        reason = "信号幅度不足"
    else:
        reason = ""

    fundamental = components[0].frequency_hz if components else 0.0
    rms_mv = float(np.sqrt(sum(c.amplitude_mv_peak ** 2 / 2.0
                               for c in components)))
    periods = 3 if display_periods == 3 else 1
    if fundamental > 0:
        display_time = np.linspace(0.0, periods / fundamental, 4096,
                                   endpoint=True)
        vpp_time = np.linspace(0.0, 1.0 / fundamental, 4096,
                               endpoint=True)
        fundamental_phase = components[0].phase_rad
        display_waveform = np.zeros_like(display_time)
        vpp_waveform = np.zeros_like(vpp_time)
        for component in components:
            shifted_phase = (component.phase_rad -
                             component.frequency_hz / fundamental *
                             fundamental_phase)
            display_waveform += component.amplitude_mv_peak * np.sin(
                2.0 * np.pi * component.frequency_hz * display_time +
                shifted_phase)
            vpp_waveform += component.amplitude_mv_peak * np.sin(
                2.0 * np.pi * component.frequency_hz * vpp_time +
                shifted_phase)
        vpp_mv = float(np.ptp(vpp_waveform))
    else:
        display_time = np.empty(0)
        display_waveform = np.empty(0)
        vpp_mv = 0.0

    return AnalysisResult(not reason, reason, mean_code, clipped,
                          residual_ratio, fundamental, rms_mv, vpp_mv,
                          components, frequencies, spectrum_mv,
                          display_time, display_waveform)


def fit_known_tone_codes(samples: np.ndarray, frequency_hz: float) -> float:
    """Peak amplitude in ADC codes at a user-supplied calibration frequency."""
    values = np.asarray(samples, dtype=float)
    values -= np.mean(values)
    time_axis = np.arange(values.size, dtype=float) / SAMPLE_RATE
    angle = 2.0 * np.pi * frequency_hz * time_axis
    design = np.column_stack((np.sin(angle), np.cos(angle),
                              np.ones(values.size)))
    coefficients, *_ = np.linalg.lstsq(design, values, rcond=None)
    return float(np.hypot(coefficients[0], coefficients[1]))
