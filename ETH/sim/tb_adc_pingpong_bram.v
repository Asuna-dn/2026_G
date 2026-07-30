`timescale 1ns/1ps

module tb_adc_pingpong_bram;
    reg adc_clk = 1'b0;
    reg net_clk = 1'b0;
    reg rst_n = 1'b0;
    reg [15:0] sample_data = 16'h0001;
    reg sample_valid = 1'b1;
    reg capture_req = 1'b0;
    reg [31:0] capture_length = 32'd512;
    reg read_req = 1'b0;
    reg fifo_rd_en = 1'b0;
    wire capture_ack;
    wire capture_busy;
    wire read_req_ack;
    wire [15:0] fifo_data;
    wire [11:0] fifo_data_count;

    always #3.846153846 adc_clk = ~adc_clk; // 130 MHz processing clock
    always #4 net_clk = ~net_clk;           // 125 MHz

    adc_pingpong_bram #(.BANK_DEPTH(16384)) dut (
        .adc_clk(adc_clk), .net_clk(net_clk), .rst_n(rst_n),
        .sample_data(sample_data), .sample_valid(sample_valid),
        .capture_req(capture_req),
        .capture_length(capture_length), .capture_ack(capture_ack),
        .capture_busy(capture_busy), .read_req(read_req),
        .read_req_ack(read_req_ack), .fifo_rd_en(fifo_rd_en),
        .fifo_data(fifo_data), .fifo_data_count(fifo_data_count)
    );

    task request_frame;
        begin
            @(negedge net_clk); capture_req = 1'b1;
            wait (capture_ack);
            // The controller deasserts its request only after the ack passes
            // through a short pipeline. Busy must not reassert in that gap.
            repeat (4) @(posedge net_clk);
            if (capture_busy !== 1'b0)
                $fatal(1, "busy reasserted while completed request stayed high");
            @(negedge net_clk); capture_req = 1'b0;
            if (capture_busy !== 1'b0) $fatal(1, "busy did not clear on ack");
            if (fifo_data_count !== 12'd512) $fatal(1, "wrong completed word count");
            // Let the request deassertion cross into the ADC domain before a
            // later frame raises a new edge.
            repeat (4) @(posedge adc_clk);
        end
    endtask

    task read_first_word;
        input [15:0] expected;
        begin
            @(negedge net_clk); read_req = 1'b1;
            wait (read_req_ack);
            @(negedge net_clk); read_req = 1'b0;
            fifo_rd_en = 1'b1;
            @(posedge net_clk); #1;
            fifo_rd_en = 1'b0;
            if (fifo_data !== expected)
                $fatal(1, "filtered sample/order mismatch: %h", fifo_data);
        end
    endtask

    initial begin
        // Hold reset long enough to clock both asynchronous domains.
        repeat (3) @(posedge adc_clk);
        rst_n = 1'b1;

        request_frame();
        read_first_word(16'h0001);

        // A second completed frame must use the other physical bank.
        sample_data = 16'h0002;
        request_frame();
        if (dut.completed_bank_adc !== 1'b1) $fatal(1, "bank did not toggle");
        read_first_word(16'h0002);

        $display("TB_ADC_PINGPONG_BRAM_PASS");
        $finish;
    end

    initial begin
        #300000;
        $fatal(1, "timeout req=%b ff=%b%b d=%b active=%b index=%0d words=%0d toggle=%b net_toggle=%b%b",
               capture_req, dut.capture_req_adc_ff2, dut.capture_req_adc_ff1,
               dut.capture_req_adc_d, dut.capture_active_adc,
               dut.write_index_adc, dut.capture_words_adc,
               dut.completed_toggle_adc, dut.completed_toggle_net_ff2,
               dut.completed_toggle_net_d);
    end
endmodule

// Minimal simulation model for the XPM simple dual-port RAM used by the DUT.
module xpm_memory_sdpram #(
    parameter ADDR_WIDTH_A=15, ADDR_WIDTH_B=15, MEMORY_SIZE=524288,
    parameter BYTE_WRITE_WIDTH_A=16, WRITE_DATA_WIDTH_A=16,
    parameter READ_DATA_WIDTH_B=16, READ_LATENCY_B=1,
    parameter AUTO_SLEEP_TIME=0, MESSAGE_CONTROL=0,
    parameter CLOCKING_MODE="independent_clock", ECC_MODE="no_ecc",
    parameter MEMORY_INIT_FILE="none", MEMORY_INIT_PARAM="0",
    parameter MEMORY_OPTIMIZATION="true", MEMORY_PRIMITIVE="block",
    parameter READ_RESET_VALUE_B="0", RST_MODE_A="SYNC", RST_MODE_B="SYNC",
    parameter USE_EMBEDDED_CONSTRAINT=0, USE_MEM_INIT=0,
    parameter WAKEUP_TIME="disable_sleep", WRITE_MODE_B="read_first"
) (
    input [ADDR_WIDTH_A-1:0] addra,
    input [ADDR_WIDTH_B-1:0] addrb,
    input clka, clkb,
    input [WRITE_DATA_WIDTH_A-1:0] dina,
    output reg [READ_DATA_WIDTH_B-1:0] doutb,
    input ena, enb, wea, regceb, rstb, sleep,
    input injectdbiterra, injectsbiterra
);
    reg [15:0] mem [0:32767];
    always @(posedge clka)
        if (ena && wea) mem[addra] <= dina;
    always @(posedge clkb)
        if (rstb) doutb <= 16'd0;
        else if (enb && regceb) doutb <= mem[addrb];
endmodule
