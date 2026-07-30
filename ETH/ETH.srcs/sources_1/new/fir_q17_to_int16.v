`timescale 1ns / 1ps

// Convert the FIR Compiler's signed 34-bit integer result back to ADC codes.
// The imported coefficients are Q1.17 integers whose sum is exactly 2^17.
// Rounding is symmetric (half away from zero) and overflow is saturated,
// never wrapped, to preserve a well-defined signed 16-bit UDP sample format.
module fir_q17_to_int16 (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               input_valid,
    input  wire signed [33:0] input_data,
    output reg                output_valid,
    output reg signed [15:0]  output_data,
    output reg                output_clipped
);
    wire signed [34:0] extended_value = {input_data[33], input_data};
    wire [34:0] magnitude = extended_value[34] ?
        (~extended_value + 35'd1) : extended_value;
    wire [34:0] rounded_magnitude =
        (magnitude + 35'd65536) >> 17;
    wire signed [34:0] rounded_value = extended_value[34] ?
        -$signed(rounded_magnitude) : $signed(rounded_magnitude);

    reg signed [15:0] saturated_value;
    reg saturation_event;
    always @* begin
        saturation_event = 1'b0;
        if (rounded_value > 35'sd32767) begin
            saturated_value = 16'sh7fff;
            saturation_event = 1'b1;
        end else if (rounded_value < -35'sd32768) begin
            saturated_value = -16'sd32768;
            saturation_event = 1'b1;
        end else begin
            saturated_value = rounded_value[15:0];
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            output_valid   <= 1'b0;
            output_data    <= 16'sd0;
            output_clipped <= 1'b0;
        end else begin
            output_valid <= input_valid;
            if (input_valid) begin
                output_data    <= saturated_value;
                output_clipped <= saturation_event;
            end else begin
                output_clipped <= 1'b0;
            end
        end
    end
endmodule
