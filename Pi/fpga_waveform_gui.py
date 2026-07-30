#!/usr/bin/env python3
"""PyQt5 measurement application for the G26A FPGA acquisition device."""

from __future__ import annotations

import sys
import time
import copy
import queue
from pathlib import Path
from typing import List, Optional

import numpy as np

try:
    from PyQt5 import QtCore, QtGui, QtWidgets
    import pyqtgraph as pg
except ImportError as exc:  # clear terminal error when installation is incomplete
    raise SystemExit(
        "缺少PyQt5或pyqtgraph，请先运行 Pi/install_pi.sh"
    ) from exc

from calibration import Calibration
from protocol import (FRAME_SAMPLES, PACKETS_PER_FRAME, SAMPLE_RATE,
                      DeviceInfo, UdpFpgaClient)
from signal_analysis import (AnalysisResult, analyze_frame,
                             fit_known_tone_codes)

APP_DIR = Path(__file__).resolve().parent
CALIBRATION_PATH = APP_DIR / "calibration.json"

pg.setConfigOptions(antialias=True, background="#10151c", foreground="#cbd5e1")


class AcquisitionThread(QtCore.QThread):
    frame_received = QtCore.pyqtSignal(object, int, float)
    device_info = QtCore.pyqtSignal(object)
    network_status = QtCore.pyqtSignal(str, bool)

    def __init__(self, parent=None):
        super().__init__(parent)
        self._running = True

    def stop(self) -> None:
        self._running = False

    def run(self) -> None:
        client = UdpFpgaClient()
        completed = 0
        fps_started = time.monotonic()
        queried = False
        try:
            client.open()
            while self._running:
                try:
                    stage = "查询"
                    if not queried:
                        info = client.query()
                        if (info.sample_rate != SAMPLE_RATE or
                                info.frame_samples != FRAME_SAMPLES or
                                info.packets_per_frame != PACKETS_PER_FRAME or
                                info.bits != 16 or not info.signed):
                            raise RuntimeError("FPGA查询元数据与上位机配置不一致")
                        self.device_info.emit(info)
                        queried = True
                    stage = "采集"
                    frame, frame_id, _request_id = client.capture_frame()
                    completed += 1
                    elapsed = time.monotonic() - fps_started
                    fps = completed / elapsed if elapsed > 0 else 0.0
                    if elapsed >= 2.0:
                        completed = 0
                        fps_started = time.monotonic()
                    self.frame_received.emit(frame, frame_id, fps)
                    self.network_status.emit("UDP连接正常", True)
                except Exception as exc:
                    queried = False
                    self.network_status.emit(f"{stage}失败：{exc}", False)
                    for _ in range(10):
                        if not self._running:
                            break
                        self.msleep(50)
        finally:
            client.close()


class AnalysisThread(QtCore.QThread):
    """Analyze only the newest complete frame; stale queued frames are dropped."""

    result_ready = QtCore.pyqtSignal(object)

    def __init__(self, parent=None):
        super().__init__(parent)
        self._running = True
        self._queue: queue.Queue = queue.Queue(maxsize=1)

    def submit(self, samples: np.ndarray, calibration: Calibration,
               display_periods: int) -> None:
        item = (samples, copy.deepcopy(calibration), display_periods)
        try:
            self._queue.get_nowait()
        except queue.Empty:
            pass
        try:
            self._queue.put_nowait(item)
        except queue.Full:
            pass

    def stop(self) -> None:
        self._running = False

    def run(self) -> None:
        while self._running:
            try:
                samples, calibration, periods = self._queue.get(timeout=0.1)
            except queue.Empty:
                continue
            self.result_ready.emit(analyze_frame(samples, calibration, periods))


class MetricCard(QtWidgets.QFrame):
    def __init__(self, title: str, parent=None):
        super().__init__(parent)
        self.setFrameShape(QtWidgets.QFrame.StyledPanel)
        layout = QtWidgets.QVBoxLayout(self)
        caption = QtWidgets.QLabel(title)
        caption.setStyleSheet("color:#94a3b8")
        self.value = QtWidgets.QLabel("--")
        font = self.value.font()
        font.setPointSize(18)
        font.setBold(True)
        self.value.setFont(font)
        layout.addWidget(caption)
        layout.addWidget(self.value)


class MainWindow(QtWidgets.QMainWindow):
    def __init__(self):
        super().__init__()
        self.setWindowTitle("G题 周期信号测量分析装置")
        self.resize(1280, 800)
        try:
            self.calibration = Calibration.load(CALIBRATION_PATH)
            calibration_error = ""
        except RuntimeError as exc:
            self.calibration = Calibration()
            calibration_error = str(exc)
        self.display_periods = 1
        self.last_samples: Optional[np.ndarray] = None
        self.last_result: Optional[AnalysisResult] = None
        self.calibration_mode: Optional[str] = None
        self.calibration_frames: List[float] = []
        self.calibration_frequency = 0.0
        self.calibration_peak_mv = 0.0
        self.worker: Optional[AcquisitionThread] = None
        self.pending_result: Optional[AnalysisResult] = None

        self._build_ui()
        self.analysis_worker = AnalysisThread(self)
        self.analysis_worker.result_ready.connect(self._on_analysis_result)
        self.analysis_worker.start()
        self.render_timer = QtCore.QTimer(self)
        self.render_timer.setInterval(100)  # cap expensive pyqtgraph updates at 10 FPS
        self.render_timer.timeout.connect(self._flush_result)
        self.render_timer.start()
        self._refresh_calibration_view()
        if calibration_error:
            self.status_label.setText(calibration_error)
        self.start_acquisition()

    def _build_ui(self) -> None:
        central = QtWidgets.QWidget()
        root = QtWidgets.QVBoxLayout(central)
        root.setContentsMargins(10, 10, 10, 8)

        toolbar = QtWidgets.QHBoxLayout()
        self.start_button = QtWidgets.QPushButton("开始采集")
        self.stop_button = QtWidgets.QPushButton("停止采集")
        self.start_button.clicked.connect(self.start_acquisition)
        self.stop_button.clicked.connect(self.stop_acquisition)
        self.network_label = QtWidgets.QLabel("网络：正在连接")
        self.frame_label = QtWidgets.QLabel("帧：--")
        self.fps_label = QtWidgets.QLabel("帧率：--")
        toolbar.addWidget(self.start_button)
        toolbar.addWidget(self.stop_button)
        toolbar.addSpacing(16)
        toolbar.addWidget(self.network_label)
        toolbar.addStretch(1)
        toolbar.addWidget(self.frame_label)
        toolbar.addWidget(self.fps_label)
        root.addLayout(toolbar)

        self.tabs = QtWidgets.QTabWidget()
        self.tabs.addTab(self._build_time_page(), "时域")
        self.tabs.addTab(self._build_spectrum_page(), "频谱")
        self.tabs.addTab(self._build_calibration_page(), "标定")
        root.addWidget(self.tabs, 1)

        self.status_label = QtWidgets.QLabel("等待完整采样帧")
        self.status_label.setFrameShape(QtWidgets.QFrame.StyledPanel)
        self.status_label.setContentsMargins(8, 5, 8, 5)
        root.addWidget(self.status_label)
        self.setCentralWidget(central)

    def _build_time_page(self) -> QtWidgets.QWidget:
        page = QtWidgets.QWidget()
        layout = QtWidgets.QVBoxLayout(page)
        cards = QtWidgets.QHBoxLayout()
        self.vpp_card = MetricCard("峰峰值")
        self.rms_card = MetricCard("真有效值")
        self.frequency_card = MetricCard("基频")
        self.valid_card = MetricCard("测量状态")
        for card in (self.vpp_card, self.rms_card,
                     self.frequency_card, self.valid_card):
            cards.addWidget(card)
        layout.addLayout(cards)

        controls = QtWidgets.QHBoxLayout()
        controls.addWidget(QtWidgets.QLabel("稳定显示："))
        one = QtWidgets.QRadioButton("1个完整周期")
        three = QtWidgets.QRadioButton("3个完整周期")
        one.setChecked(True)
        one.toggled.connect(lambda checked: checked and self._set_periods(1))
        three.toggled.connect(lambda checked: checked and self._set_periods(3))
        controls.addWidget(one)
        controls.addWidget(three)
        controls.addStretch(1)
        layout.addLayout(controls)

        self.time_plot = pg.PlotWidget(labels={"bottom": "时间 (µs)",
                                               "left": "电压 (mV)"})
        self.time_plot.showGrid(x=True, y=True, alpha=0.25)
        self.time_curve = self.time_plot.plot(pen=pg.mkPen("#22d3ee", width=2))
        layout.addWidget(self.time_plot, 1)
        return page

    def _build_spectrum_page(self) -> QtWidgets.QWidget:
        page = QtWidgets.QWidget()
        layout = QtWidgets.QHBoxLayout(page)
        self.spectrum_plot = pg.PlotWidget(labels={"bottom": "频率 (kHz)",
                                                   "left": "峰值幅度 (mV)"})
        self.spectrum_plot.showGrid(x=True, y=True, alpha=0.25)
        self.spectrum_plot.setXRange(10, 500, padding=0)
        self.spectrum_curve = self.spectrum_plot.plot(
            pen=pg.mkPen("#64748b", width=1))
        self.peak_curve = self.spectrum_plot.plot(
            pen=None, symbol="o", symbolSize=11,
            symbolBrush="#f59e0b", symbolPen="#fbbf24")
        layout.addWidget(self.spectrum_plot, 1)
        self.component_table = QtWidgets.QTableWidget(3, 3)
        self.component_table.setHorizontalHeaderLabels(
            ["频率", "峰值", "相位"])
        self.component_table.verticalHeader().setVisible(False)
        self.component_table.horizontalHeader().setSectionResizeMode(
            QtWidgets.QHeaderView.Stretch)
        self.component_table.setMaximumWidth(360)
        self.component_table.setEditTriggers(QtWidgets.QAbstractItemView.NoEditTriggers)
        layout.addWidget(self.component_table)
        return page

    def _build_calibration_page(self) -> QtWidgets.QWidget:
        page = QtWidgets.QWidget()
        layout = QtWidgets.QVBoxLayout(page)
        self.calibration_state = QtWidgets.QLabel()
        layout.addWidget(self.calibration_state)

        zero_group = QtWidgets.QGroupBox("零点标定")
        zero_layout = QtWidgets.QHBoxLayout(zero_group)
        zero_layout.addWidget(QtWidgets.QLabel("将输入短路后采集10帧中位数。"))
        zero_layout.addStretch(1)
        zero_button = QtWidgets.QPushButton("开始零点标定")
        zero_button.clicked.connect(self._start_zero_calibration)
        zero_layout.addWidget(zero_button)
        layout.addWidget(zero_group)

        amplitude_group = QtWidgets.QGroupBox("已知单频幅值标定")
        form = QtWidgets.QGridLayout(amplitude_group)
        self.cal_frequency = QtWidgets.QDoubleSpinBox()
        self.cal_frequency.setRange(10.0, 500.0)
        self.cal_frequency.setDecimals(3)
        self.cal_frequency.setValue(100.0)
        self.cal_frequency.setSuffix(" kHz")
        self.cal_amplitude = QtWidgets.QDoubleSpinBox()
        self.cal_amplitude.setRange(0.001, 5000.0)
        self.cal_amplitude.setDecimals(3)
        self.cal_amplitude.setValue(100.0)
        self.cal_amplitude.setSuffix(" mV")
        self.cal_unit = QtWidgets.QComboBox()
        self.cal_unit.addItems(["Vpp", "峰值"])
        amplitude_button = QtWidgets.QPushButton("采集10帧并写入标定点")
        amplitude_button.clicked.connect(self._start_amplitude_calibration)
        form.addWidget(QtWidgets.QLabel("输入频率"), 0, 0)
        form.addWidget(self.cal_frequency, 0, 1)
        form.addWidget(QtWidgets.QLabel("已知幅值"), 1, 0)
        form.addWidget(self.cal_amplitude, 1, 1)
        form.addWidget(self.cal_unit, 1, 2)
        form.addWidget(amplitude_button, 2, 0, 1, 3)
        layout.addWidget(amplitude_group)

        gain_row = QtWidgets.QHBoxLayout()
        gain_row.addWidget(QtWidgets.QLabel("模拟前级增益："))
        self.gain_spin = QtWidgets.QDoubleSpinBox()
        self.gain_spin.setRange(0.000001, 1_000_000.0)
        self.gain_spin.setDecimals(6)
        self.gain_spin.setValue(self.calibration.analog_gain)
        gain_row.addWidget(self.gain_spin)
        gain_button = QtWidgets.QPushButton("保存增益")
        gain_button.clicked.connect(self._save_gain)
        gain_row.addWidget(gain_button)
        gain_row.addStretch(1)
        layout.addLayout(gain_row)

        self.calibration_table = QtWidgets.QTableWidget(0, 3)
        self.calibration_table.setHorizontalHeaderLabels(
            ["频率 (kHz)", "mV/code", "相位修正 (°)"])
        self.calibration_table.horizontalHeader().setSectionResizeMode(
            QtWidgets.QHeaderView.Stretch)
        self.calibration_table.setEditTriggers(
            QtWidgets.QAbstractItemView.NoEditTriggers)
        layout.addWidget(self.calibration_table, 1)
        return page

    @QtCore.pyqtSlot()
    def start_acquisition(self) -> None:
        if self.worker is not None and self.worker.isRunning():
            return
        self.worker = AcquisitionThread(self)
        self.worker.frame_received.connect(self._on_frame)
        self.worker.device_info.connect(self._on_device_info)
        self.worker.network_status.connect(self._on_network_status)
        self.worker.start()
        self.network_label.setText("网络：正在连接")

    @QtCore.pyqtSlot()
    def stop_acquisition(self) -> None:
        if self.worker is not None:
            self.worker.stop()
            self.worker.wait(1000)
            self.worker = None
        self.network_label.setText("网络：已停止")

    def closeEvent(self, event: QtGui.QCloseEvent) -> None:
        self.stop_acquisition()
        self.analysis_worker.stop()
        self.analysis_worker.wait(1000)
        event.accept()

    @QtCore.pyqtSlot(object)
    def _on_device_info(self, info: DeviceInfo) -> None:
        self.status_label.setText(
            f"FPGA：{info.sample_rate:,} Sa/s，{info.frame_samples}点，"
            f"{info.bits}位有符号，{info.packets_per_frame}包/帧，"
            f"ADC量程{info.adc_full_scale_uvpp / 1000:.1f} mVpp")

    @QtCore.pyqtSlot(str, bool)
    def _on_network_status(self, message: str, ok: bool) -> None:
        self.network_label.setText("网络：" + ("正常" if ok else "异常"))
        self.network_label.setStyleSheet("color:" + ("#22c55e" if ok else "#ef4444"))
        if not ok:
            self._show_invalid(message)

    @QtCore.pyqtSlot(object, int, float)
    def _on_frame(self, samples: np.ndarray, frame_id: int, fps: float) -> None:
        self.last_samples = samples
        self.frame_label.setText(f"帧：{frame_id}")
        self.fps_label.setText(f"帧率：{fps:.1f} FPS")
        if self.calibration_mode:
            self._collect_calibration_frame(samples)
        self.analysis_worker.submit(samples, self.calibration,
                                    self.display_periods)

    @QtCore.pyqtSlot(object)
    def _on_analysis_result(self, result: AnalysisResult) -> None:
        self.pending_result = result

    def _flush_result(self) -> None:
        if self.pending_result is None:
            return
        result = self.pending_result
        self.pending_result = None
        self.last_result = result
        self._render_result(result)

    def _render_result(self, result: AnalysisResult) -> None:
        band = ((result.spectrum_frequency_hz >= 10_000) &
                (result.spectrum_frequency_hz <= 500_000))
        self.spectrum_curve.setData(
            result.spectrum_frequency_hz[band] / 1000.0,
            result.spectrum_mv_peak[band])
        self.peak_curve.setData(
            [c.frequency_hz / 1000.0 for c in result.components],
            [c.amplitude_mv_peak for c in result.components])
        for row in range(3):
            values = ["", "", ""]
            if row < len(result.components):
                item = result.components[row]
                values = [f"{item.frequency_hz / 1000:.3f} kHz",
                          f"{item.amplitude_mv_peak:.3f} mVpk",
                          f"{np.rad2deg(item.phase_rad):.2f}°"]
            for column, value in enumerate(values):
                self.component_table.setItem(row, column,
                                             QtWidgets.QTableWidgetItem(value))

        if not result.valid:
            self._show_invalid(result.reason)
            self.time_curve.setData([], [])
            return
        self.vpp_card.value.setText(f"{result.vpp_mv:.3f} mV")
        self.rms_card.value.setText(f"{result.rms_mv:.3f} mV")
        self.frequency_card.value.setText(f"{result.fundamental_hz / 1000:.3f} kHz")
        self.valid_card.value.setText("有效")
        self.valid_card.value.setStyleSheet("color:#22c55e")
        self.time_curve.setData(result.display_time_s * 1e6,
                                result.display_waveform_mv)
        self.time_plot.setXRange(0.0, self.display_periods /
                                 result.fundamental_hz * 1e6, padding=0)
        calibration_note = "已标定" if self.calibration.calibrated else "未完成整机标定"
        self.status_label.setText(
            f"{calibration_note}；拟合残差 {result.residual_ratio:.2%}；"
            f"检测到 {len(result.components)} 个分量")

    def _show_invalid(self, reason: str) -> None:
        for card in (self.vpp_card, self.rms_card, self.frequency_card):
            card.value.setText("--")
        self.valid_card.value.setText("测量无效")
        self.valid_card.value.setStyleSheet("color:#ef4444")
        self.status_label.setText("测量无效：" + reason)

    def _set_periods(self, periods: int) -> None:
        self.display_periods = periods
        if self.last_samples is not None:
            self.analysis_worker.submit(self.last_samples, self.calibration,
                                        periods)

    def _start_zero_calibration(self) -> None:
        self.calibration_mode = "zero"
        self.calibration_frames.clear()
        self.status_label.setText("零点标定：正在采集 0/10 帧")

    def _start_amplitude_calibration(self) -> None:
        self.calibration_frequency = self.cal_frequency.value() * 1000.0
        entered_mv = self.cal_amplitude.value()
        self.calibration_peak_mv = (entered_mv / 2.0 if
                                    self.cal_unit.currentText() == "Vpp"
                                    else entered_mv)
        self.calibration_mode = "amplitude"
        self.calibration_frames.clear()
        self.status_label.setText("幅值标定：正在采集 0/10 帧")

    def _collect_calibration_frame(self, samples: np.ndarray) -> None:
        if self.calibration_mode == "zero":
            self.calibration_frames.append(float(np.mean(samples)))
        elif self.calibration_mode == "amplitude":
            codes = fit_known_tone_codes(samples, self.calibration_frequency)
            if codes > 1e-6:
                self.calibration_frames.append(codes)
        count = len(self.calibration_frames)
        self.status_label.setText(f"标定：正在采集 {count}/10 帧")
        if count < 10:
            return
        median = float(np.median(self.calibration_frames))
        if self.calibration_mode == "zero":
            self.calibration.set_zero(median)
            message = f"零点标定完成：{median:.3f} code"
        else:
            mv_per_code = self.calibration_peak_mv / max(median, 1e-12)
            self.calibration.set_amplitude_point(self.calibration_frequency,
                                                 mv_per_code)
            message = (f"幅值标定完成：{self.calibration_frequency / 1000:.3f} kHz，"
                       f"{mv_per_code:.9f} mV/code")
        self.calibration.save(CALIBRATION_PATH)
        self.calibration_mode = None
        self.calibration_frames.clear()
        self._refresh_calibration_view()
        self.status_label.setText(message)

    def _save_gain(self) -> None:
        self.calibration.analog_gain = self.gain_spin.value()
        self.calibration.save(CALIBRATION_PATH)
        self._refresh_calibration_view()
        self.status_label.setText("模拟前级增益已保存")

    def _refresh_calibration_view(self) -> None:
        state = "已完成标定" if self.calibration.calibrated else "未完成整机标定"
        self.calibration_state.setText(
            f"{state} | 零点 {self.calibration.zero_code:.3f} code | "
            f"模拟增益 {self.calibration.analog_gain:g} | "
            f"文件：{CALIBRATION_PATH}")
        self.calibration_state.setStyleSheet(
            "color:" + ("#22c55e" if self.calibration.calibrated else "#f59e0b"))
        self.calibration_table.setRowCount(len(self.calibration.points))
        for row, point in enumerate(self.calibration.points):
            values = [f"{point.frequency_hz / 1000:.3f}",
                      f"{point.mv_per_code:.9f}", f"{point.phase_deg:.3f}"]
            for column, value in enumerate(values):
                self.calibration_table.setItem(
                    row, column, QtWidgets.QTableWidgetItem(value))


def main() -> int:
    app = QtWidgets.QApplication(sys.argv)
    app.setApplicationName("G26A Measurement")
    app.setStyle("Fusion")
    window = MainWindow()
    window.show()
    return app.exec_()


if __name__ == "__main__":
    raise SystemExit(main())
