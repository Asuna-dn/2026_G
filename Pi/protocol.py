#!/usr/bin/env python3
"""G26A UDP protocol and complete-frame receiver."""

from __future__ import annotations

import random
import socket
import struct
import time
from dataclasses import dataclass
from typing import Dict, Optional, Tuple

import numpy as np

MAGIC = b"G26A"
VERSION = 1
MSG_QUERY_REQ = 0x01
MSG_CAPTURE_REQ = 0x02
MSG_QUERY_RESP = 0x81
MSG_CAPTURE_RESP = 0x82
MSG_SAMPLE_DATA = 0x90

SAMPLE_RATE = 8_192_000
FRAME_SAMPLES = 16_384
SAMPLES_PER_PACKET = 512
PACKETS_PER_FRAME = 32
CONTROL_SIZE = 20
RESPONSE_SIZE = 32
DATA_HEADER_SIZE = 24
DATA_PAYLOAD_SIZE = 1048

CONTROL_STRUCT = struct.Struct("!4sBBHIII")
RESPONSE_STRUCT = struct.Struct("!4sBBHIIIBBBBII")
DATA_HEADER_STRUCT = struct.Struct("!4sBBHIIHHHH")

STATUS_TEXT = {
    0: "OK",
    1: "magic错误",
    2: "协议版本错误",
    3: "命令长度错误",
    4: "采样点数错误",
    5: "FPGA忙",
    6: "未知命令",
}


class ProtocolError(RuntimeError):
    pass


@dataclass(frozen=True)
class DeviceInfo:
    request_id: int
    sample_rate: int
    frame_samples: int
    bits: int
    signed: bool
    bytes_per_sample: int
    packets_per_frame: int
    adc_full_scale_uvpp: int


@dataclass(frozen=True)
class StatusResponse:
    message_type: int
    status: int
    request_id: int
    info: DeviceInfo


@dataclass(frozen=True)
class DataPacket:
    request_id: int
    frame_id: int
    packet_index: int
    packet_count: int
    sample_offset: int
    sample_count: int
    samples: np.ndarray


def build_command(message_type: int, request_id: int, argument: int = 0,
                  flags: int = 0) -> bytes:
    return CONTROL_STRUCT.pack(
        MAGIC, VERSION, message_type, flags & 0xFFFF,
        request_id & 0xFFFFFFFF, argument & 0xFFFFFFFF, 0,
    )


def parse_response(data: bytes) -> StatusResponse:
    if len(data) != RESPONSE_SIZE:
        raise ProtocolError(f"状态响应长度应为32字节，实际{len(data)}字节")
    (magic, version, msg_type, status, request_id, sample_rate,
     frame_samples, bits, signed_flag, bytes_per_sample,
     packets_per_frame, adc_fs_uvpp, _reserved) = RESPONSE_STRUCT.unpack(data)
    if magic != MAGIC or version != VERSION:
        raise ProtocolError(
            "状态响应magic或版本不匹配："
            f"magic={magic.hex(' ')}, version=0x{version:02X}, "
            f"raw={data.hex(' ')}")
    if msg_type not in (MSG_QUERY_RESP, MSG_CAPTURE_RESP):
        raise ProtocolError(f"未知状态响应类型0x{msg_type:02X}")
    info = DeviceInfo(
        request_id=request_id,
        sample_rate=sample_rate,
        frame_samples=frame_samples,
        bits=bits,
        signed=bool(signed_flag),
        bytes_per_sample=bytes_per_sample,
        packets_per_frame=packets_per_frame,
        adc_full_scale_uvpp=adc_fs_uvpp,
    )
    return StatusResponse(msg_type, status, request_id, info)


def parse_data_packet(data: bytes) -> DataPacket:
    if len(data) != DATA_PAYLOAD_SIZE:
        raise ProtocolError(f"数据包长度应为1048字节，实际{len(data)}字节")
    fields = DATA_HEADER_STRUCT.unpack_from(data)
    (magic, version, msg_type, _flags, request_id, frame_id,
     packet_index, packet_count, sample_offset, sample_count) = fields
    if magic != MAGIC or version != VERSION or msg_type != MSG_SAMPLE_DATA:
        raise ProtocolError("采样数据头magic、版本或类型错误")
    if packet_count != PACKETS_PER_FRAME or sample_count != SAMPLES_PER_PACKET:
        raise ProtocolError("采样数据包数量或点数错误")
    if packet_index >= packet_count:
        raise ProtocolError("packet_index越界")
    if sample_offset != packet_index * SAMPLES_PER_PACKET:
        raise ProtocolError("sample_offset与packet_index不一致")
    samples = np.frombuffer(data, dtype=">i2", offset=DATA_HEADER_SIZE,
                            count=sample_count).astype(np.int16, copy=True)
    return DataPacket(request_id, frame_id, packet_index, packet_count,
                      sample_offset, sample_count, samples)


class FrameAssembler:
    """Accepts only packets belonging to one request and one frame."""

    def __init__(self, request_id: int):
        self.request_id = request_id
        self.frame_id: Optional[int] = None
        self.packets: Dict[int, np.ndarray] = {}

    def add(self, packet: DataPacket) -> Optional[np.ndarray]:
        if packet.request_id != self.request_id:
            return None
        if self.frame_id is None:
            self.frame_id = packet.frame_id
        if packet.frame_id != self.frame_id:
            return None
        self.packets.setdefault(packet.packet_index, packet.samples)
        if len(self.packets) != PACKETS_PER_FRAME:
            return None
        if any(i not in self.packets for i in range(PACKETS_PER_FRAME)):
            return None
        frame = np.concatenate([self.packets[i] for i in range(PACKETS_PER_FRAME)])
        return frame if frame.size == FRAME_SAMPLES else None


class UdpFpgaClient:
    def __init__(self, local=("192.168.0.3", 8080),
                 remote=("192.168.0.2", 8080), timeout=0.250,
                 retries=3):
        self.local = local
        self.remote = remote
        self.timeout = timeout
        self.retries = retries
        self.sock: Optional[socket.socket] = None
        self._request_id = random.SystemRandom().randrange(1, 0xFFFFFFFF)
        self._last_request_time = 0.0

    def open(self) -> None:
        if self.sock is not None:
            return
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.bind(self.local)
        sock.settimeout(0.050)
        self.sock = sock

    def close(self) -> None:
        if self.sock is not None:
            self.sock.close()
            self.sock = None

    def _next_request_id(self) -> int:
        self._request_id = (self._request_id + 1) & 0xFFFFFFFF
        if self._request_id == 0:
            self._request_id = 1
        return self._request_id

    def _send(self, msg_type: int, argument=0) -> int:
        if self.sock is None:
            self.open()
        delay = 0.050 - (time.monotonic() - self._last_request_time)
        if delay > 0:
            time.sleep(delay)
        request_id = self._next_request_id()
        assert self.sock is not None
        self.sock.sendto(build_command(msg_type, request_id, argument), self.remote)
        self._last_request_time = time.monotonic()
        return request_id

    def _recv(self, deadline: float) -> Tuple[bytes, Tuple[str, int]]:
        assert self.sock is not None
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise socket.timeout
            self.sock.settimeout(min(0.050, remaining))
            try:
                data, source = self.sock.recvfrom(2048)
            except socket.timeout:
                continue
            if source == self.remote:
                return data, source

    def drain(self) -> None:
        if self.sock is None:
            return
        self.sock.setblocking(False)
        try:
            while True:
                self.sock.recvfrom(2048)
        except BlockingIOError:
            pass
        finally:
            self.sock.settimeout(0.050)

    def query(self) -> DeviceInfo:
        request_id = self._send(MSG_QUERY_REQ)
        deadline = time.monotonic() + self.timeout
        while True:
            data, _ = self._recv(deadline)
            if len(data) != RESPONSE_SIZE:
                continue
            response = parse_response(data)
            if response.request_id != request_id:
                continue
            if response.status:
                raise ProtocolError(STATUS_TEXT.get(response.status,
                                                     f"状态码{response.status}"))
            return response.info

    def capture_frame(self) -> Tuple[np.ndarray, int, int]:
        last_error = "未收到完整帧"
        for _attempt in range(self.retries):
            self.drain()
            request_id = self._send(MSG_CAPTURE_REQ, FRAME_SAMPLES)
            assembler = FrameAssembler(request_id)
            deadline = time.monotonic() + self.timeout
            status_ok = False
            try:
                while True:
                    data, _ = self._recv(deadline)
                    if len(data) == RESPONSE_SIZE:
                        response = parse_response(data)
                        if response.request_id != request_id:
                            continue
                        if response.status:
                            last_error = STATUS_TEXT.get(response.status,
                                                         f"状态码{response.status}")
                            break
                        status_ok = True
                    elif len(data) == DATA_PAYLOAD_SIZE:
                        try:
                            frame = assembler.add(parse_data_packet(data))
                        except ProtocolError as exc:
                            last_error = str(exc)
                            continue
                        if frame is not None:
                            return frame, int(assembler.frame_id), request_id
            except socket.timeout:
                count = len(assembler.packets)
                last_error = f"接收超时，仅收到{count}/{PACKETS_PER_FRAME}包"
            if not status_ok and last_error == "未收到完整帧":
                last_error = "未收到采集状态响应"
        raise ProtocolError(f"重试{self.retries}次后失败：{last_error}")
