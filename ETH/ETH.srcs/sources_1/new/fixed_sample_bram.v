`timescale 1ns / 1ps

// Fixed-data replacement for the future ADC + capture FIFO path.
// On reset release it fills a 16384 x 16-bit BRAM with 0x4000 + sample_index.
module fixed_sample_bram (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        capture_req,
    output reg         capture_ack,
    input  wire        read_req,
    output reg         read_req_ack,
    input  wire        fifo_rd_en,
    output wire [15:0] fifo_data,
    output wire [11:0] fifo_data_count
);
    localparam integer DEPTH = 16384;

    reg [13:0] init_addr;
    reg [13:0] read_addr;
    reg        init_done;
    wire [15:0] init_data = {2'b01, init_addr};

    // The Ethernet sender requires at least 512 words before every packet.
    // This cyclic source remains ready for the complete requested transfer.
    assign fifo_data_count = init_done ? 12'd1024 : 12'd0;

    // Use Xilinx's supported simple-dual-port BRAM primitive.  The previous
    // inferred-memory version mixed initialization and reads in one process,
    // which Vivado could not map to BRAM.
    xpm_memory_sdpram #(
        .ADDR_WIDTH_A       (14),
        .ADDR_WIDTH_B       (14),
        .AUTO_SLEEP_TIME    (0),
        .BYTE_WRITE_WIDTH_A (16),
        .CLOCKING_MODE      ("common_clock"),
        .ECC_MODE           ("no_ecc"),
        .MEMORY_INIT_FILE   ("none"),
        .MEMORY_INIT_PARAM  ("0"),
        .MEMORY_OPTIMIZATION("true"),
        .MEMORY_PRIMITIVE   ("block"),
        .MEMORY_SIZE        (DEPTH * 16),
        .MESSAGE_CONTROL    (0),
        .READ_DATA_WIDTH_B  (16),
        .READ_LATENCY_B     (1),
        .READ_RESET_VALUE_B ("0"),
        .RST_MODE_A         ("SYNC"),
        .RST_MODE_B         ("SYNC"),
        .USE_EMBEDDED_CONSTRAINT(0),
        .USE_MEM_INIT       (0),
        .WAKEUP_TIME        ("disable_sleep"),
        .WRITE_DATA_WIDTH_A (16),
        .WRITE_MODE_B       ("read_first")
    ) u_sample_bram (
        .addra          (init_addr),
        .addrb          (read_addr),
        .clka           (clk),
        .clkb           (clk),
        .dina           (init_data),
        .doutb          (fifo_data),
        .ena            (!init_done),
        .enb            (1'b1),
        .wea            (!init_done),
        .regceb         (1'b1),
        .rstb           (1'b0),
        .sleep          (1'b0),
        .injectdbiterra (1'b0),
        .injectsbiterra (1'b0)
    );

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            init_addr    <= 14'd0;
            read_addr    <= 14'd0;
            init_done    <= 1'b0;
            capture_ack  <= 1'b0;
            read_req_ack <= 1'b0;
        end else begin
            capture_ack  <= 1'b0;
            read_req_ack <= 1'b0;

            if (!init_done) begin
                if (init_addr == DEPTH - 1)
                    init_done <= 1'b1;
                else
                    init_addr <= init_addr + 1'b1;
            end

            if (init_done && read_req) begin
                read_addr    <= 14'd0;
                read_req_ack <= 1'b1;
            end else if (init_done && fifo_rd_en) begin
                read_addr <= read_addr + 1'b1;
            end

            if (init_done && capture_req)
                capture_ack <= 1'b1;
        end
    end
endmodule
