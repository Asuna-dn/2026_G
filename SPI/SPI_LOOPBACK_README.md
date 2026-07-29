# FPGA <-> Raspberry Pi SPI 回环测试

## 协议

- SPI mode 0：CPOL=0、CPHA=0、MSB first、8 bit/word。
- FPGA 片选使用低有效 `spi_cs_n`；一次测试应使用同一个 CS 保持整个数组传输。
- 一次 CS 事务的第 1 个字节返回 `0xA5`。
- 从第 2 个字节开始，返回前一个字节收到的 MOSI 数据。

例如树莓派发送：

```text
11 22 33 44
```

应收到：

```text
A5 11 22 33
```

## FPGA 工程

Vivado 顶层为 `spi_echo_top`，新增的通用模块是 `spi_slave_mode0.v`。现有 XDC 引脚保持不变：

| 信号 | FPGA 引脚 |
| --- | --- |
| SCLK | W14 |
| CS_N | V15 |
| MOSI | U14 |
| MISO | V12 |

树莓派与 FPGA 必须共地，信号均为 3.3 V 逻辑。不要把树莓派 SPI 直接接到 5 V 电平；MISO 在 CS_N 为高时为高阻态。

## 树莓派运行

启用 SPI 后安装依赖并运行：

```bash
sudo apt install python3-spidev
sudo python3 new.py --bus 0 --cs 0 --speed 500000
```

脚本默认使用 `/dev/spidev0.0`、Mode 0、500 kHz，也可以用 `--bus`、`--cs`、`--speed` 修改。

## 仿真

在工程根目录执行：

```text
iverilog -g2012 -o SPI/sim/spi_tb.vvp SPI/SPI.srcs/sources_1/new/spi_slave_mode0.v SPI/sim/spi_slave_mode0_tb.v
vvp SPI/sim/spi_tb.vvp
```

看到 `PASS: SPI mode-0 one-byte echo` 即表示 RTL 回环测试通过。

PDF 题目未规定 FPGA 与树莓派之间的 SPI 帧协议，因此本测试协议只用于链路自检；后续接入采样数据时，建议再定义固定帧头、长度、命令、序号和 CRC。
