LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;
USE work.mlkem_types_pkg.ALL;
USE work.kpke_types_pks.ALL;
USE work.keccak_types_pkg.ALL;

-- K-PKE.Encrypt (FIPS 203, Algorithm 14)
-- Byte arrays are (N-1 DOWNTO 0) with FIPS byte i at index i (team convention),
-- so in a concatenation the LAST FIPS byte comes FIRST:  r || N  is  N & r.
-- Buffers are sized for k = 4; smaller k uses only the low bytes.
-- k is sampled at start; ek, m and r must stay stable until done.
--
-- Schedule (one FSM, shared datapath):
--   1. for j: y_hat[j] = NTT(CBD_eta1(PRF(r, j)))
--   2. for i: acc = sum_j SampleNTT(rho||i||j) x y_hat[j]        (= A_hat^T)
--             u_i = NTT^-1(acc) + CBD_eta2(PRF(r, k+i))
--             c1[i] = ByteEncode_du(Compress_du(u_i))
--   3. acc = sum_j t_hat[j] x y_hat[j]
--      v   = NTT^-1(acc) + CBD_eta2(PRF(r, 2k)) + Decompress_1(ByteDecode_1(m))
--      c2  = ByteEncode_dv(Compress_dv(v))
-- A_hat is never stored: each entry is sampled when it is used.
-- t_hat[j] is decoded straight from ek when it is used.

ENTITY kpke_encrypt IS
    PORT(
        clk   : IN STD_LOGIC;
        start : IN STD_LOGIC;
        k     : IN INTEGER RANGE 2 TO 4;

        ek : IN byte_array_t(KPKE_EK_MAX_BYTES - 1 DOWNTO 0);   -- 384*k + 32 bytes used
        m  : IN byte_array_t(KPKE_SEED_BYTES - 1 DOWNTO 0);
        r  : IN byte_array_t(KPKE_SEED_BYTES - 1 DOWNTO 0);

        ciphertext : OUT byte_array_t(KPKE_C_MAX_BYTES - 1 DOWNTO 0);  -- 32*(du*k + dv) bytes used

        done : OUT STD_LOGIC
    );
END ENTITY kpke_encrypt;

ARCHITECTURE rtl OF kpke_encrypt IS

    TYPE state_t IS (
        idle,
        y_prf_wait, y_ntt,                                  -- step 1
        a_arm, a_wait, a_mac,                               -- step 2, A_hat^T x y_hat
        u_intt, e1_prf_wait, u_add_e1, u_pack,              -- step 2, u and c1
        v_mac, v_intt, e2_prf_wait, v_add_e2, v_add_mu,     -- step 3
        v_pack,
        finish
    );
    SIGNAL state : state_t := idle;

    SIGNAL k_reg   : INTEGER RANGE 2 TO 4 := 2;
    SIGNAL i_cnt   : INTEGER RANGE 0 TO 3 := 0;
    SIGNAL j_cnt   : INTEGER RANGE 0 TO 3 := 0;

    -- storage
    SIGNAL rho   : byte_array_t(31 DOWNTO 0) := (OTHERS => (OTHERS => '0'));
    SIGNAL y_hat : poly_vec_t;
    SIGNAL acc   : poly_t := POLY_ZERO;
    SIGNAL c_reg : byte_array_t(KPKE_C_MAX_BYTES - 1 DOWNTO 0) := (OTHERS => (OTHERS => '0'));

    -- PRF
    SIGNAL h_start  : STD_LOGIC := '0';
    SIGNAL h_done   : STD_LOGIC := '0';
    SIGNAL h_nonce  : INTEGER RANGE 0 TO 8 := 0;
    SIGNAL h_msg    : byte_array_t(32 DOWNTO 0);
    SIGNAL kc_data_in : byte_array_t(33 DOWNTO 0);      -- h_msg + one unused byte, see below
    SIGNAL h_digest : byte_array_t(191 DOWNTO 0) := (OTHERS => (OTHERS => '0'));

    -- keccak (PRF) handshake
    TYPE prf_state_t IS (prf_idle, prf_wait_free, prf_reset, prf_absorb, prf_squeeze);
    SIGNAL prf_state    : prf_state_t := prf_idle;
    SIGNAL kc_reset     : STD_LOGIC := '0';
    SIGNAL kc_absorb    : STD_LOGIC := '0';
    SIGNAL kc_squeeze   : STD_LOGIC := '0';
    SIGNAL kc_next_in   : STD_LOGIC;
    SIGNAL kc_out_ready : STD_LOGIC;
    SIGNAL kc_busy      : STD_LOGIC;
    SIGNAL kc_data_out  : byte_array_t(191 DOWNTO 0);
    SIGNAL cbd2_in  : byte_array_t(64*2 - 1 DOWNTO 0);
    SIGNAL cbd3_in  : byte_array_t(64*3 - 1 DOWNTO 0);
    SIGNAL cbd2_out, cbd3_out, cbd_eta1 : poly_t;

    -- SampleNTT
    SIGNAL sn_start : STD_LOGIC := '0';
    SIGNAL sn_done  : STD_LOGIC;
    SIGNAL sn_b     : byte_array_t(33 DOWNTO 0);
    SIGNAL sn_a     : poly_t;

    -- shared arithmetic
    SIGNAL ntt_out, intt_out : poly_t;
    SIGNAL ek_sel            : byte_array_t(32*12 - 1 DOWNTO 0);
    SIGNAL y_sel, t_hat_j    : poly_t;
    SIGNAL mul_a, mul_out    : poly_t;
    SIGNAL as_b, as_r        : poly_t;

    -- mu = Decompress_1(ByteDecode_1(m))
    SIGNAL m_dec, mu : poly_t;

    -- packing
    SIGNAL u_cmp10, u_cmp11, v_cmp4, v_cmp5 : poly_t;
    SIGNAL u_enc10 : byte_array_t(32*10 - 1 DOWNTO 0);
    SIGNAL u_enc11 : byte_array_t(32*11 - 1 DOWNTO 0);
    SIGNAL v_enc4  : byte_array_t(32*4 - 1 DOWNTO 0);
    SIGNAL v_enc5  : byte_array_t(32*5 - 1 DOWNTO 0);

BEGIN

    -- PRF_eta(r, N) and SamplePolyCBD

    --   The FSM pulses h_start; h_done pulses when h_digest is valid.
    --   One squeeze of 192 bytes: PRF_3 uses all of it, PRF_2 the first 128.
    --   keccak ends the absorb only when in_len < data_in_size, so data_in_size is 34
    --   and in_len 33: one absorb cycle carries the whole message and ends it.
    --   mode is fixed (mode_prf), so it is already set before each reset.
    --   keccak(dummy) as in sample_ntt, while "behavioral" is not finished:
    --   remove "(dummy)" when the real keccak works.
    h_msg      <= to_byte(h_nonce) & r;                     -- r || N: N is byte 32
    kc_data_in <= BYTE_ZERO & h_msg;                        -- byte 33 unused (in_len = 33)

    prf_i : ENTITY work.keccak(dummy)
        GENERIC MAP (data_in_size => 34, data_out_size => 192)
        PORT MAP (
            clk       => clk,
            reset     => kc_reset,
            mode      => mode_prf,
            data_in   => kc_data_in,
            in_len    => 33,
            absorb    => kc_absorb,
            squeeze   => kc_squeeze,
            data_out  => kc_data_out,
            next_in   => kc_next_in,
            out_ready => kc_out_ready,
            busy      => kc_busy
        );

    -- keccak handshake, as in sample_ntt: reset, hold absorb until next_in,
    -- then hold squeeze until out_ready and keep the output
    prf_ctrl : PROCESS (clk)
    BEGIN
        IF rising_edge(clk) THEN
            h_done   <= '0';
            kc_reset <= '0';
            CASE prf_state IS
                WHEN prf_idle =>
                    IF h_start = '1' THEN
                        prf_state <= prf_wait_free;
                    END IF;
                WHEN prf_wait_free =>
                    IF kc_busy = '0' THEN
                        kc_reset  <= '1';                   -- new PRF call: reset the sponge
                        prf_state <= prf_reset;
                    END IF;
                WHEN prf_reset =>
                    kc_absorb <= '1';
                    prf_state <= prf_absorb;
                WHEN prf_absorb =>
                    IF kc_next_in = '1' THEN                -- absorb accepted
                        kc_absorb  <= '0';
                        kc_squeeze <= '1';
                        prf_state  <= prf_squeeze;
                    END IF;
                WHEN prf_squeeze =>
                    IF kc_out_ready = '1' THEN              -- output valid
                        kc_squeeze <= '0';
                        h_digest   <= kc_data_out;
                        h_done     <= '1';
                        prf_state  <= prf_idle;
                    END IF;
            END CASE;
        END IF;
    END PROCESS prf_ctrl;

    -- PRF_2 = first 128 bytes, PRF_3 = all 192 bytes of the squeeze
    cbd2_in <= h_digest(127 DOWNTO 0);
    cbd3_in <= h_digest(191 DOWNTO 0);

    cbd2_i : ENTITY work.sample_poly_cbd GENERIC MAP (eta => 2) PORT MAP (b => cbd2_in, f => cbd2_out);
    cbd3_i : ENTITY work.sample_poly_cbd GENERIC MAP (eta => 3) PORT MAP (b => cbd3_in, f => cbd3_out);

    cbd_eta1 <= cbd3_out WHEN k_reg = 2 ELSE cbd2_out;     -- eta2 is always 2 -> cbd2_out

    -- SampleNTT(rho || i || j) = A_hat[j, i] = A_hat^T[i, j]
    sn_b <= to_byte(j_cnt) & to_byte(i_cnt) & rho;         -- byte 32 = i, byte 33 = j

    sample_i : ENTITY work.sample_ntt
        PORT MAP (
            clk   => clk,
            reset => '0',
            start => sn_start,
            b     => sn_b,
            a     => sn_a,
            busy  => OPEN,
            done  => sn_done
        );

    -- Shared arithmetic
    ntt_i  : ENTITY work.ntt     PORT MAP (f => cbd_eta1, fp => ntt_out);
    intt_i : ENTITY work.ntt_inv PORT MAP (f => acc,      fp => intt_out);

    -- t_hat[j] = ByteDecode_12(ek[384*j .. 384*j + 383])
    ek_select : PROCESS (ek, j_cnt)
    BEGIN
        ek_sel <= ek(383 DOWNTO 0);
        FOR jj IN 1 TO 3 LOOP
            IF j_cnt = jj THEN
                ek_sel <= ek(384*jj + 383 DOWNTO 384*jj);
            END IF;
        END LOOP;
    END PROCESS ek_select;

    -- byte_decode only accepts d = 0..11 (generic range), ByteDecode_12 needs d = 12
    dec_t : ENTITY work.byte_decode GENERIC MAP (d => 12) PORT MAP (b => ek_sel, f => t_hat_j);

    y_sel <= y_hat(j_cnt);
    mul_a <= sn_a WHEN state = a_mac ELSE t_hat_j;

    mul_i : ENTITY work.multiply_ntts PORT MAP (f => mul_a, g => y_sel, h => mul_out);

    -- every addition in Encrypt is acc + something
    WITH state SELECT as_b <=
        mul_out  WHEN a_mac | v_mac,
        cbd2_out WHEN u_add_e1 | v_add_e2,
        mu       WHEN OTHERS;                               -- v_add_mu

    addsub : FOR n IN 0 TO MLKEM_N - 1 GENERATE              -- "+" from mlkem_types_pkg
        as_r(n) <= acc(n) + as_b(n);
    END GENERATE addsub;

    dec_m : ENTITY work.byte_decode GENERIC MAP (d => 1) PORT MAP (b => m, f => m_dec);
    dcp_m : ENTITY work.decompress  GENERIC MAP (d => 1) PORT MAP (y => m_dec, decomp => mu);

    -- Compress + ByteEncode of acc, both du/dv variants

    cmp_u10 : ENTITY work.compress    GENERIC MAP (d => 10) PORT MAP (x => acc, comp => u_cmp10);
    cmp_u11 : ENTITY work.compress    GENERIC MAP (d => 11) PORT MAP (x => acc, comp => u_cmp11);
    enc_u10 : ENTITY work.byte_encode GENERIC MAP (d => 10) PORT MAP (f => u_cmp10, b => u_enc10);
    enc_u11 : ENTITY work.byte_encode GENERIC MAP (d => 11) PORT MAP (f => u_cmp11, b => u_enc11);

    cmp_v4  : ENTITY work.compress    GENERIC MAP (d => 4)  PORT MAP (x => acc, comp => v_cmp4);
    cmp_v5  : ENTITY work.compress    GENERIC MAP (d => 5)  PORT MAP (x => acc, comp => v_cmp5);
    enc_v4  : ENTITY work.byte_encode GENERIC MAP (d => 4)  PORT MAP (f => v_cmp4, b => v_enc4);
    enc_v5  : ENTITY work.byte_encode GENERIC MAP (d => 5)  PORT MAP (f => v_cmp5, b => v_enc5);

    -- FSM
    fsm : PROCESS (clk)
    BEGIN
        IF rising_edge(clk) THEN
            done     <= '0';
            h_start  <= '0';
            sn_start <= '0';

            CASE state IS

                WHEN idle =>
                    IF start = '1' THEN
                        k_reg <= k;
                        CASE k IS                           -- rho = ek[384k .. 384k + 31]
                            WHEN 2      => rho <= ek(799  DOWNTO 768);
                            WHEN 3      => rho <= ek(1183 DOWNTO 1152);
                            WHEN OTHERS => rho <= ek(1567 DOWNTO 1536);
                        END CASE;
                        c_reg   <= (OTHERS => (OTHERS => '0'));
                        i_cnt   <= 0;
                        j_cnt   <= 0;
                        h_nonce <= 0;                       -- y[0] = CBD(PRF(r, 0))
                        h_start <= '1';
                        state   <= y_prf_wait;
                    END IF;

                -- 1. y_hat[j] = NTT(CBD_eta1(PRF(r, j)))
                WHEN y_prf_wait =>
                    IF h_done = '1' THEN
                        state <= y_ntt;
                    END IF;

                WHEN y_ntt =>
                    y_hat(j_cnt) <= ntt_out;
                    IF j_cnt = k_reg - 1 THEN
                        j_cnt    <= 0;
                        acc      <= POLY_ZERO;
                        sn_start <= '1';                    -- A_hat^T[0, 0]
                        state    <= a_arm;
                    ELSE
                        j_cnt   <= j_cnt + 1;
                        h_nonce <= j_cnt + 1;
                        h_start <= '1';
                        state   <= y_prf_wait;
                    END IF;

                -- 2. acc = sum_j A_hat^T[i, j] x y_hat[j]
                WHEN a_arm =>                               -- sample_ntt clears its old done here
                    state <= a_wait;

                WHEN a_wait =>
                    IF sn_done = '1' THEN
                        state <= a_mac;
                    END IF;

                WHEN a_mac =>
                    acc <= as_r;
                    IF j_cnt = k_reg - 1 THEN
                        j_cnt <= 0;
                        state <= u_intt;
                    ELSE
                        j_cnt    <= j_cnt + 1;
                        sn_start <= '1';
                        state    <= a_arm;
                    END IF;

                -- u_i = NTT^-1(acc) + e1[i],  e1[i] = CBD_eta2(PRF(r, k + i))
                WHEN u_intt =>
                    acc     <= intt_out;
                    h_nonce <= k_reg + i_cnt;
                    h_start <= '1';
                    state   <= e1_prf_wait;

                WHEN e1_prf_wait =>
                    IF h_done = '1' THEN
                        state <= u_add_e1;
                    END IF;

                WHEN u_add_e1 =>
                    acc   <= as_r;
                    state <= u_pack;

                -- c1[i] = ByteEncode_du(Compress_du(u_i)) at offset 32*du*i
                WHEN u_pack =>
                    FOR ii IN 0 TO 3 LOOP
                        IF i_cnt = ii THEN
                            IF k_reg = 4 THEN
                                c_reg(352*ii + 351 DOWNTO 352*ii) <= u_enc11;
                            ELSE
                                c_reg(320*ii + 319 DOWNTO 320*ii) <= u_enc10;
                            END IF;
                        END IF;
                    END LOOP;
                    acc <= POLY_ZERO;
                    IF i_cnt = k_reg - 1 THEN
                        state <= v_mac;                     -- j_cnt is already 0
                    ELSE
                        i_cnt    <= i_cnt + 1;
                        sn_start <= '1';
                        state    <= a_arm;
                    END IF;

                -- 3. acc = sum_j t_hat[j] x y_hat[j]
                WHEN v_mac =>
                    acc <= as_r;
                    IF j_cnt = k_reg - 1 THEN
                        state <= v_intt;
                    ELSE
                        j_cnt <= j_cnt + 1;
                    END IF;

                -- v = NTT^-1(acc) + e2 + mu,  e2 = CBD_eta2(PRF(r, 2k))
                WHEN v_intt =>
                    acc     <= intt_out;
                    h_nonce <= 2 * k_reg;
                    h_start <= '1';
                    state   <= e2_prf_wait;

                WHEN e2_prf_wait =>
                    IF h_done = '1' THEN
                        state <= v_add_e2;
                    END IF;

                WHEN v_add_e2 =>
                    acc   <= as_r;
                    state <= v_add_mu;

                WHEN v_add_mu =>
                    acc   <= as_r;
                    state <= v_pack;

                -- c2 = ByteEncode_dv(Compress_dv(v)) at offset 32*du*k
                WHEN v_pack =>
                    CASE k_reg IS
                        WHEN 2      => c_reg(767  DOWNTO 640)  <= v_enc4;
                        WHEN 3      => c_reg(1087 DOWNTO 960)  <= v_enc4;
                        WHEN OTHERS => c_reg(1567 DOWNTO 1408) <= v_enc5;
                    END CASE;
                    state <= finish;

                WHEN finish =>
                    done  <= '1';
                    state <= idle;

            END CASE;
        END IF;
    END PROCESS fsm;

    ciphertext <= c_reg;

END ARCHITECTURE rtl;