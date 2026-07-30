`timescale 1ns/1ps

// Interface-level test for adc_fir_decimator.  The local FIR stub has unity
// gain in Q1.17 and emits one result for every 16 accepted input samples.
// It is simulation-only and is deliberately not registered in ETH.xpr.
module fir_decim_16 (
    input  wire        aresetn,
    input  wire        aclk,
    input  wire        s_axis_data_tvalid,
    output wire        s_axis_data_tready,
    input  wire [15:0] s_axis_data_tdata,
    output reg         m_axis_data_tvalid,
    output reg  [39:0] m_axis_data_tdata
);
    reg [3:0] count;
    wire signed [15:0] signed_input = s_axis_data_tdata;

    assign s_axis_data_tready = aresetn;

    always @(posedge aclk) begin
        if (!aresetn) begin
            count                <= 4'd0;
            m_axis_data_tvalid   <= 1'b0;
            m_axis_data_tdata    <= 40'd0;
        end else begin
            m_axis_data_tvalid <= 1'b0;
            if (s_axis_data_tvalid) begin
                if (count == 4'd15) begin
                    count              <= 4'd0;
                    m_axis_data_tvalid <= 1'b1;
                    m_axis_data_tdata  <= {
                        {7{signed_input[15]}}, signed_input, 17'd0
                    };
                end else begin
                    count <= count + 1'b1;
                end
            end
        end
    end
endmodule

module tb_adc_fir_decimator;
    reg         adc_clk = 1'b0;
    reg         rst_n = 1'b0;
    reg  [15:0] adc_data = 16'h8000;
    wire        sample_valid;
    wire [15:0] sample_data;
    wire        output_clipped;
    wire        input_not_ready;

    integer cycle_count;
    integer previous_valid_cycle;
    integer valid_count;

    always #3.846153846 adc_clk = ~adc_clk;

    adc_fir_decimator dut (
        .adc_clk(adc_clk),
        .rst_n(rst_n),
        .adc_data(adc_data),
        .sample_valid(sample_valid),
        .sample_data(sample_data),
        .output_clipped(output_clipped),
        .input_not_ready(input_not_ready)
    );

    always @(posedge adc_clk) begin
        if (!rst_n) begin
            cycle_count         <= 0;
            previous_valid_cycle <= -1;
            valid_count          <= 0;
        end else begin
            cycle_count <= cycle_count + 1;
            if (sample_valid) begin
                if (sample_data !== 16'sd1000)
                    $fatal(1, "offset-binary conversion/output mismatch: %0d",
                           $signed(sample_data));
                if (output_clipped)
                    $fatal(1, "unexpected output clipping");
                if (previous_valid_cycle >= 0 &&
                        cycle_count - previous_valid_cycle != 16)
                    $fatal(1, "decimated valid interval is %0d, expected 16",
                           cycle_count - previous_valid_cycle);
                previous_valid_cycle <= cycle_count;
                valid_count <= valid_count + 1;
            end
        end
    end

    initial begin
        repeat (4) @(posedge adc_clk);
        adc_data = 16'h83e8; // +1000 in offset-binary representation.
        rst_n = 1'b1;
        wait (valid_count == 3);
        if (input_not_ready)
            $fatal(1, "FIR input ready deasserted");
        $display("TB_ADC_FIR_DECIMATOR_PASS");
        $finish;
    end

    initial begin
        #5000;
        $fatal(1, "timeout");
    end
endmodule
