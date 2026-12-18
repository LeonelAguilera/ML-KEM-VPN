#!/usr/bin/env python3
"""
K-PKE golden model (FIPS 203, Algorithms 13-15).

Two implementations:
  * fips_*  : direct transcription of the FIPS 203 pseudocode
  * hw_*    : the exact schedule used by the VHDL in FPGA/hdl/K_PKE
              (A_hat sampled on the fly, nonce order, transposes, byte
              offsets, s_hat decoded back from dk, t_hat decoded from ek)

Running this file checks, for k = 2, 3, 4 and random seeds, that
  hw_* == fips_*  byte for byte, and  Decrypt(dk, Encrypt(ek, m, r)) == m.

The fips_* functions can also generate stimulus / expected values for
VHDL testbenches (dump(...) prints intermediate values).

Usage: python3 kpke_model.py
"""
import hashlib
import os

Q, N = 3329, 256
PARAMS = {2: dict(eta1=3, eta2=2, du=10, dv=4),
          3: dict(eta1=2, eta2=2, du=10, dv=4),
          4: dict(eta1=2, eta2=2, du=11, dv=5)}


# ------------------------------------------------------------------ primitives
def brv7(i):
    return int(f"{i:07b}"[::-1], 2)


ZETA = [pow(17, brv7(i), Q) for i in range(128)]
GAMMA = [pow(17, 2 * brv7(i) + 1, Q) for i in range(128)]


def bytes_to_bits(b):
    return [(byte >> j) & 1 for byte in b for j in range(8)]


def bits_to_bytes(bits):
    return bytes(sum(bits[8 * i + j] << j for j in range(8)) for i in range(len(bits) // 8))


def byte_encode(f, d):
    return bits_to_bytes([(a >> j) & 1 for a in f for j in range(d)])


def byte_decode(b, d):
    bits, m = bytes_to_bits(b), (Q if d == 12 else 1 << d)
    return [sum(bits[i * d + j] << j for j in range(d)) % m for i in range(N)]


def compress(x, d):
    return [((a << d) + Q // 2) // Q % (1 << d) for a in x]   # round(2^d / q * x) mod 2^d


def decompress(y, d):
    return [(a * Q + (1 << (d - 1))) >> d for a in y]         # round(q / 2^d * y)


def G(c):
    h = hashlib.sha3_512(c).digest()
    return h[:32], h[32:]


def PRF(eta, s, b):
    return hashlib.shake_256(s + bytes([b])).digest(64 * eta)


def sample_ntt(b34):
    stream = hashlib.shake_128(b34).digest(3 * 1024)   # plenty: rejection rate ~19 %
    a, pos = [], 0
    while len(a) < N:
        c0, c1, c2 = stream[pos:pos + 3]
        pos += 3
        d1 = c0 + 256 * (c1 % 16)
        d2 = c1 // 16 + 16 * c2
        if d1 < Q:
            a.append(d1)
        if d2 < Q and len(a) < N:
            a.append(d2)
    return a


def sample_poly_cbd(b, eta):
    bits = bytes_to_bits(b)
    out = []
    for i in range(N):
        x = sum(bits[2 * i * eta + j] for j in range(eta))
        y = sum(bits[2 * i * eta + eta + j] for j in range(eta))
        out.append((x - y) % Q)
    return out


def ntt(f):
    f, i, ln = f[:], 1, 128
    while ln >= 2:
        for start in range(0, N, 2 * ln):
            z = ZETA[i]
            i += 1
            for j in range(start, start + ln):
                t = z * f[j + ln] % Q
                f[j + ln] = (f[j] - t) % Q
                f[j] = (f[j] + t) % Q
        ln //= 2
    return f


def ntt_inv(f):
    f, i, ln = f[:], 127, 2
    while ln <= 128:
        for start in range(0, N, 2 * ln):
            z = ZETA[i]
            i -= 1
            for j in range(start, start + ln):
                t = f[j]
                f[j] = (t + f[j + ln]) % Q
                f[j + ln] = z * (f[j + ln] - t) % Q
        ln *= 2
    return [a * 3303 % Q for a in f]


def multiply_ntts(f, g):
    h = [0] * N
    for i in range(128):
        a0, a1, b0, b1 = f[2 * i], f[2 * i + 1], g[2 * i], g[2 * i + 1]
        h[2 * i] = (a0 * b0 + a1 * b1 * GAMMA[i]) % Q
        h[2 * i + 1] = (a0 * b1 + a1 * b0) % Q
    return h


def padd(a, b):
    return [(x + y) % Q for x, y in zip(a, b)]


def psub(a, b):
    return [(x - y) % Q for x, y in zip(a, b)]


# ------------------------------------------------------- FIPS 203 transcription
def fips_keygen(d, k):
    p = PARAMS[k]
    rho, sigma = G(d + bytes([k]))
    n = 0
    A = [[sample_ntt(rho + bytes([j, i])) for j in range(k)] for i in range(k)]
    s, e = [], []
    for i in range(k):
        s.append(sample_poly_cbd(PRF(p["eta1"], sigma, n), p["eta1"])); n += 1
    for i in range(k):
        e.append(sample_poly_cbd(PRF(p["eta1"], sigma, n), p["eta1"])); n += 1
    s_hat = [ntt(x) for x in s]
    e_hat = [ntt(x) for x in e]
    t_hat = []
    for i in range(k):
        acc = [0] * N
        for j in range(k):
            acc = padd(acc, multiply_ntts(A[i][j], s_hat[j]))
        t_hat.append(padd(acc, e_hat[i]))
    ek = b"".join(byte_encode(t, 12) for t in t_hat) + rho
    dk = b"".join(byte_encode(x, 12) for x in s_hat)
    return ek, dk


def fips_encrypt(ek, m, r, k):
    p = PARAMS[k]
    n = 0
    t_hat = [byte_decode(ek[384 * i:384 * (i + 1)], 12) for i in range(k)]
    rho = ek[384 * k:384 * k + 32]
    A = [[sample_ntt(rho + bytes([j, i])) for j in range(k)] for i in range(k)]
    y, e1 = [], []
    for i in range(k):
        y.append(sample_poly_cbd(PRF(p["eta1"], r, n), p["eta1"])); n += 1
    for i in range(k):
        e1.append(sample_poly_cbd(PRF(p["eta2"], r, n), p["eta2"])); n += 1
    e2 = sample_poly_cbd(PRF(p["eta2"], r, n), p["eta2"])
    y_hat = [ntt(x) for x in y]
    u = []
    for i in range(k):
        acc = [0] * N
        for j in range(k):
            acc = padd(acc, multiply_ntts(A[j][i], y_hat[j]))     # A_hat^T
        u.append(padd(ntt_inv(acc), e1[i]))
    mu = decompress(byte_decode(m, 1), 1)
    acc = [0] * N
    for j in range(k):
        acc = padd(acc, multiply_ntts(t_hat[j], y_hat[j]))
    v = padd(padd(ntt_inv(acc), e2), mu)
    c1 = b"".join(byte_encode(compress(x, p["du"]), p["du"]) for x in u)
    c2 = byte_encode(compress(v, p["dv"]), p["dv"])
    return c1 + c2


def fips_decrypt(dk, c, k):
    p = PARAMS[k]
    du, dv = p["du"], p["dv"]
    c1, c2 = c[:32 * du * k], c[32 * du * k:32 * (du * k + dv)]
    u = [decompress(byte_decode(c1[32 * du * i:32 * du * (i + 1)], du), du) for i in range(k)]
    v = decompress(byte_decode(c2, dv), dv)
    s_hat = [byte_decode(dk[384 * i:384 * (i + 1)], 12) for i in range(k)]
    acc = [0] * N
    for i in range(k):
        acc = padd(acc, multiply_ntts(s_hat[i], ntt(u[i])))
    w = psub(v, ntt_inv(acc))
    return byte_encode(compress(w, 1), 1)


# ------------------------------------------------- schedule used by the VHDL
# Buffers are max-size (k = 4) like the VHDL ports; unused bytes stay zero.
C_MAX, EK_MAX, DK_MAX = 1568, 1568, 1536


def hw_keygen(d, k):
    p = PARAMS[k]
    ek_reg, dk_reg = bytearray(EK_MAX), bytearray(DK_MAX)
    digest = hashlib.sha3_512(d + bytes([k])).digest()          # g_wait
    rho, sigma = digest[0:32], digest[32:64]
    for j in range(k):                                          # s_prf_wait / s_store
        s_hat_j = ntt(sample_poly_cbd(PRF(p["eta1"], sigma, j), p["eta1"]))
        dk_reg[384 * j:384 * j + 384] = byte_encode(s_hat_j, 12)
    for i in range(k):
        acc = [0] * N
        for j in range(k):                                      # a_arm / a_wait / a_mac
            a = sample_ntt(rho + bytes([j, i]))                 # sn_b = rho & j & i
            s_hat_j = byte_decode(bytes(dk_reg[384 * j:384 * j + 384]), 12)
            acc = padd(acc, multiply_ntts(a, s_hat_j))
        e_hat = ntt(sample_poly_cbd(PRF(p["eta1"], sigma, k + i), p["eta1"]))  # h_nonce = k + i
        acc = padd(acc, e_hat)                                  # e_add
        ek_reg[384 * i:384 * i + 384] = byte_encode(acc, 12)    # t_pack
    ek_reg[384 * k:384 * k + 32] = rho
    return bytes(ek_reg), bytes(dk_reg)


def hw_encrypt(ek, m, r, k):
    p = PARAMS[k]
    du = 11 if k == 4 else 10
    dv = 5 if k == 4 else 4
    eta1 = 3 if k == 2 else 2
    c_reg = bytearray(C_MAX)
    rho = ek[{2: 768, 3: 1152, 4: 1536}[k]:][:32]
    y_hat = [ntt(sample_poly_cbd(PRF(eta1, r, j), eta1)) for j in range(k)]   # h_nonce = j
    for i in range(k):
        acc = [0] * N
        for j in range(k):
            a = sample_ntt(rho + bytes([i, j]))                 # sn_b = rho & i & j
            acc = padd(acc, multiply_ntts(a, y_hat[j]))
        acc = ntt_inv(acc)                                      # u_intt
        e1 = sample_poly_cbd(PRF(2, r, k + i), 2)               # h_nonce = k + i, cbd2_out
        acc = padd(acc, e1)
        off = 352 * i if du == 11 else 320 * i                  # u_pack
        c_reg[off:off + 32 * du] = byte_encode(compress(acc, du), du)
    acc = [0] * N
    for j in range(k):                                          # v_mac
        t_hat_j = byte_decode(ek[384 * j:384 * j + 384], 12)
        acc = padd(acc, multiply_ntts(t_hat_j, y_hat[j]))
    acc = ntt_inv(acc)
    acc = padd(acc, sample_poly_cbd(PRF(2, r, 2 * k), 2))       # h_nonce = 2k
    acc = padd(acc, decompress(byte_decode(m, 1), 1))           # v_add_mu
    off = {2: 640, 3: 960, 4: 1408}[k]                          # v_pack
    c_reg[off:off + 32 * dv] = byte_encode(compress(acc, dv), dv)
    return bytes(c_reg)


def hw_decrypt(dk, c, k):
    du = 11 if k == 4 else 10
    dv = 5 if k == 4 else 4
    s_hat, u = [None] * 4, [None] * 4
    for i in range(k):                                          # DECODE_SK
        s_hat[i] = byte_decode(dk[384 * i:384 * i + 384], 12)
    for i in range(k):                                          # DECODE_U (c_select)
        off = 352 * i if k == 4 else 320 * i
        u[i] = decompress(byte_decode(c[off:off + 32 * du], du), du)
    off = {2: 640, 3: 960, 4: 1408}[k]                          # DECODE_V
    v = decompress(byte_decode(c[off:off + 32 * dv], dv), dv)
    acc = [0] * N                                               # CLEAR_ACC
    for i in range(k):
        u[i] = ntt(u[i])                                        # NTT_U
        acc = padd(acc, multiply_ntts(s_hat[i], u[i]))          # MUL_ACC
    acc = ntt_inv(acc)                                          # INTT_ACC
    acc = psub(v, acc)                                          # SUBTRACT_V
    return byte_encode(compress(acc, 1), 1)                     # PACK_MSG


# ------------------------------------------------------------------- checks
def main():
    sizes = {2: (800, 768, 768), 3: (1184, 1152, 1088), 4: (1568, 1536, 1568)}
    trials = 3
    for k in (2, 3, 4):
        ek_len, dk_len, c_len = sizes[k]
        for _ in range(trials):
            d, m, r = os.urandom(32), os.urandom(32), os.urandom(32)

            ek, dk = fips_keygen(d, k)
            assert (len(ek), len(dk)) == (ek_len, dk_len)
            ek_hw, dk_hw = hw_keygen(d, k)
            assert ek_hw[:ek_len] == ek and dk_hw[:dk_len] == dk, "keygen schedule differs"
            assert not any(ek_hw[ek_len:]) and not any(dk_hw[dk_len:])

            c = fips_encrypt(ek, m, r, k)
            assert len(c) == c_len
            c_hw = hw_encrypt(ek_hw, m, r, k)
            assert c_hw[:c_len] == c, "encrypt schedule differs"
            assert not any(c_hw[c_len:])

            assert fips_decrypt(dk, c, k) == m, "FIPS round trip failed"
            assert hw_decrypt(dk_hw, c_hw, k) == m, "hardware-schedule round trip failed"
        print(f"k = {k}: keygen, encrypt, decrypt schedules match FIPS 203 "
              f"and round trip holds ({trials} random seeds)")


if __name__ == "__main__":
    main()
