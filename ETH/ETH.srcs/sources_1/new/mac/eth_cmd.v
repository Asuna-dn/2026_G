`timescale 1 ns/1 ns

// Versioned UDP application-command parser for the G26A acquisition device.
// udp_rec_data_length includes the eight-byte UDP header, so a 20-byte
// application request is reported as 28 bytes by udp_rx.
module eth_cmd #(
    parameter SAMPLE_RATE  = 32'd8_192_000,
    parameter SAMPLE_DEPTH = 32'd16_384,
    parameter DATA_SIGN    = 8'h01,
    parameter DATA_LEN     = 8'd16,
    parameter DATA_BYTE    = 8'h02,
    parameter ADC_FS_UV_PP = 32'd2_250_000
) (
    input              clk,
    input              rst_n,

    input              udp_rec_data_valid,
    input      [7:0]   udp_rec_ram_rdata,
    output     [10:0]  udp_rec_ram_read_addr,
    input      [15:0]  udp_rec_data_length,
    input              udp_rd_en,
    output reg [7:0]   reply_data,

    input      [31:0]  local_ip_addr,
    input      [47:0]  local_mac_addr,
    input              capture_busy,

    output reg [31:0]  ch_sel,
    output reg [31:0]  sample_num,
    output reg [31:0]  capture_request_id,
    output reg [7:0]   header,
    input              cmd_reply_ack,
    output reg         cmd_reply_req,
    output     [15:0]  cmd_send_len,
    input              ad_data_ack,
    output reg         ad_data_req
);

localparam [31:0] MAGIC             = 32'h47323641; // "G26A"
localparam [7:0]  PROTOCOL_VERSION  = 8'h01;
localparam [7:0]  MSG_QUERY_REQ     = 8'h01;
localparam [7:0]  MSG_CAPTURE_REQ   = 8'h02;
localparam [7:0]  MSG_QUERY_RESP    = 8'h81;
localparam [7:0]  MSG_CAPTURE_RESP  = 8'h82;

localparam [15:0] STATUS_OK          = 16'd0;
localparam [15:0] STATUS_BAD_MAGIC   = 16'd1;
localparam [15:0] STATUS_BAD_VERSION = 16'd2;
localparam [15:0] STATUS_BAD_LENGTH  = 16'd3;
localparam [15:0] STATUS_BAD_COUNT   = 16'd4;
localparam [15:0] STATUS_BUSY        = 16'd5;
localparam [15:0] STATUS_BAD_TYPE    = 16'd6;

localparam [2:0] ST_IDLE      = 3'd0;
localparam [2:0] ST_PRIME     = 3'd1;
localparam [2:0] ST_READ      = 3'd2;
localparam [2:0] ST_VALIDATE  = 3'd3;
localparam [2:0] ST_WAIT_ACK  = 3'd4;

reg [2:0]  state;
reg [5:0]  byte_index;
reg [10:0] read_address;
reg        udp_valid_d0;
reg        udp_valid_d1;

reg [31:0] request_magic;
reg [7:0]  request_version;
reg [7:0]  request_type;
reg [15:0] request_flags;
reg [31:0] request_id;
reg [31:0] request_arg0;
reg [31:0] request_reserved;

reg [7:0]  reply_type;
reg [15:0] reply_status;
reg [31:0] reply_request_id;
reg [5:0]  reply_index;
reg        udp_rd_en_d0;
reg        udp_rd_en_d1;

wire udp_valid_posedge = udp_valid_d0 & ~udp_valid_d1;

assign udp_rec_ram_read_addr = read_address;
assign cmd_send_len = 16'd32;

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        udp_valid_d0 <= 1'b0;
        udp_valid_d1 <= 1'b0;
    end else begin
        udp_valid_d0 <= udp_rec_data_valid;
        udp_valid_d1 <= udp_valid_d0;
    end
end

// udp_tx asserts udp_rd_en before the first application byte reaches the wire
// and contains two registered data stages. Delay the response index by those
// two clocks so the on-wire byte zero remains MAGIC[31:24].
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        reply_index <= 6'd0;
        udp_rd_en_d0 <= 1'b0;
        udp_rd_en_d1 <= 1'b0;
    end else begin
        udp_rd_en_d0 <= udp_rd_en;
        udp_rd_en_d1 <= udp_rd_en_d0;
        if (udp_rd_en_d1)
            reply_index <= reply_index + 1'b1;
        else if (!udp_rd_en && !udp_rd_en_d0)
            reply_index <= 6'd0;
    end
end

// Query and capture-status responses share the same 32-byte metadata layout.
always @(*) begin
    case (reply_index)
        6'd0:  reply_data = MAGIC[31:24];
        6'd1:  reply_data = MAGIC[23:16];
        6'd2:  reply_data = MAGIC[15:8];
        6'd3:  reply_data = MAGIC[7:0];
        6'd4:  reply_data = PROTOCOL_VERSION;
        6'd5:  reply_data = reply_type;
        6'd6:  reply_data = reply_status[15:8];
        6'd7:  reply_data = reply_status[7:0];
        6'd8:  reply_data = reply_request_id[31:24];
        6'd9:  reply_data = reply_request_id[23:16];
        6'd10: reply_data = reply_request_id[15:8];
        6'd11: reply_data = reply_request_id[7:0];
        6'd12: reply_data = SAMPLE_RATE[31:24];
        6'd13: reply_data = SAMPLE_RATE[23:16];
        6'd14: reply_data = SAMPLE_RATE[15:8];
        6'd15: reply_data = SAMPLE_RATE[7:0];
        6'd16: reply_data = SAMPLE_DEPTH[31:24];
        6'd17: reply_data = SAMPLE_DEPTH[23:16];
        6'd18: reply_data = SAMPLE_DEPTH[15:8];
        6'd19: reply_data = SAMPLE_DEPTH[7:0];
        6'd20: reply_data = DATA_LEN;
        6'd21: reply_data = DATA_SIGN;
        6'd22: reply_data = DATA_BYTE;
        6'd23: reply_data = 8'd32; // packets per fixed frame
        6'd24: reply_data = ADC_FS_UV_PP[31:24];
        6'd25: reply_data = ADC_FS_UV_PP[23:16];
        6'd26: reply_data = ADC_FS_UV_PP[15:8];
        6'd27: reply_data = ADC_FS_UV_PP[7:0];
        default: reply_data = 8'h00;
    endcase
end

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        state              <= ST_IDLE;
        byte_index         <= 6'd0;
        read_address       <= 11'd0;
        request_magic      <= 32'd0;
        request_version    <= 8'd0;
        request_type       <= 8'd0;
        request_flags      <= 16'd0;
        request_id         <= 32'd0;
        request_arg0       <= 32'd0;
        request_reserved   <= 32'd0;
        reply_type         <= MSG_CAPTURE_RESP;
        reply_status       <= STATUS_OK;
        reply_request_id   <= 32'd0;
        sample_num         <= SAMPLE_DEPTH;
        capture_request_id <= 32'd0;
        cmd_reply_req      <= 1'b0;
        ad_data_req        <= 1'b0;
    end else begin
        if (cmd_reply_ack)
            cmd_reply_req <= 1'b0;
        if (ad_data_ack)
            ad_data_req <= 1'b0;

        case (state)
            ST_IDLE: begin
                byte_index   <= 6'd0;
                read_address <= 11'd0;
                if (udp_valid_posedge) begin
                    if (udp_rec_data_length != 16'd28) begin
                        reply_type       <= MSG_CAPTURE_RESP;
                        reply_status     <= STATUS_BAD_LENGTH;
                        reply_request_id <= 32'd0;
                        cmd_reply_req    <= 1'b1;
                        state            <= ST_WAIT_ACK;
                    end else begin
                        state <= ST_PRIME;
                    end
                end
            end

            // Account for the registered read address in udp_receive_ram.
            ST_PRIME: begin
                read_address <= 11'd1;
                state <= ST_READ;
            end

            ST_READ: begin
                case (byte_index)
                    6'd0:  request_magic[31:24]    <= udp_rec_ram_rdata;
                    6'd1:  request_magic[23:16]    <= udp_rec_ram_rdata;
                    6'd2:  request_magic[15:8]     <= udp_rec_ram_rdata;
                    6'd3:  request_magic[7:0]      <= udp_rec_ram_rdata;
                    6'd4:  request_version         <= udp_rec_ram_rdata;
                    6'd5:  request_type            <= udp_rec_ram_rdata;
                    6'd6:  request_flags[15:8]     <= udp_rec_ram_rdata;
                    6'd7:  request_flags[7:0]      <= udp_rec_ram_rdata;
                    6'd8:  request_id[31:24]       <= udp_rec_ram_rdata;
                    6'd9:  request_id[23:16]       <= udp_rec_ram_rdata;
                    6'd10: request_id[15:8]        <= udp_rec_ram_rdata;
                    6'd11: request_id[7:0]         <= udp_rec_ram_rdata;
                    6'd12: request_arg0[31:24]     <= udp_rec_ram_rdata;
                    6'd13: request_arg0[23:16]     <= udp_rec_ram_rdata;
                    6'd14: request_arg0[15:8]      <= udp_rec_ram_rdata;
                    6'd15: request_arg0[7:0]       <= udp_rec_ram_rdata;
                    6'd16: request_reserved[31:24] <= udp_rec_ram_rdata;
                    6'd17: request_reserved[23:16] <= udp_rec_ram_rdata;
                    6'd18: request_reserved[15:8]  <= udp_rec_ram_rdata;
                    6'd19: request_reserved[7:0]   <= udp_rec_ram_rdata;
                    default: ;
                endcase

                if (byte_index == 6'd19) begin
                    state <= ST_VALIDATE;
                end else begin
                    byte_index   <= byte_index + 1'b1;
                    read_address <= read_address + 1'b1;
                end
            end

            ST_VALIDATE: begin
                reply_request_id <= request_id;
                reply_type       <= (request_type == MSG_QUERY_REQ) ?
                                    MSG_QUERY_RESP : MSG_CAPTURE_RESP;
                reply_status     <= STATUS_OK;
                cmd_reply_req    <= 1'b1;

                if (request_magic != MAGIC) begin
                    reply_status <= STATUS_BAD_MAGIC;
                end else if (request_version != PROTOCOL_VERSION) begin
                    reply_status <= STATUS_BAD_VERSION;
                end else if (request_type == MSG_QUERY_REQ) begin
                    reply_type   <= MSG_QUERY_RESP;
                    reply_status <= STATUS_OK;
                end else if (request_type == MSG_CAPTURE_REQ) begin
                    reply_type <= MSG_CAPTURE_RESP;
                    if (request_arg0 != SAMPLE_DEPTH) begin
                        reply_status <= STATUS_BAD_COUNT;
                    end else if (capture_busy || ad_data_req) begin
                        reply_status <= STATUS_BUSY;
                    end else begin
                        reply_status       <= STATUS_OK;
                        sample_num         <= SAMPLE_DEPTH;
                        capture_request_id <= request_id;
                        ad_data_req        <= 1'b1;
                    end
                end else begin
                    reply_status <= STATUS_BAD_TYPE;
                end
                state <= ST_WAIT_ACK;
            end

            ST_WAIT_ACK: begin
                if (cmd_reply_ack)
                    state <= ST_IDLE;
            end

            default: state <= ST_IDLE;
        endcase
    end
end

// These legacy metadata outputs remain for the surrounding MAC hierarchy.
// Protocol v1 carries flags in-band and currently defines one ADC channel.
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        ch_sel <= 32'd0;
        header <= 8'd0;
    end else if (state == ST_VALIDATE) begin
        ch_sel <= {16'd0, request_flags};
        header <= 8'd0;
    end
end

endmodule
