# 130 MSPS FIR低通与16倍抽取系数

`design_fir_decimator_130m.m` 默认生成适用于以下链路的系数：

```text
130 MHz ADC → 500 kHz通带/1 MHz阻带FIR → 16倍抽取 → 8.125 MSPS
```

默认指标：

- 输入采样率：130 MHz
- 通带边缘：500 kHz
- 阻带边缘：1 MHz
- 通带纹波：不超过0.05 dB
- 阻带衰减：不低于70 dB
- 抽取率：16
- 系数：18位有符号Q1.17
- 输出采样率：8.125 MHz
- 16384点FFT频率间隔：约495.9106445 Hz

## MATLAB运行方法

需要 Signal Processing Toolbox。在MATLAB中进入本目录并执行：

```matlab
design_fir_decimator_130m
```

脚本会自动增加偶数阶数，直到量化后的18位系数也满足纹波和阻带指标。
输出写入 `generated/`：

- `fir_130m_decim16_q18.coe`：Vivado FIR Compiler系数
- `*_coefficients.csv`：整数及Q1.17系数对照
- `*_report.txt`：阶数、实测纹波、阻带衰减、群延迟
- `*_response.png`：量化后频率响应
- `*_workspace.mat`：MATLAB复核数据

如果把阻带指标提高到80 dB，18位系数量化噪声可能使设计无法通过。此时优先提高
系数位宽，或者使用级联/多级抽取，不要忽略脚本的量化后验收错误。

## Vivado FIR Compiler建议配置

在Vivado 2022.2中手动创建FIR Compiler IP，按实际GUI字段配置：

- Filter Type：Decimation
- Decimation Rate：16
- Input Sampling Frequency：130 MHz
- Clock Frequency：130 MHz或更高的实际处理时钟
- Coefficient Source：COE File
- Coefficient Width：18位、有符号
- Input Data：16位、有符号
- 使用对称系数优化；选择支持连续每拍输入的结构
- 输出采用舍入和饱和，避免直接截断造成直流增益误差或溢出折返

COE中的整数表示Q1.17系数，整数系数之和严格为 `2^17`。如果IP输出全精度整数，
其结果相当于放大了 `2^17`，需要在IP输出配置或外部RTL中舍入后算术右移17位，
再饱和到16位。

不要运行综合前就假定资源足够。生成IP输出产品后，先检查FIR Compiler报告的DSP、
延迟、输入吞吐率和输出位宽，再由用户确认后运行综合。

## 数据接口建议

FIR与抽取逻辑保持在130 MHz时钟域，不要另外生成8.125 MHz逻辑时钟。ADC每个有效
采样送入FIR；只在FIR的输出 `valid` 有效时将一个抽取结果写入采样BRAM。16384个
有效输出组成一帧，之后的双BRAM和UDP逻辑可以继续使用现有结构。

FIR应连续运行，采集请求只决定何时开始保存已经稳定的输出。不要在每帧开始时复位
FIR，否则帧头会包含长度约为滤波器群延迟的启动瞬态。
