function design_fir_decimator_130m()
%DESIGN_FIR_DECIMATOR_130M Generate coefficients for a 130 MSPS / 16 FIR decimator.
%
% The default response preserves the 10--500 kHz measurement band and
% suppresses signals from 1 MHz upward before decimation.  The generated
% integer coefficients use Q1.17 representation and can be imported by the
% AMD/Xilinx FIR Compiler as an 18-bit signed coefficient set.
%
% Required MATLAB product: Signal Processing Toolbox.

clearvars -except ans;
close all;
clc;

%% Editable design parameters
fs_input_hz       = 130.0e6;
decimation_rate   = 16;
passband_hz       = 500.0e3;
stopband_hz       = 1.0e6;
passband_ripple_db = 0.05;
stopband_atten_db  = 70.0;
coefficient_width  = 18;

% Frequency-response verification grid.  2^19 gives approximately 248 Hz
% spacing at 130 MSPS and is sufficiently fine for this transition band.
nfft = 2^19;
max_extra_order = 512;

%% Parameter checks
fs_output_hz = fs_input_hz / decimation_rate;
if mod(fs_input_hz, decimation_rate) ~= 0
    error('fs_input_hz/decimation_rate must be an integer for this design.');
end
if ~(0 < passband_hz && passband_hz < stopband_hz)
    error('Require 0 < passband_hz < stopband_hz.');
end
if stopband_hz >= fs_output_hz / 2
    error(['stopband_hz must be below the output Nyquist frequency. ', ...
           'Current output Nyquist frequency is %.3f MHz.'], ...
          fs_output_hz / 2e6);
end
if coefficient_width < 2 || coefficient_width > 31
    error('coefficient_width must be between 2 and 31 bits.');
end
if exist('kaiserord', 'file') ~= 2 || exist('fir1', 'file') ~= 2
    error('Signal Processing Toolbox functions kaiserord/fir1 are required.');
end

%% Kaiser-window low-pass design
% Convert dB specifications to linear deviations expected by kaiserord.
passband_deviation = ...
    (10^(passband_ripple_db / 20) - 1) / ...
    (10^(passband_ripple_db / 20) + 1);
stopband_deviation = 10^(-stopband_atten_db / 20);

[initial_order, normalized_cutoff, beta, filter_type] = kaiserord( ...
    [passband_hz stopband_hz], [1 0], ...
    [passband_deviation stopband_deviation], fs_input_hz);

% An even order gives an odd number of symmetric taps and an integer group
% delay, which is convenient for a linear-phase FPGA implementation.
if mod(initial_order, 2) ~= 0
    initial_order = initial_order + 1;
end

design_passed = false;
for extra_order = 0:2:max_extra_order
    filter_order = initial_order + extra_order;
    coefficients_float = fir1( ...
        filter_order, normalized_cutoff, filter_type, ...
        kaiser(filter_order + 1, beta), 'noscale');

    % Normalize DC gain before quantization.
    coefficients_float = coefficients_float / sum(coefficients_float);

    [coefficients_integer, coefficients_quantized] = quantize_coefficients( ...
        coefficients_float, coefficient_width);

    [response, frequency_hz] = freqz( ...
        coefficients_quantized, 1, nfft, fs_input_hz);
    response_db = 20 * log10(max(abs(response), 1e-15));
    passband_response = response_db(frequency_hz <= passband_hz);
    stopband_response = response_db(frequency_hz >= stopband_hz);
    measured_ripple_db = max(passband_response) - min(passband_response);
    measured_atten_db = -max(stopband_response);

    if measured_ripple_db <= passband_ripple_db && ...
            measured_atten_db >= stopband_atten_db
        design_passed = true;
        break;
    end
end

if ~design_passed
    error(['Quantized response did not meet the requested specification. ', ...
           'Increase coefficient_width, reduce stopband_atten_db, or ', ...
           'increase max_extra_order. Last result: ripple %.4f dB, ', ...
           'attenuation %.2f dB.'], ...
          measured_ripple_db, measured_atten_db);
end

%% Write Vivado FIR Compiler coefficient and verification files
script_dir = fileparts(mfilename('fullpath'));
output_dir = fullfile(script_dir, 'generated');
if exist(output_dir, 'dir') ~= 7
    mkdir(output_dir);
end

base_name = sprintf('fir_130m_decim%d_q%d', ...
                    decimation_rate, coefficient_width);
coe_path = fullfile(output_dir, [base_name '.coe']);
csv_path = fullfile(output_dir, [base_name '_coefficients.csv']);
report_path = fullfile(output_dir, [base_name '_report.txt']);
png_path = fullfile(output_dir, [base_name '_response.png']);
mat_path = fullfile(output_dir, [base_name '_workspace.mat']);

write_coe(coe_path, coefficients_integer);
write_csv(csv_path, coefficients_integer, coefficients_quantized);

number_of_taps = numel(coefficients_integer);
group_delay_input_samples = filter_order / 2;
group_delay_seconds = group_delay_input_samples / fs_input_hz;
fft_bin_hz = fs_output_hz / 16384;

report_file = fopen(report_path, 'w');
if report_file < 0
    error('Unable to create report file: %s', report_path);
end
report_cleanup = onCleanup(@() fclose(report_file));
fprintf(report_file, '130 MSPS FIR decimator coefficient report\n');
fprintf(report_file, 'Input sample rate       : %.0f Hz\n', fs_input_hz);
fprintf(report_file, 'Decimation rate         : %d\n', decimation_rate);
fprintf(report_file, 'Output sample rate      : %.0f Hz\n', fs_output_hz);
fprintf(report_file, 'Passband edge           : %.0f Hz\n', passband_hz);
fprintf(report_file, 'Stopband edge           : %.0f Hz\n', stopband_hz);
fprintf(report_file, 'Requested ripple        : %.6f dB\n', passband_ripple_db);
fprintf(report_file, 'Measured ripple         : %.6f dB\n', measured_ripple_db);
fprintf(report_file, 'Requested attenuation   : %.3f dB\n', stopband_atten_db);
fprintf(report_file, 'Measured attenuation    : %.3f dB\n', measured_atten_db);
fprintf(report_file, 'Filter order            : %d\n', filter_order);
fprintf(report_file, 'Number of taps          : %d\n', number_of_taps);
fprintf(report_file, 'Coefficient width       : %d bits signed (Q1.%d)\n', ...
        coefficient_width, coefficient_width - 1);
fprintf(report_file, 'Integer coefficient sum : %d\n', sum(coefficients_integer));
fprintf(report_file, 'Group delay             : %d input samples, %.9g s\n', ...
        group_delay_input_samples, group_delay_seconds);
fprintf(report_file, '16384-point FFT spacing : %.9f Hz\n', fft_bin_hz);
clear report_cleanup;

figure_handle = figure('Color', 'w', 'Name', 'FIR decimator response');
subplot(2, 1, 1);
plot(frequency_hz / 1e6, response_db, 'LineWidth', 1.0);
grid on;
xlabel('Frequency (MHz)');
ylabel('Magnitude (dB)');
title(sprintf('%d-tap quantized response, Fs = %.3f MHz', ...
              number_of_taps, fs_input_hz / 1e6));
xlim([0 fs_input_hz / 2e6]);
ylim([-140 5]);

subplot(2, 1, 2);
plot(frequency_hz / 1e6, response_db, 'LineWidth', 1.0);
grid on;
xlabel('Frequency (MHz)');
ylabel('Magnitude (dB)');
title('Passband and transition-band detail');
xlim([0 1.5]);
ylim([-100 1]);
print(figure_handle, png_path, '-dpng', '-r150');

save(mat_path, 'fs_input_hz', 'fs_output_hz', 'decimation_rate', ...
     'passband_hz', 'stopband_hz', 'passband_ripple_db', ...
     'stopband_atten_db', 'coefficient_width', 'filter_order', ...
     'coefficients_float', 'coefficients_integer', ...
     'coefficients_quantized', ...
     'measured_ripple_db', 'measured_atten_db');

fprintf('\nFIR coefficient generation complete.\n');
fprintf('  COE file          : %s\n', coe_path);
fprintf('  Filter taps       : %d\n', number_of_taps);
fprintf('  Output sample rate: %.0f Hz\n', fs_output_hz);
fprintf('  Passband ripple   : %.6f dB\n', measured_ripple_db);
fprintf('  Stop attenuation  : %.3f dB\n', measured_atten_db);
fprintf('  FFT bin spacing   : %.9f Hz\n', fft_bin_hz);
end


function [integer_coefficients, quantized_coefficients] = ...
        quantize_coefficients(float_coefficients, coefficient_width)
scale = 2^(coefficient_width - 1);
integer_coefficients = int64(round(float_coefficients * scale));

% Correct the centre tap so the quantized coefficient sum is exactly one
% in Q1.(W-1). This preserves symmetry because an odd-tap Type-I filter has
% one unique centre coefficient.
centre = (numel(integer_coefficients) + 1) / 2;
integer_coefficients(centre) = integer_coefficients(centre) + ...
    (int64(scale) - sum(integer_coefficients));

minimum_value = -2^(coefficient_width - 1);
maximum_value = 2^(coefficient_width - 1) - 1;
if any(integer_coefficients < minimum_value) || ...
        any(integer_coefficients > maximum_value)
    error('Quantized coefficient exceeds the selected signed width.');
end

quantized_coefficients = double(integer_coefficients) / scale;
end


function write_coe(path, integer_coefficients)
file_id = fopen(path, 'w');
if file_id < 0
    error('Unable to create COE file: %s', path);
end
cleanup = onCleanup(@() fclose(file_id));
fprintf(file_id, 'radix = 10;\n');
fprintf(file_id, 'coefdata =\n');
for index = 1:numel(integer_coefficients)
    if index < numel(integer_coefficients)
        fprintf(file_id, '%d,\n', integer_coefficients(index));
    else
        fprintf(file_id, '%d;\n', integer_coefficients(index));
    end
end
clear cleanup;
end


function write_csv(path, integer_coefficients, quantized_coefficients)
file_id = fopen(path, 'w');
if file_id < 0
    error('Unable to create CSV file: %s', path);
end
cleanup = onCleanup(@() fclose(file_id));
fprintf(file_id, 'index,coefficient_integer,coefficient_quantized\n');
for index = 1:numel(integer_coefficients)
    fprintf(file_id, '%d,%d,%.18g\n', index - 1, ...
            integer_coefficients(index), quantized_coefficients(index));
end
clear cleanup;
end
