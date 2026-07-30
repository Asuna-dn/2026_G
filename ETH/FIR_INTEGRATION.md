# 130 MSPS FIR 抽取集成说明

## 已实现的数据链路

```text
LTC2208 offset-binary @ 130 MSPS
  -> 上升沿 IOB 输入寄存器
  -> 转换为 16 位有符号补码
  -> 500 kHz 通带、1 MHz 阻带 FIR
  -> 16 倍抽取
  -> Q1.17 对称舍入及 16 位饱和
  -> sample_valid @ 8.125 MSPS
  -> 16384 点双 bank BRAM
  -> UDP
```

FIR 始终连续运行，采集请求只控制何时开始把稳定的抽取输出写入
BRAM。FIR 不在帧开始时复位，因此帧头不包含滤波器启动瞬态。

## FIR Compiler 7.2 配置

- 输入时钟及输入速率：130 MHz、每拍 1 点
- Filter Type：Decimation
- Decimation Rate：16
- 输出采样率：8.125 MHz
- 系数：1147 taps、18 位 signed、Q1.17、对称结构
- 通带边缘：500 kHz
- 阻带边缘：1 MHz
- 量化后通带纹波：0.005633 dB
- 量化后阻带衰减：70.373 dB
- 输出：34 位全精度；外部 RTL 舍入并饱和到 signed 16 位
- 结构：Systolic Multiply Accumulate，Optimization Goal = Area
- 输入 FIFO：关闭；ADC 连续流不允许反压
- IP 生成参数：`C_NUM_MADDS=36`、`C_LATENCY=43`

系数整数和严格为 `2^17`，所以直流增益为 1。`fir_q17_to_int16.v`
按绝对值加 `2^16` 后右移 17 位，实现正负对称的四舍五入；溢出时
钳位而不是回绕。

## 可重复生成和核验

关闭 Vivado GUI 后，在 Vivado 2022.2 Tcl Shell 中执行：

```tcl
cd Q:/working/2.0_FPGA_Project/5.final/2026_G/ETH
source configure_fir_decimator.tcl
source verify_fir_integration.tcl
```

第一个脚本重配 `clk_adc_100M` 为 130 MHz，创建或更新
`fir_decim_16` 并生成 IP 输出产品；第二个脚本只检查工程、IP 参数和
HDL 语法，不运行综合。

## 手动综合与实现检查

当前代码没有由自动脚本启动 `synth_1`、`impl_1` 或 bitstream。请在
Vivado GUI 中确认 Sources 无缺失后，手动 Reset/Run Synthesis，再运行
Implementation。重点检查：

1. `report_utilization` 中 DSP48E1 总量不超过 xc7a35t 的 90 个；IP 参数
   预计使用 36 个乘加单元，但最终以综合报告为准。
2. 130 MHz ADC/FIR 时钟域 WNS 不小于 0；尤其检查 ADC 输入端到 IOB
   寄存器以及 FIR 内部路径。
3. `report_clocks` 中 ADC 生成时钟为 130.000 MHz。
4. `report_timing_summary` 中不存在未约束的 ADC 数据路径；当前外部输入
   延迟预算为 0.5--6.0 ns，需结合 PCB 实测时延复核。
5. FIR 的 `s_axis_data_tready` 不应在正常运行时拉低；RTL 内有 sticky
   `input_not_ready` 标志供后续加入 ILA 调试。

## 资源或时序不满足时的优化顺序

1. 先把阻带衰减从 70 dB 放宽到 60 dB 并重新生成系数，通常可明显减少
   taps 和 DSP；是否满足 5 mV 误差仍需按题目允许的最大干扰幅度验算。
2. 若 DSP 仍不足，改成多级抽取，例如 2×2×2×2，并让前三级采用半带
   FIR；这比单级 1147 taps 的多相结构更省乘法器，但 RTL/IP 数量增加。
3. 若仅 130 MHz 时序失败，保持系数不变，把 FIR Optimization Goal 改为
   Speed；它可能增加寄存器或 DSP，因此应在资源有余量时使用。
4. 保持 18 位系数以匹配 DSP48 输入宽度，不要在没有量化验证的情况下
   提高位宽。若降低位宽，也必须重新运行 MATLAB 的量化后响应验收。

## 树莓派兼容性提醒

FPGA 查询响应现已报告 `8,125,000 Sa/s`，16384 点 FFT 间隔为
`495.910644531 Hz`。当前 `Pi/protocol.py` 和 `Pi/calibration.json` 仍为
8.192 MSPS，上位机会因元数据不一致显示网络异常，FFT 频率轴也会偏差。
待 FPGA 手动综合、实现和资源确认后，需要同步修改 Pi 采样率并重新运行
算法测试；现有整机幅频标定建议在新链路上重做。
