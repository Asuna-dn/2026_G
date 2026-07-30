import struct
import sys
import unittest
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from protocol import (DATA_HEADER_STRUCT, DATA_PAYLOAD_SIZE, FRAME_SAMPLES,
                      FrameAssembler, MAGIC, MSG_CAPTURE_REQ, MSG_SAMPLE_DATA,
                      PACKETS_PER_FRAME, SAMPLE_RATE, SAMPLES_PER_PACKET,
                      VERSION, build_command, parse_data_packet, parse_response)


def make_packet(request_id, frame_id, packet_index, value=None):
    if value is None:
        value = packet_index
    header = DATA_HEADER_STRUCT.pack(
        MAGIC, VERSION, MSG_SAMPLE_DATA, 0, request_id, frame_id,
        packet_index, PACKETS_PER_FRAME,
        packet_index * SAMPLES_PER_PACKET, SAMPLES_PER_PACKET)
    samples = np.full(SAMPLES_PER_PACKET, value, dtype=">i2").tobytes()
    return header + samples


class ProtocolTests(unittest.TestCase):
    def test_command_is_network_order_and_20_bytes(self):
        command = build_command(MSG_CAPTURE_REQ, 0x12345678, FRAME_SAMPLES)
        self.assertEqual(len(command), 20)
        self.assertEqual(command[:6], b"G26A\x01\x02")
        self.assertEqual(command[8:12], b"\x12\x34\x56\x78")
        self.assertEqual(command[12:16], b"\x00\x00\x40\x00")

    def test_response_metadata(self):
        response = struct.pack(
            "!4sBBHIIIBBBBII", MAGIC, VERSION, 0x81, 0,
            7, SAMPLE_RATE, FRAME_SAMPLES, 16, 1, 2,
            PACKETS_PER_FRAME, 2_250_000, 0)
        parsed = parse_response(response)
        self.assertEqual(parsed.request_id, 7)
        self.assertEqual(parsed.info.sample_rate, SAMPLE_RATE)
        self.assertTrue(parsed.info.signed)

    def test_reorder_duplicate_and_old_frame_filtering(self):
        request_id = 100
        assembler = FrameAssembler(request_id)
        self.assertIsNone(assembler.add(parse_data_packet(
            make_packet(request_id - 1, 9, 0))))
        order = list(range(PACKETS_PER_FRAME))[::-1]
        order.insert(5, order[5])
        frame = None
        for position, packet_index in enumerate(order):
            if position == 1:
                self.assertIsNone(assembler.add(parse_data_packet(
                    make_packet(request_id, 11, 7))))
            candidate = assembler.add(parse_data_packet(
                make_packet(request_id, 10, packet_index)))
            if candidate is not None:
                frame = candidate
        self.assertIsNotNone(frame)
        self.assertEqual(frame.size, FRAME_SAMPLES)
        for packet_index in range(PACKETS_PER_FRAME):
            start = packet_index * SAMPLES_PER_PACKET
            self.assertEqual(int(frame[start]), packet_index)

    def test_missing_packet_never_completes(self):
        assembler = FrameAssembler(11)
        result = None
        for packet_index in range(PACKETS_PER_FRAME - 1):
            result = assembler.add(parse_data_packet(
                make_packet(11, 3, packet_index)))
        self.assertIsNone(result)

    def test_data_packet_is_big_endian_signed(self):
        raw = make_packet(1, 2, 0, -1234)
        self.assertEqual(len(raw), DATA_PAYLOAD_SIZE)
        packet = parse_data_packet(raw)
        self.assertEqual(int(packet.samples[0]), -1234)


if __name__ == "__main__":
    unittest.main()
