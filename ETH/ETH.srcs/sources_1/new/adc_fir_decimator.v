`timescale 1ns / 1ps

// LTC2208 input capture, offset-binary conversion, 1 MHz low-pass FIR and
// 16:1 decimation.  All logic stays in the 130 MHz ADC clock domain; the
// sample_valid pulse is the 8.125 MSPS clock-enable for downstream storage.
module adc_fir_decimator #(
    parameter integer ADC_OFFSET_BINARY = 1
) (
    input  wire        adc_clk,
    input  wire        rst_n,
    input  wire [15:0] adc_data,
    output wire        sample_valid,
    output wire [15:0] sample_data,
    output wire        output_clipped,
    output reg         input_not_ready
);
    // At 130 MHz the falling edge is only 3.846 ns after ENC and can precede
    // the LTC2208 worst-case 4.0 ns CMOS data arrival. Capture the previous
    // conversion on the next rising edge instead; input-delay constraints
    // verify setup/hold against that edge. Capture the raw bus before the MSB
    // conversion so all 16 registers remain eligible for IOB placement.
    (* IOB = "TRUE" *) reg [15:0] adc_input_q;
    always @(posedge adc_clk) begin
        if (!rst_n)
            adc_input_q <= 16'd0;
        else
            adc_input_q <= adc_data;
    end

    wire [15:0] adc_signed_data = ADC_OFFSET_BINARY ?
        {~adc_input_q[15], adc_input_q[14:0]} : adc_input_q;

    wire        fir_input_ready;
    wire        fir_output_valid;
    wire [39:0] fir_output_bus;

    fir_decim_16 u_fir_decim_16 (
        .aresetn            (rst_n),
        .aclk               (adc_clk),
        .s_axis_data_tvalid (rst_n),
        .s_axis_data_tready (fir_input_ready),
        .s_axis_data_tdata  (adc_signed_data),
        .m_axis_data_tvalid (fir_output_valid),
        .m_axis_data_tdata  (fir_output_bus)
    );

    // SamplePeriod=1 and no input FIFO should keep ready asserted after reset.
    // A sticky flag exposes any violation; an ADC stream cannot be backpressured.
    always @(posedge adc_clk) begin
        if (!rst_n)
            input_not_ready <= 1'b0;
        else if (!fir_input_ready)
            input_not_ready <= 1'b1;
    end

    fir_q17_to_int16 u_fir_output_quantizer (
        .clk            (adc_clk),
        .rst_n          (rst_n),
        .input_valid    (fir_output_valid),
        .input_data     (fir_output_bus[33:0]),
        .output_valid   (sample_valid),
        .output_data    (sample_data),
        .output_clipped (output_clipped)
    );
endmodule
