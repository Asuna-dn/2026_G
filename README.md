# 2026 G题 FPGA 与树莓派工程

本分支只保留当前联调使用的两个工程：

- `ETH/`：Artix-7 `xc7a35tfgg484-2` Vivado 2022.2 工程
- `Pi/`：树莓派 PyQt5 上位机、UDP 通信、FFT、拟合和标定程序

## FPGA 工程

使用 Vivado 2022.2 打开 `ETH/ETH.xpr`。顶层模块为
`ethernet_test_top`，约束文件为 `ethernet_test.xdc` 和 `adc_cdc.xdc`。

工程依赖两个 Clocking Wizard IP：

- `clk_200M.xci`：以太网逻辑时钟
- `clk_adc_100M.xci`：ADC 8.192 MHz 时钟；模块名沿用旧名称

XCI 是 IP 的配置源。若 Vivado 提示输出产品缺失或过期，在 Sources 的
IP Sources 中分别对两个 IP 执行 **Generate Output Products**，然后再由用户
手动运行综合、实现和生成 bitstream。本次清理没有运行这些步骤。

`ETH/sim/` 保存独立行为仿真 testbench，不加入正式综合源。

## 树莓派工程

将整个 `Pi/` 复制到：

```text
/home/asuna/Proj/2026_G/Pi
```

详细安装、网络配置、诊断和测试命令见 `Pi/README.md`。

## 固定接口参数

- FPGA：`192.168.0.2:8080`
- 树莓派：`192.168.0.3:8080`
- 采样率：8,192,000 Sa/s
- 每帧：16,384 点，32 包，每包 512 点
- 数据：16 位有符号大端序
- FFT 分辨率：500 Hz

## 不应上传的内容

Vivado 的 `.Xil`、`*.runs`、`*.cache`、`*.gen`、硬件管理目录、日志、DCP、
bitstream，以及 Python 的 `__pycache__` 均由 `.gitignore` 排除，可在本地重新生成。
