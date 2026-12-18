#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# Generates the test vectors for the K-PKE testbenches (FIPS 203, Algorithms 13-15).
# author: Melih
#
# Writes, in the same format as testbenches/general_algorithms/ntt.txt
# (fields separated by ";", values inside a field by ",", all decimal):
#
#   testbenches/K_PKE/kpke_decrypt.txt : k ; dk bytes ; ciphertext bytes ; expected m bytes
#   testbenches/K_PKE/kpke_encrypt.txt : k ; ek bytes ; m bytes ; r bytes ; expected ciphertext bytes
#   testbenches/K_PKE/kpke_keygen.txt  : k ; d bytes ; expected ek bytes ; expected dk bytes
#
# Byte i of each list is FIPS byte i, i.e. index i of the (N-1 DOWNTO 0) arrays.
# Only the bytes used for that k are listed; the testbench fills the rest with 0.
#
# The values come from kpke_model.py, a transcription of FIPS 203 that was checked
# against the "cryptography" library (ML-KEM-768/1024) with cross-checking scripts.
#
# Usage: python3 gen_kpke_vectors.py [vectors per k, default 2]

import os
import random
import sys
from os.path import join, dirname, abspath

from kpke_model import fips_keygen, fips_encrypt, fips_decrypt

root = dirname(dirname(dirname(abspath(__file__))))          # -> FPGA
out_dir = join(root, "testbenches", "K_PKE")

SEED = 203                                                  # fixed: same files every run


def field(data):
    return ", ".join(str(x) for x in data)


def main():
    per_k = int(sys.argv[1]) if len(sys.argv) > 1 else 2
    rng = random.Random(SEED)
    rand32 = lambda: bytes(rng.randrange(256) for _ in range(32))

    dec_lines, enc_lines, kg_lines = [], [], []
    for k in (2, 3, 4):
        for _ in range(per_k):
            d, m, r = rand32(), rand32(), rand32()
            ek, dk = fips_keygen(d, k)
            c = fips_encrypt(ek, m, r, k)
            assert fips_decrypt(dk, c, k) == m                  # round trip
            dec_lines.append(f"{k}; {field(dk)}; {field(c)}; {field(m)}")
            enc_lines.append(f"{k}; {field(ek)}; {field(m)}; {field(r)}; {field(c)}")
            kg_lines.append(f"{k}; {field(d)}; {field(ek)}; {field(dk)}")

    os.makedirs(out_dir, exist_ok=True)
    for name, lines in (("kpke_decrypt.txt", dec_lines), ("kpke_encrypt.txt", enc_lines),
                        ("kpke_keygen.txt", kg_lines)):
        with open(join(out_dir, name), "w") as f:
            f.write("\n".join(lines) + "\n")
        print(f"wrote {join(out_dir, name)}: {len(lines)} vectors")


if __name__ == "__main__":
    main()
