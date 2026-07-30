# G26A 树莓派测量上位机

本目录是与 FPGA UDP v1 协议配套的 PyQt5 上位机。固定参数为：

- FPGA：`192.168.0.2:8080`
- 树莓派：`192.168.0.3:8080`
- 采样率：8,192,000 Sa/s
- 每帧：16,384 点、32 包、每包 512 点
- FFT：16,384 点，频率间隔 500 Hz，只分析 10–500 kHz

程序仅把匹配同一 `request_id` 和 `frame_id` 的完整 32 包提交给算法。
乱序包会重排，重复包会忽略；缺包、迟到旧帧和错误请求号不会形成测量帧。

## 文件结构

- `protocol.py`：20/32/1048 字节协议、请求重试和完整帧组装
- `signal_analysis.py`：Hann FFT、峰值细化、联合正弦拟合、RMS/Vpp
- `calibration.py`：零点、频响幅值和相位修正的 JSON 模型
- `fpga_waveform_gui.py`：时域、频谱、标定三个 PyQt5 页面
- `diagnose_link.py`：不启动界面的单次查询和完整帧诊断
- `tests/`：不依赖 FPGA 硬件的协议和算法测试

## 安装

将整个 `Pi` 目录复制到：

```text
/home/asuna/Proj/2026_G/Pi
```

执行一次：

```bash
chmod +x /home/asuna/Proj/2026_G/Pi/install_pi.sh
/home/asuna/Proj/2026_G/Pi/install_pi.sh
```

安装脚本安装 `python3-pyqt5`、`python3-pyqtgraph`、`python3-numpy`，并建立
`fpga-link` NetworkManager 连接。该有线连接不设置默认路由，因此 Wi-Fi 仍可用于
联网或 VNC。需要登录桌面后自动启动时追加 `--autostart`。

手动启动：

```bash
/home/asuna/Proj/2026_G/Pi/run_fpga_viewer.sh
```

离线测试：

```bash
cd /home/asuna/Proj/2026_G
python3 -m unittest discover -s Pi/tests -v
```

硬件通信诊断（运行前关闭GUI，避免两个程序同时占用8080端口）：

```bash
pkill -f fpga_waveform_gui.py || true
cd /home/asuna/Proj/2026_G/Pi
python3 diagnose_link.py
```

## 测量与标定

每帧去直流并加 Hann 窗，最多选择三个可靠谱峰。频率先三点插值，再在 ±1 个
FFT 频点内细化，最终幅值和相位来自所有分量的联合最小二乘拟合。削顶、缺包、
无可靠信号或拟合残差过大时立即显示“测量无效”。

未标定时使用 ADC 2.25 Vpp 满量程、模拟增益 1 的换算，并显示“未完成整机标定”。
标定页支持：

1. 输入短路，采集 10 帧均值的中位数作为零点码；
2. 输入已知单频，填写频率和 Vpp/峰值，采集 10 帧拟合幅值的中位数；
3. 多个频率点之间线性插值，范围外采用端点钳位。

结果保存在 `calibration.json`。建议依次建立 10、50、100、200、300、400、
500 kHz 标定点，并用非标定点复核。
