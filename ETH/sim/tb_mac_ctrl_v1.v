`timescale 1ns/1ps

module tb_mac_ctrl_v1;
    reg clk = 1'b0;
    always #4 clk = ~clk;
    reg rst_n = 1'b0;

    wire [15:0] udp_send_data_length;
    wire [31:0] destination_ip_addr;
    reg [15:0] fifo_data = 16'h8001;
    reg [10:0] fifo_data_count = 11'd1024;
    wire fifo_rd_en;
    reg udp_rd_en = 1'b0;
    reg [7:0] reply_data = 8'h55;
    wire cmd_reply_ack;
    reg cmd_reply_req = 1'b0;
    reg ad_data_req = 1'b0;
    wire ad_data_ack;
    wire ad_sample_req;
    reg ad_sample_ack = 1'b0;
    reg mac_send_end = 1'b0;
    wire udp_tx_req;
    wire arp_request_req;
    wire [7:0] udp_data;
    reg read_req_ack = 1'b0;
    wire read_req;
    wire [15:0] identify_code;
    wire [31:0] sample_len;
    integer i;
    integer read_pulses;

    mac_ctrl_v1 #(.STARTUP_CYCLES(0), .PACKET_GAP_CYCLES(0)) dut (
        .clk(clk), .rst_n(rst_n),
        .udp_send_data_length(udp_send_data_length),
        .ip_rec_source_ip_addr(32'hc0a80003),
        .destination_ip_addr(destination_ip_addr),
        .fifo_data(fifo_data), .fifo_data_count(fifo_data_count),
        .fifo_rd_en(fifo_rd_en), .udp_rd_en(udp_rd_en),
        .sample_num(32'd16384),
        .capture_request_id(32'h12345678), .sample_len(sample_len),
        .reply_data(reply_data), .cmd_reply_ack(cmd_reply_ack),
        .cmd_reply_req(cmd_reply_req), .cmd_send_len(16'd32),
        .ad_data_ack(ad_data_ack), .ad_data_req(ad_data_req),
        .ad_sample_req(ad_sample_req), .ad_sample_ack(ad_sample_ack),
        .mac_send_end(mac_send_end), .mac_not_exist(1'b0),
        .arp_found(1'b1), .udp_tx_req(udp_tx_req),
        .arp_request_req(arp_request_req), .udp_data(udp_data),
        .read_req_ack(read_req_ack), .read_req(read_req),
        .identify_code(identify_code)
    );

    initial begin
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (4) @(posedge clk);

        @(negedge clk); ad_data_req = 1'b1;
        wait (ad_sample_req);
        if (!read_req || sample_len != 32'd16384)
            $fatal(1, "capture/read request not generated");

        @(negedge clk); ad_sample_ack = 1'b1; read_req_ack = 1'b1;
        @(negedge clk); ad_sample_ack = 1'b0; read_req_ack = 1'b0;

        wait (udp_tx_req && udp_send_data_length == 16'd1048);
        @(negedge clk); ad_data_req = 1'b0;
        repeat (2) @(posedge clk);
        if (dut.active_request_id !== 32'h12345678)
            $fatal(1, "active request id not latched");

        // Model the UDP block prefetching all 1048 application bytes.
        read_pulses = 0;
        udp_rd_en = 1'b1;
        for (i = 0; i < 1048; i = i + 1) begin
            @(negedge clk);
            if (fifo_rd_en) read_pulses = read_pulses + 1;
            if (i == 0  && dut.udp_fifo_data_tmp !== 8'h47) $fatal(1, "bad magic byte 0");
            if (i == 4  && dut.udp_fifo_data_tmp !== 8'h01) $fatal(1, "bad version");
            if (i == 5  && dut.udp_fifo_data_tmp !== 8'h90) $fatal(1, "bad data type");
            if (i == 8  && dut.udp_fifo_data_tmp !== 8'h12) $fatal(1, "bad request id");
            if (i == 18 && dut.udp_fifo_data_tmp !== 8'h00) $fatal(1, "bad packet count msb");
            if (i == 19 && dut.udp_fifo_data_tmp !== 8'h20) $fatal(1, "bad packet count lsb");
            if (i == 22 && dut.udp_fifo_data_tmp !== 8'h02) $fatal(1, "bad sample count msb");
            if (i == 23 && dut.udp_fifo_data_tmp !== 8'h00) $fatal(1, "bad sample count lsb");
            if (i == 24 && dut.udp_fifo_data_tmp !== 8'h80) $fatal(1, "first sample msb is not network order");
            if (i == 25 && dut.udp_fifo_data_tmp !== 8'h01) $fatal(1, "first sample lsb is not network order");
            if (i == 1046 && dut.udp_fifo_data_tmp !== 8'h80) $fatal(1, "last sample msb missing");
            if (i == 1047 && dut.udp_fifo_data_tmp !== 8'h01) $fatal(1, "last sample lsb missing");
        end
        @(negedge clk); udp_rd_en = 1'b0;
        if (read_pulses != 512)
            $fatal(1, "expected 512 BRAM reads, got %0d", read_pulses);
        if (ad_data_ack)
            $fatal(1, "application request released before final packet");

        // Model completion of packet 32 and verify that only then is the
        // application request acknowledged/released.
        dut.send_cnt = 32'd31744;
        @(negedge clk); mac_send_end = 1'b1;
        @(negedge clk);
        if (!ad_data_ack)
            $fatal(1, "application request not released on final packet");
        mac_send_end = 1'b0;

        $display("TB_MAC_CTRL_V1_PASS");
        $finish;
    end
endmodule
