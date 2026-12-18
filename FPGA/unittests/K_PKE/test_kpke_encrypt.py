#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# Template for ML-KEM-VPN
# original by Cheloyong Bae, Oscar Gustafsson adapted by Julia Müller
# Runs the K-PKE.Encrypt testbench on testbenches/K_PKE/kpke_encrypt.txt (make it with gen_kpke_vectors.py)
# The expected values are real FIPS 203 results: this test only passes with the real keccak.
# author: Melih

from os.path import join, dirname, abspath
from vunit import VUnit, VUnitCLI

generate_coverage_report = False

# Get parent directory -> FPGA
root = dirname(dirname(dirname(abspath(__file__)))).replace("\\", "/")

# Set output directory of VUnit -> has to be done before vunit instance is created
cli = VUnitCLI()
cli.parser.set_defaults(output_path=join(root, "unittests/K_PKE/test_kpke_encrypt/vunit_out"))
args = cli.parse_args()

# Pass on the args to vunit instance together with output path
vu = VUnit.from_args(args=args)

vu.add_vhdl_builtins()

lib = vu.add_library("lib")

# Add packages required for the testbench
lib.add_source_files(join(root, "hdl/mlkem_types_pkg.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/ntt_helper_functions.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/K_PKE/kpke_types_pks.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/KECCAK/keccak_types_pkg.vhdl").replace("\\", "/"))

# Add VHDL files for the standard design
lib.add_source_files(join(root, "hdl/KECCAK/permutation.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/KECCAK/keccak.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/general_algorithms/byte_decode.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/general_algorithms/decompress.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/general_algorithms/butterfly.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/general_algorithms/ntt.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/general_algorithms/butterfly_inv.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/general_algorithms/ntt_inv.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/general_algorithms/base_case_multiply.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/general_algorithms/multiply_ntts.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/general_algorithms/compress.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/general_algorithms/byte_encode.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/general_algorithms/sample_poly_cbd.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/general_algorithms/sample_ntt.vhdl").replace("\\", "/"))
lib.add_source_files(join(root, "hdl/K_PKE/K-PKE_encrypt.vhdl").replace("\\", "/"))

# Add testbenches
lib.add_source_files(join(root, "testbenches/K_PKE/tb_kpke_encrypt.vhdl").replace("\\", "/"))

# Set flags for coverage
if generate_coverage_report:
    lib.set_compile_option("modelsim.vcom_flags", ["+cover=bs"])
    lib.set_compile_option("modelsim.vlog_flags", ["+cover=bs"])
    lib.set_sim_option("enable_coverage", True)

# Load do-file that set up waveforms
lib.set_sim_option("modelsim.init_file.gui", join(root, "simulation/K_PKE/kpke_encrypt.do"))

# Set generics
lib.set_generic("pipeline", 0)
lib.set_generic("file_name", join(root, "testbenches/K_PKE/kpke_encrypt.txt").replace("\\", "/"))

# Coverage callback
if generate_coverage_report:
    def post_run(results):
        results.merge_coverage(file_name=join(root, "unittests/K_PKE/test_kpke_encrypt/coverage_data"))
    vu.main(post_run=post_run)
else:
    vu.main()
