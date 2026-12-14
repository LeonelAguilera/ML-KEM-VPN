add wave -divider "Control"
add wave -position end  sim:/keccak_tb/clk 
add wave -position end  sim:/keccak_tb/reset

add wave -divider "Handshake"
add wave -position end  sim:/keccak_tb/absorb 
add wave -position end  sim:/keccak_tb/next_in 
add wave -position end  sim:/keccak_tb/squeeze 
add wave -position end  sim:/keccak_tb/out_ready

add wave -divider "Data in/out"
add wave -position end  sim:/keccak_tb/data_out  
add wave -position end  sim:/keccak_tb/in_len
add wave -position end  sim:/keccak_tb/data_in

add wave -divider "Testbench"
add wave -position end  sim:/keccak_tb/flag_files_read
add wave -position end  sim:/keccak_tb/test_hash
add wave -position end  sim:/keccak_tb/test_message
add wave -position end  sim:/keccak_tb/msg_byte_cnt
add wave -position end  sim:/keccak_tb/hash_byte_cnt

add wave -divider "KECCAK"
add wave -position end -radix unsigned sim:/keccak_tb/UUT/round_index
add wave -position end  sim:/keccak_tb/UUT/rate_buffer
add wave -position end  sim:/keccak_tb/UUT/keccak_buffer
add wave -position end  sim:/keccak_tb/UUT/perm_out
add wave -position end  sim:/keccak_tb/UUT/flag_r_buff_full
add wave -position end  sim:/keccak_tb/UUT/flag_padding_done
add wave -position end  sim:/keccak_tb/UUT/flag_absorb_done
add wave -position end  sim:/keccak_tb/UUT/flag_r_buff_read
add wave -position end  sim:/keccak_tb/UUT/flag_permutation_done
add wave -position end  sim:/keccak_tb/UUT/flag_squeeze_new