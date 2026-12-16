add wave -divider "Control"
add wave -position end  sim:/sample_ntt_tb/clk
add wave -position end  sim:/sample_ntt_tb/reset
add wave -position end  sim:/sample_ntt_tb/start

add wave -divider "Sample NTT"
add wave -position end  sim:/sample_ntt_tb/UUT/input_buffer_b
add wave -position end  sim:/sample_ntt_tb/UUT/state

add wave -divider "Communication to keccak"
add wave -position end  sim:/sample_ntt_tb/UUT/xof_in_len
add wave -position end  sim:/sample_ntt_tb/UUT/xof_absorb
add wave -position end  sim:/sample_ntt_tb/UUT/xof_next_in
add wave -position end  sim:/sample_ntt_tb/UUT/xof_squeeze
add wave -position end  sim:/sample_ntt_tb/UUT/xof_out_ready
add wave -position end  sim:/sample_ntt_tb/UUT/xof_data_in

add wave -divider "Coefficients and output"
add wave -position end  sim:/sample_ntt_tb/UUT/d1
add wave -position end  sim:/sample_ntt_tb/UUT/d2
add wave -position end  sim:/sample_ntt_tb/UUT/coeff_cnt
add wave -position end  sim:/sample_ntt_tb/UUT/buffer_c
add wave -position end  sim:/sample_ntt_tb/sampled_poly