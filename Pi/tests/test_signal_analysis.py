import json
import re
import sys
import tempfile
import unittest
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from calibration import Calibration
from protocol import FRAME_SAMPLES, SAMPLE_RATE
from signal_analysis import analyze_frame


class SignalAnalysisTests(unittest.TestCase):
    def setUp(self):
        self.time = np.arange(FRAME_SAMPLES) / SAMPLE_RATE
        self.scale = Calibration().mv_per_code(100_000.0)

    def synthesize(self, components, dc=321.0, noise=1.5):
        values = np.full(FRAME_SAMPLES, dc)
        for frequency, peak_codes, phase in components:
            values += peak_codes * np.sin(2 * np.pi * frequency * self.time + phase)
        values += np.random.default_rng(42).normal(0, noise, FRAME_SAMPLES)
        return np.rint(values).astype(np.int16)

    def test_three_component_frequency_amplitude_rms_and_vpp(self):
        source = [(10_123.4, 1200.0, 0.3),
                  (50_321.7, 500.0, -1.1),
                  (199_876.2, 260.0, 2.0)]
        result = analyze_frame(self.synthesize(source), Calibration(), 3)
        self.assertTrue(result.valid, result.reason)
        self.assertEqual(len(result.components), 3)
        for measured, expected in zip(result.components, source):
            self.assertLess(abs(measured.frequency_hz - expected[0]), 1000.0)
            expected_mv = expected[1] * self.scale
            self.assertLess(abs(measured.amplitude_mv_peak - expected_mv), 5.0)
        expected_rms = np.sqrt(sum((amp * self.scale) ** 2 / 2
                                   for _, amp, _ in source))
        self.assertLess(abs(result.rms_mv - expected_rms), 5.0)
        self.assertAlmostEqual(result.display_time_s[-1],
                               3.0 / result.fundamental_hz, places=12)

    def test_clipping_and_no_signal_are_invalid(self):
        clipped = self.synthesize([(100_000.0, 1000.0, 0.0)])
        clipped[100] = 32767
        self.assertFalse(analyze_frame(clipped, Calibration()).valid)
        silence = np.zeros(FRAME_SAMPLES, dtype=np.int16)
        self.assertFalse(analyze_frame(silence, Calibration()).valid)

    def test_strong_out_of_band_signal_reports_its_frequency(self):
        samples = self.synthesize([(1_000.0, 8000.0, 0.2)], noise=1.0)
        result = analyze_frame(samples, Calibration())
        self.assertFalse(result.valid)
        self.assertIn("主能量在分析带外", result.reason)
        match = re.search(r"（([0-9.]+) kHz）", result.reason)
        self.assertIsNotNone(match, result.reason)
        measured_hz = float(match.group(1)) * 1000.0
        self.assertLess(abs(measured_hz - 1_000.0),
                        SAMPLE_RATE / FRAME_SAMPLES)

    def test_small_lower_frequency_spur_is_not_fundamental(self):
        samples = self.synthesize([
            (200_000.0, 12_000.0, 0.4),
            (87_236.0, 120.0, -0.8),
        ], noise=2.0)
        result = analyze_frame(samples, Calibration())
        self.assertTrue(result.valid, result.reason)
        self.assertLess(abs(result.fundamental_hz - 200_000.0), 1000.0)
        self.assertEqual(len(result.components), 1)

    def test_frequency_band_and_50_to_250_mvpp(self):
        for frequency, vpp_mv, phase in [
                (10_000.0, 50.0, -2.2),
                (123_789.0, 137.0, 1.4),
                (500_000.0, 250.0, 0.7)]:
            with self.subTest(frequency=frequency, vpp_mv=vpp_mv):
                peak_codes = (vpp_mv / 2.0) / self.scale
                samples = self.synthesize([(frequency, peak_codes, phase)],
                                          dc=-500.0, noise=3.0)
                result = analyze_frame(samples, Calibration())
                self.assertTrue(result.valid, result.reason)
                self.assertLess(abs(result.fundamental_hz - frequency), 1000.0)
                self.assertLess(abs(result.vpp_mv - vpp_mv), 5.0)

    def test_calibration_interpolation_and_persistence(self):
        calibration = Calibration()
        calibration.set_zero(12.5)
        calibration.set_amplitude_point(10_000, 0.02)
        calibration.set_amplitude_point(100_000, 0.04)
        self.assertAlmostEqual(calibration.mv_per_code(55_000), 0.03)
        self.assertAlmostEqual(calibration.mv_per_code(1_000), 0.02)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "calibration.json"
            calibration.save(path)
            loaded = Calibration.load(path)
            self.assertEqual(json.loads(path.read_text())["version"], 1)
            self.assertAlmostEqual(loaded.zero_code, 12.5)
            self.assertAlmostEqual(loaded.mv_per_code(55_000), 0.03)


if __name__ == "__main__":
    unittest.main()
