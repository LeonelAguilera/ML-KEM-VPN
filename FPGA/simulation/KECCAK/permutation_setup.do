# Clock signal
add wave -divider "Control"
add wave -position end -radix binary sim:/permutation_tb/clk

# Input / Output
add wave -divider "Permutation I/O"
add wave -position end -radix hexadecimal sim:/permutation_tb/keccak_buffer
add wave -position end -radix hexadecimal sim:/permutation_tb/perm_out

# Intermediate permutation stages
add wave -divider "Keccak Pipeline"
add wave -position end -radix hexadecimal sim:/permutation_tb/UUT/a_theta
add wave -position end -radix hexadecimal sim:/permutation_tb/UUT/a_rho
add wave -position end -radix hexadecimal sim:/permutation_tb/UUT/a_pi
add wave -position end -radix hexadecimal sim:/permutation_tb/UUT/a_chi
add wave -position end -radix hexadecimal sim:/permutation_tb/UUT/a_iota

# Round constants and rotation
add wave -divider "Round Parameters"
add wave -position end -radix unsigned sim:/permutation_tb/round_index
add wave -position end -radix hexadecimal /permutation_tb/UUT/line__153/round_constant
add wave -position end -radix unsigned /permutation_tb/UUT/line__153/rho_rotation
