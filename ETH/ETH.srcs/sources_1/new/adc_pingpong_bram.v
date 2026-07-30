`timescale 1ns / 1ps

// Two-bank ADC capture memory.
// Port A captures ADC samples in the 8.192 MHz ADC clock domain. Port B is read
// by the Ethernet transmitter. A toggle synchronizer publishes each completed
// bank atomically, so the reader never sees a bank that is still being written.
module adc_pingpong_bram #(
    parameter integer BANK_DEPTH = 16384,
    // Most parallel ADCs encode bipolar input as offset binary. Set to zero
    // only when the ADC already outputs 16-bit two's-complement samples.
    parameter integer ADC_OFFSET_BINARY = 1
) (
    input  wire        adc_clk,
    input  wire        net_clk,
    input  wire        rst_n,
    input  wire [15:0] adc_data,

    input  wire        capture_req,
    input  wire [31:0] capture_length,
    output reg         capture_ack,
    output reg         capture_busy,

    input  wire        read_req,
    output reg         read_req_ack,
    input  wire        fifo_rd_en,
    output wire [15:0] fifo_data,
    output wire [11:0] fifo_data_count
);
    localparam integer BANK_ADDR_WIDTH = 14;
    localparam integer MEMORY_WORDS = 2 * BANK_DEPTH;

    // Request and length are held stable by mac_ctrl until capture_ack.
    (* ASYNC_REG = "TRUE" *) reg capture_req_adc_ff1;
    (* ASYNC_REG = "TRUE" *) reg capture_req_adc_ff2;
    reg capture_req_adc_d;
    reg [31:0] capture_length_adc_ff1;
    reg [31:0] capture_length_adc_ff2;

    reg                    write_bank_adc;
    reg [BANK_ADDR_WIDTH-1:0] write_index_adc;
    reg [BANK_ADDR_WIDTH:0] capture_words_adc;
    reg                    capture_active_adc;
    reg                    completed_bank_adc;
    reg [BANK_ADDR_WIDTH:0] completed_words_adc;
    reg                    completed_toggle_adc;

    wire capture_start_adc = capture_req_adc_ff2 & ~capture_req_adc_d;
    wire [BANK_ADDR_WIDTH:0] requested_words_adc =
        (capture_length_adc_ff2 < 32'd512) ? 15'd512 :
        (capture_length_adc_ff2 > BANK_DEPTH) ? BANK_DEPTH :
        capture_length_adc_ff2[BANK_ADDR_WIDTH:0];

    // The LTC2208 CMOS outputs change 1.3 ns to 4.0 ns after the encode edge.
    // Capture on the falling edge, near the center of the 8.192 MHz data eye,
    // then write the stable register into BRAM on the following rising edge.
    wire [15:0] adc_signed_data = ADC_OFFSET_BINARY ?
        {~adc_data[15], adc_data[14:0]} : adc_data;
    (* IOB = "TRUE" *) reg [15:0] adc_data_q;
    always @(negedge adc_clk) begin
        adc_data_q <= adc_signed_data;
    end

    always @(posedge adc_clk) begin
        if (!rst_n) begin
            capture_req_adc_ff1  <= 1'b0;
            capture_req_adc_ff2  <= 1'b0;
            capture_req_adc_d    <= 1'b0;
            capture_length_adc_ff1 <= 32'd0;
            capture_length_adc_ff2 <= 32'd0;
        end else begin
            capture_req_adc_ff1  <= capture_req;
            capture_req_adc_ff2  <= capture_req_adc_ff1;
            capture_req_adc_d    <= capture_req_adc_ff2;
            capture_length_adc_ff1 <= capture_length;
            capture_length_adc_ff2 <= capture_length_adc_ff1;
        end
    end

    wire [BANK_ADDR_WIDTH:0] write_address = {write_bank_adc, write_index_adc};
    wire write_enable = capture_active_adc;

    // Keep registers that directly drive BRAM address/control pins on a
    // synchronous reset. This avoids RAMB async-control DRC warnings.
    always @(posedge adc_clk) begin
        if (!rst_n) begin
            write_bank_adc      <= 1'b0;
            write_index_adc     <= {BANK_ADDR_WIDTH{1'b0}};
            capture_words_adc   <= 15'd512;
            capture_active_adc  <= 1'b0;
            completed_bank_adc  <= 1'b0;
            completed_words_adc <= 15'd0;
            completed_toggle_adc <= 1'b0;
        end else begin
            if (capture_start_adc && !capture_active_adc) begin
                write_index_adc    <= {BANK_ADDR_WIDTH{1'b0}};
                capture_words_adc  <= requested_words_adc;
                capture_active_adc <= 1'b1;
            end else if (capture_active_adc) begin
                if (write_index_adc == capture_words_adc - 1'b1) begin
                    capture_active_adc   <= 1'b0;
                    completed_bank_adc   <= write_bank_adc;
                    completed_words_adc  <= capture_words_adc;
                    completed_toggle_adc <= ~completed_toggle_adc;
                    write_bank_adc       <= ~write_bank_adc;
                    write_index_adc      <= {BANK_ADDR_WIDTH{1'b0}};
                end else begin
                    write_index_adc <= write_index_adc + 1'b1;
                end
            end
        end
    end

    // Synchronize the completed-bank descriptor into the Ethernet clock
    // domain. The bank and length are stable before the toggle crosses.
    (* ASYNC_REG = "TRUE" *) reg completed_toggle_net_ff1;
    (* ASYNC_REG = "TRUE" *) reg completed_toggle_net_ff2;
    reg completed_toggle_net_d;
    reg completed_bank_net_ff1;
    reg completed_bank_net_ff2;
    reg [BANK_ADDR_WIDTH:0] completed_words_net_ff1;
    reg [BANK_ADDR_WIDTH:0] completed_words_net_ff2;

    reg read_bank_net;
    reg [BANK_ADDR_WIDTH-1:0] read_index_net;
    reg [BANK_ADDR_WIDTH:0] words_remaining_net;
    reg bank_ready_net;
    reg capture_req_net_d;

    wire completion_event_net = completed_toggle_net_ff2 ^ completed_toggle_net_d;
    wire [BANK_ADDR_WIDTH:0] read_address = {read_bank_net, read_index_net};
    assign fifo_data_count = !bank_ready_net ? 12'd0 :
                             (words_remaining_net > 15'd2047) ? 12'd2047 :
                             words_remaining_net[11:0];

    always @(posedge net_clk) begin
        if (!rst_n) begin
            completed_toggle_net_ff1 <= 1'b0;
            completed_toggle_net_ff2 <= 1'b0;
            completed_toggle_net_d   <= 1'b0;
            completed_bank_net_ff1   <= 1'b0;
            completed_bank_net_ff2   <= 1'b0;
            completed_words_net_ff1  <= 15'd0;
            completed_words_net_ff2  <= 15'd0;
        end else begin
            completed_toggle_net_ff1 <= completed_toggle_adc;
            completed_toggle_net_ff2 <= completed_toggle_net_ff1;
            completed_toggle_net_d   <= completed_toggle_net_ff2;
            completed_bank_net_ff1   <= completed_bank_adc;
            completed_bank_net_ff2   <= completed_bank_net_ff1;
            completed_words_net_ff1  <= completed_words_adc;
            completed_words_net_ff2  <= completed_words_net_ff1;
        end
    end

    always @(posedge net_clk) begin
        if (!rst_n) begin
            read_bank_net      <= 1'b0;
            read_index_net     <= {BANK_ADDR_WIDTH{1'b0}};
            words_remaining_net <= 15'd0;
            bank_ready_net     <= 1'b0;
            capture_ack        <= 1'b0;
            read_req_ack       <= 1'b0;
            capture_busy       <= 1'b0;
            capture_req_net_d  <= 1'b0;
        end else begin
            capture_ack  <= 1'b0;
            read_req_ack <= 1'b0;
            capture_req_net_d <= capture_req;

            // capture_req remains asserted until its completion pulse has
            // crossed several controller pipeline stages.  Only its rising
            // edge starts the busy interval; otherwise the still-high level
            // would reassert busy one cycle after completion and latch it on
            // permanently.
            if (capture_req && !capture_req_net_d)
                capture_busy <= 1'b1;

            if (completion_event_net) begin
                read_bank_net       <= completed_bank_net_ff2;
                read_index_net      <= {BANK_ADDR_WIDTH{1'b0}};
                words_remaining_net <= completed_words_net_ff2;
                bank_ready_net      <= 1'b1;
                capture_ack         <= 1'b1;
                capture_busy        <= 1'b0;
                if (read_req)
                    read_req_ack <= 1'b1;
            end else begin
                if (read_req && bank_ready_net)
                    read_req_ack <= 1'b1;

                if (fifo_rd_en && bank_ready_net && words_remaining_net != 0) begin
                    read_index_net      <= read_index_net + 1'b1;
                    words_remaining_net <= words_remaining_net - 1'b1;
                    if (words_remaining_net == 1) begin
                        bank_ready_net <= 1'b0;
                    end
                end
            end
        end
    end

    xpm_memory_sdpram #(
        .ADDR_WIDTH_A        (15),
        .ADDR_WIDTH_B        (15),
        .AUTO_SLEEP_TIME     (0),
        .BYTE_WRITE_WIDTH_A  (16),
        .CLOCKING_MODE       ("independent_clock"),
        .ECC_MODE            ("no_ecc"),
        .MEMORY_INIT_FILE    ("none"),
        .MEMORY_INIT_PARAM   ("0"),
        .MEMORY_OPTIMIZATION ("true"),
        .MEMORY_PRIMITIVE    ("block"),
        .MEMORY_SIZE         (MEMORY_WORDS * 16),
        .MESSAGE_CONTROL     (0),
        .READ_DATA_WIDTH_B   (16),
        .READ_LATENCY_B      (1),
        .READ_RESET_VALUE_B  ("0"),
        .RST_MODE_A          ("SYNC"),
        .RST_MODE_B          ("SYNC"),
        .USE_EMBEDDED_CONSTRAINT (0),
        .USE_MEM_INIT        (0),
        .WAKEUP_TIME         ("disable_sleep"),
        .WRITE_DATA_WIDTH_A  (16),
        .WRITE_MODE_B        ("read_first")
    ) u_adc_sample_memory (
        .addra          (write_address),
        .addrb          (read_address),
        .clka           (adc_clk),
        .clkb           (net_clk),
        .dina           (adc_data_q),
        .doutb          (fifo_data),
        .ena            (write_enable),
        .enb            (1'b1),
        .wea            (write_enable),
        .regceb         (1'b1),
        .rstb           (1'b0),
        .sleep          (1'b0),
        .injectdbiterra (1'b0),
        .injectsbiterra (1'b0)
    );
endmodule
