`timescale 1ns/1ps

module tb_fir_q17_to_int16;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg input_valid = 1'b0;
    reg signed [33:0] input_data = 34'sd0;
    wire output_valid;
    wire signed [15:0] output_data;
    wire output_clipped;

    always #3.846153846 clk = ~clk;

    fir_q17_to_int16 dut (
        .clk(clk), .rst_n(rst_n),
        .input_valid(input_valid), .input_data(input_data),
        .output_valid(output_valid), .output_data(output_data),
        .output_clipped(output_clipped)
    );

    task check_value;
        input signed [33:0] stimulus;
        input signed [15:0] expected;
        input expected_clipped;
        begin
            @(negedge clk);
            input_data = stimulus;
            input_valid = 1'b1;
            @(posedge clk); #1;
            if (!output_valid || output_data !== expected ||
                    output_clipped !== expected_clipped)
                $fatal(1, "stimulus=%0d got=%0d clip=%b expected=%0d clip=%b",
                       stimulus, output_data, output_clipped,
                       expected, expected_clipped);
            @(negedge clk);
            input_valid = 1'b0;
        end
    endtask

    initial begin
        repeat (3) @(posedge clk);
        rst_n = 1'b1;
        check_value(34'sd0, 16'sd0, 1'b0);
        check_value(34'sd131072000, 16'sd1000, 1'b0);
        check_value(-34'sd131072000, -16'sd1000, 1'b0);
        check_value(34'sd196608, 16'sd2, 1'b0);
        check_value(-34'sd196608, -16'sd2, 1'b0);
        check_value(34'sd5242880000, 16'sd32767, 1'b1);
        check_value(-34'sd5242880000, -16'sd32768, 1'b1);
        $display("TB_FIR_Q17_TO_INT16_PASS");
        $finish;
    end
endmodule
