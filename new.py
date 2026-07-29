# cat > ~/fpga_udp_query.py <<'PY'
#!/usr/bin/env python3

import socket
import sys


LOCAL_IP = "192.168.0.3"
FPGA_IP = "192.168.0.2"
UDP_PORT = 8080


def main() -> int:
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)

    try:
        # FPGA回复端口固定为8080
        sock.bind((LOCAL_IP, UDP_PORT))
        sock.settimeout(3.0)

        # 协议格式：
        # header      = 00
        # CMD_INQUIRY = 00 01 00 01
        # MAC字段     = 6字节，查询命令不检查该字段
        payload = bytes.fromhex(
            "00 "
            "00 01 00 01 "
            "00 00 00 00 00 00"
        )

        print("发送数据：", payload.hex(" "))
        sock.sendto(payload, (FPGA_IP, UDP_PORT))

        data, address = sock.recvfrom(2048)

        print("收到来源：", address)
        print("数据长度：", len(data))
        print("接收数据：", data.hex(" "))

        if len(data) != 27:
            print("收到UDP应答，但长度不是例程规定的27字节。")
            return 1

        header = data[0]
        command = int.from_bytes(data[1:5], "big")
        mac = ":".join(f"{x:02X}" for x in data[5:11])
        ip = ".".join(str(x) for x in data[11:15])
        data_signed = data[15]
        adc_bits = data[16]
        bytes_per_sample = data[17]
        channels = data[18]
        sample_rate = int.from_bytes(data[19:23], "big")
        sample_depth = int.from_bytes(data[23:27], "big")

        print()
        print(f"应答头        ：0x{header:02X}")
        print(f"应答命令      ：0x{command:08X}")
        print(f"FPGA MAC      ：{mac}")
        print(f"FPGA IP       ：{ip}")
        print(f"数据有符号    ：{data_signed}")
        print(f"ADC位数       ：{adc_bits}")
        print(f"每样点字节数  ：{bytes_per_sample}")
        print(f"通道数量      ：{channels}")
        print(f"采样率        ：{sample_rate}")
        print(f"最大采样深度  ：{sample_depth}")

        if (
            header == 0x01
            and command == 0x00010001
            and mac == "00:0A:35:01:FE:C0"
            and ip == "192.168.0.2"
        ):
            print("\nUDP双向通信测试通过")
            return 0

        print("\n收到回复，但部分字段不符合例程配置。")
        return 2

    except TimeoutError:
        print("等待FPGA UDP应答超时。")
        return 3

    except OSError as exc:
        print(f"网络错误：{exc}")
        return 4

    finally:
        sock.close()


if __name__ == "__main__":
    sys.exit(main())
PY