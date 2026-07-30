`timescale 1ns/1ps

module tb_eth_cmd_v1;
    reg clk = 1'b0;
    always #4 clk = ~clk;

    reg rst_n = 1'b0;
    reg udp_rec_data_valid = 1'b0;
    wire [10:0] udp_rec_ram_read_addr;
    reg [15:0] udp_rec_data_length = 16'd28;
    reg udp_rd_en = 1'b0;
    wire [7:0] reply_data;
    reg capture_busy = 1'b0;
    reg cmd_reply_ack = 1'b0;
    reg ad_data_ack = 1'b0;

    wire [31:0] ch_sel;
    wire [31:0] sample_num;
    wire [31:0] capture_request_id;
    wire [7:0] header;
    wire cmd_reply_req;
    wire [15:0] cmd_send_len;
    wire ad_data_req;

    reg [7:0] mem [0:31];
    reg [10:0] mem_read_addr;
    wire [7:0] mem_q = mem[mem_read_addr];
    integer i;

    always @(posedge clk)
        mem_read_addr <= udp_rec_ram_read_addr;

    eth_cmd dut (
        .clk(clk), .rst_n(rst_n),
        .udp_rec_data_valid(udp_rec_data_valid),
        .udp_rec_ram_rdata(mem_q),
        .udp_rec_ram_read_addr(udp_rec_ram_read_addr),
        .udp_rec_data_length(udp_rec_data_length),
        .udp_rd_en(udp_rd_en), .reply_data(reply_data),
        .local_ip_addr(32'hc0a80002),
        .local_mac_addr(48'h000a3501fec0),
        .capture_busy(capture_busy),
        .ch_sel(ch_sel), .sample_num(sample_num),
        .capture_request_id(capture_request_id), .header(header),
        .cmd_reply_ack(cmd_reply_ack), .cmd_reply_req(cmd_reply_req),
        .cmd_send_len(cmd_send_len),
        .ad_data_ack(ad_data_ack), .ad_data_req(ad_data_req)
    );

    task load_request;
        input [7:0] version;
        input [7:0] msg_type;
        input [31:0] req_id;
        input [31:0] arg0;
        begin
            for (i = 0; i < 32; i = i + 1) mem[i] = 8'd0;
            mem[0]  = 8'h47; mem[1]  = 8'h32;
            mem[2]  = 8'h36; mem[3]  = 8'h41;
            mem[4]  = version; mem[5] = msg_type;
            mem[6]  = 8'h00; mem[7] = 8'h00;
            mem[8]  = req_id[31:24]; mem[9]  = req_id[23:16];
            mem[10] = req_id[15:8];  mem[11] = req_id[7:0];
            mem[12] = arg0[31:24]; mem[13] = arg0[23:16];
            mem[14] = arg0[15:8];  mem[15] = arg0[7:0];
        end
    endtask

    task pulse_valid;
        begin
            @(negedge clk); udp_rec_data_valid = 1'b1;
            @(negedge clk); udp_rec_data_valid = 1'b0;
        end
    endtask

    task wait_reply;
        integer timeout;
        begin
            timeout = 0;
            while (!cmd_reply_req && timeout < 100) begin
                @(posedge clk); timeout = timeout + 1;
            end
            if (!cmd_reply_req) $fatal(1, "command reply timeout");
        end
    endtask

    task ack_reply;
        begin
            @(negedge clk); cmd_reply_ack = 1'b1;
            @(negedge clk); cmd_reply_ack = 1'b0;
            repeat (3) @(posedge clk);
        end
    endtask

    initial begin
        mem_read_addr = 0;
        for (i = 0; i < 32; i = i + 1) mem[i] = 0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (3) @(posedge clk);

        load_request(8'h01, 8'h01, 32'h01020304, 32'd0);
        pulse_valid();
        wait_reply();
        if (dut.reply_type !== 8'h81 || dut.reply_status !== 16'd0)
            $fatal(1, "query response fields incorrect");
        if (dut.reply_request_id !== 32'h01020304)
            $fatal(1, "query request id incorrect: %h", dut.reply_request_id);
        if (cmd_send_len !== 16'd32 || ad_data_req)
            $fatal(1, "query public outputs incorrect");
        ack_reply();

        load_request(8'h01, 8'h02, 32'h12345678, 32'd16384);
        pulse_valid();
        wait_reply();
        if (dut.reply_status !== 16'd0 || !ad_data_req)
            $fatal(1, "valid capture was not accepted");
        if (capture_request_id !== 32'h12345678 || sample_num !== 32'd16384)
            $fatal(1, "capture metadata incorrect");
        ack_reply();
        @(negedge clk); ad_data_ack = 1'b1;
        @(negedge clk); ad_data_ack = 1'b0;
        repeat (3) @(posedge clk);

        load_request(8'h01, 8'h02, 32'h22222222, 32'd8192);
        pulse_valid();
        wait_reply();
        if (dut.reply_status !== 16'd4 || ad_data_req)
            $fatal(1, "bad sample count was not rejected");
        ack_reply();

        capture_busy = 1'b1;
        load_request(8'h01, 8'h02, 32'h33333333, 32'd16384);
        pulse_valid();
        wait_reply();
        if (dut.reply_status !== 16'd5 || ad_data_req)
            $fatal(1, "busy capture was not rejected");
        ack_reply();
        capture_busy = 1'b0;

        load_request(8'h02, 8'h01, 32'h44444444, 32'd0);
        pulse_valid();
        wait_reply();
        if (dut.reply_status !== 16'd2)
            $fatal(1, "bad protocol version was not rejected");
        ack_reply();

        load_request(8'h01, 8'h01, 32'h55555555, 32'd0);
        mem[0] = 8'h00;
        pulse_valid();
        wait_reply();
        if (dut.reply_status !== 16'd1)
            $fatal(1, "bad magic was not rejected");
        ack_reply();

        udp_rec_data_length = 16'd27;
        load_request(8'h01, 8'h01, 32'h66666666, 32'd0);
        pulse_valid();
        wait_reply();
        if (dut.reply_status !== 16'd3)
            $fatal(1, "bad UDP length was not rejected");
        ack_reply();
        udp_rec_data_length = 16'd28;

        load_request(8'h01, 8'h7f, 32'h77777777, 32'd0);
        pulse_valid();
        wait_reply();
        if (dut.reply_status !== 16'd6)
            $fatal(1, "unknown message type was not rejected");

        $display("TB_ETH_CMD_V1_PASS");
        $finish;
    end
endmodule
