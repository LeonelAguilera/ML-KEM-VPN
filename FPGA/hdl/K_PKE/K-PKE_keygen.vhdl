LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;
USE work.mlkem_types_pkg.ALL;
USE work.kpke_types_pks.ALL;
USE work.keccak_types_pkg.ALL;

-- K-PKE.KeyGen (FIPS 203, Algorithm 13)
-- Byte arrays are (N-1 DOWNTO 0) with FIPS byte i at index i (team convention),
-- so in a concatenation the LAST FIPS byte comes FIRST:  d || k  is  k & d.
-- Buffers are sized for k = 4; smaller k uses only the low bytes.
-- k is sampled at start; d must stay stable until done.
--
-- Schedule (one FSM, shared datapath):
--   1. (rho, sigma) = G(d || k)
--   2. for j: s_hat[j] = NTT(CBD_eta1(PRF(sigma, j)))           -> kept in s_hat
--             dk[j]    = ByteEncode_12(s_hat[j])
--   3. for i: acc = sum_j SampleNTT(rho||j||i) x s_hat[j]       (= A_hat)
--             acc = acc + NTT(CBD_eta1(PRF(sigma, k+i)))        (+ e_hat[i])
--             ek[i] = ByteEncode_12(acc)                         (= t_hat[i])
--   4. ek[384k ..] = rho
-- A_hat is never stored: each entry is sampled when it is used.

ENTITY kpke_keygen IS
    PORT(
        clk   : IN STD_LOGIC;
        start : IN STD_LOGIC;
        k     : IN INTEGER RANGE 2 TO 4;

        d : IN byte_array_t(KPKE_SEED_BYTES - 1 DOWNTO 0);

        ek : OUT byte_array_t(KPKE_EK_MAX_BYTES - 1 DOWNTO 0);  -- 384*k + 32 bytes used
        dk : OUT byte_array_t(KPKE_DK_MAX_BYTES - 1 DOWNTO 0);  -- 384*k bytes used

        done : OUT STD_LOGIC
    );
END ENTITY kpke_keygen;

ARCHITECTURE rtl OF kpke_keygen IS

    TYPE state_t IS (
        idle,
        g_wait,                     -- 1
        s_prf_wait, s_store,        -- 2
        a_arm, a_wait, a_mac,       -- 3, A_hat x s_hat
        e_prf_wait, e_add, t_pack,  -- 3, + e_hat, pack (and rho at the end)
        finish
    );
    SIGNAL state : state_t := idle;

    SIGNAL k_reg : INTEGER RANGE 2 TO 4 := 2;
    SIGNAL i_cnt : INTEGER RANGE 0 TO 3 := 0;
    SIGNAL j_cnt : INTEGER RANGE 0 TO 3 := 0;

    -- storage
    SIGNAL rho    : byte_array_t(31 DOWNTO 0) := (OTHERS => (OTHERS => '0'));
    SIGNAL sigma  : byte_array_t(31 DOWNTO 0) := (OTHERS => (OTHERS => '0'));
    SIGNAL s_hat  : poly_vec_t;
    SIGNAL acc    : poly_t := POLY_ZERO;
    SIGNAL ek_reg : byte_array_t(KPKE_EK_MAX_BYTES - 1 DOWNTO 0) := (OTHERS => (OTHERS => '0'));
    SIGNAL dk_reg : byte_array_t(KPKE_DK_MAX_BYTES - 1 DOWNTO 0) := (OTHERS => (OTHERS => '0'));

    -- G and PRF (one keccak unit, mode switched between calls)
    SIGNAL h_start    : STD_LOGIC := '0';
    SIGNAL h_done     : STD_LOGIC := '0';
    SIGNAL h_mode     : keccac_mode_t := mode_g;
    SIGNAL h_nonce    : INTEGER RANGE 0 TO 7 := 0;
    SIGNAL h_msg      : byte_array_t(32 DOWNTO 0);
    SIGNAL kc_data_in : byte_array_t(33 DOWNTO 0);      -- h_msg + one unused byte, see below
    SIGNAL h_digest   : byte_array_t(191 DOWNTO 0) := (OTHERS => (OTHERS => '0'));

    -- keccak handshake
    TYPE hash_state_t IS (hash_idle, hash_start, hash_reset, hash_absorb, hash_squeeze);
    SIGNAL hash_state   : hash_state_t := hash_idle;
    SIGNAL kc_reset     : STD_LOGIC := '0';
    SIGNAL kc_absorb    : STD_LOGIC := '0';
    SIGNAL kc_squeeze   : STD_LOGIC := '0';
    SIGNAL kc_next_in   : STD_LOGIC;
    SIGNAL kc_out_ready : STD_LOGIC;
    SIGNAL kc_data_out  : byte_array_t(191 DOWNTO 0);

    -- SamplePolyCBD
    SIGNAL cbd2_in  : byte_array_t(64*2 - 1 DOWNTO 0);
    SIGNAL cbd3_in  : byte_array_t(64*3 - 1 DOWNTO 0);
    SIGNAL cbd2_out, cbd3_out, cbd_eta1 : poly_t;

    -- SampleNTT
    SIGNAL sn_start : STD_LOGIC := '0';
    SIGNAL sn_done  : STD_LOGIC;
    SIGNAL sn_b     : byte_array_t(33 DOWNTO 0);
    SIGNAL sn_a     : poly_t;

    -- shared arithmetic
    SIGNAL ntt_out    : poly_t;
    SIGNAL s_sel      : poly_t;
    SIGNAL mul_out    : poly_t;
    SIGNAL as_b, as_r : poly_t;
    SIGNAL enc12_in   : poly_t;
    SIGNAL enc12_out  : byte_array_t(32*12 - 1 DOWNTO 0);

BEGIN

    -----------------------------------------------------------
    -- G(d || k) and PRF_eta1(sigma, N) on the team's keccak unit
    -----------------------------------------------------------
    --   The FSM sets h_mode, then pulses h_start; h_done pulses when h_digest is valid.
    --   G: SHA3-512, rho = bytes 0..31, sigma = bytes 32..63 of the output.
    --   PRF: one squeeze of 192 bytes, PRF_3 uses all of it, PRF_2 the first 128.
    --   keccak ends the absorb only when in_len < data_in_size, so data_in_size is 34
    --   and in_len 33: one absorb cycle carries the whole message and ends it.
    --   keccak needs mode set before reset: h_mode changes together with h_start,
    --   and the reset comes two cycles later (hash_start).
    --   Uses the real keccak (behavioral). Its busy port is not driven, so the
    --   handshake does not wait on busy: each call starts with a reset.
    h_msg <= to_byte(k_reg) & d WHEN h_mode = mode_g ELSE  -- d || k:     k is byte 32
             to_byte(h_nonce) & sigma;                     -- sigma || N: N is byte 32
    kc_data_in <= BYTE_ZERO & h_msg;                       -- byte 33 unused (in_len = 33)

    hash_i : ENTITY work.keccak(behavioral)
        GENERIC MAP (data_in_size => 34, data_out_size => 192)
        PORT MAP (
            clk       => clk,
            reset     => kc_reset,
            mode      => h_mode,
            data_in   => kc_data_in,
            in_len    => 33,
            absorb    => kc_absorb,
            squeeze   => kc_squeeze,
            data_out  => kc_data_out,
            next_in   => kc_next_in,
            out_ready => kc_out_ready,
            busy      => OPEN                  -- not driven by keccak(behavioral)
        );

    -- keccak handshake, as in sample_ntt: reset, hold absorb until next_in,
    -- then hold squeeze until out_ready and keep the output
    hash_ctrl : PROCESS (clk)
    BEGIN
        IF rising_edge(clk) THEN
            h_done   <= '0';
            kc_reset <= '0';
            CASE hash_state IS
                WHEN hash_idle =>
                    IF h_start = '1' THEN
                        hash_state <= hash_start;
                    END IF;
                WHEN hash_start =>
                    kc_reset   <= '1';                  -- new G / PRF call: reset the sponge
                    hash_state <= hash_reset;
                WHEN hash_reset =>
                    kc_absorb  <= '1';
                    hash_state <= hash_absorb;
                WHEN hash_absorb =>
                    IF kc_next_in = '1' THEN                -- absorb accepted
                        kc_absorb  <= '0';
                        kc_squeeze <= '1';
                        hash_state <= hash_squeeze;
                    END IF;
                WHEN hash_squeeze =>
                    IF kc_out_ready = '1' THEN              -- output valid
                        kc_squeeze <= '0';
                        h_digest   <= kc_data_out;
                        h_done     <= '1';
                        hash_state <= hash_idle;
                    END IF;
            END CASE;
        END IF;
    END PROCESS hash_ctrl;

    -----------------------------------------------------------
    -- SamplePolyCBD_eta1 (eta1 = 3 for k = 2, otherwise 2)
    -----------------------------------------------------------
    cbd2_in <= h_digest(127 DOWNTO 0);
    cbd3_in <= h_digest(191 DOWNTO 0);

    cbd2_i : ENTITY work.sample_poly_cbd GENERIC MAP (eta => 2) PORT MAP (b => cbd2_in, f => cbd2_out);
    cbd3_i : ENTITY work.sample_poly_cbd GENERIC MAP (eta => 3) PORT MAP (b => cbd3_in, f => cbd3_out);

    cbd_eta1 <= cbd3_out WHEN k_reg = 2 ELSE cbd2_out;

    -----------------------------------------------------------
    -- SampleNTT(rho || j || i) = A_hat[i, j]
    -----------------------------------------------------------
    sn_b <= to_byte(i_cnt) & (to_byte(j_cnt) & rho);         -- byte 32 = j, byte 33 = i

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

    -----------------------------------------------------------
    -- Shared arithmetic
    -----------------------------------------------------------
    ntt_i : ENTITY work.ntt PORT MAP (f => cbd_eta1, fp => ntt_out);   -- s and e

    s_sel <= s_hat(j_cnt);
    mul_i : ENTITY work.multiply_ntts PORT MAP (f => sn_a, g => s_sel, h => mul_out);

    -- a_mac: acc + A_hat[i,j] x s_hat[j]      e_add: acc + e_hat[i]
    as_b <= mul_out WHEN state = a_mac ELSE ntt_out;

    addsub : FOR n IN 0 TO MLKEM_N - 1 GENERATE              -- "+" from mlkem_types_pkg
        as_r(n) <= acc(n) + as_b(n);
    END GENERATE addsub;

    -- ByteEncode_12: s_hat[j] into dk (s_store), t_hat[i] into ek (t_pack)
    enc12_in <= ntt_out WHEN state = s_store ELSE acc;

    enc_12 : ENTITY work.byte_encode GENERIC MAP (d => 12) PORT MAP (f => enc12_in, b => enc12_out);

    -----------------------------------------------------------
    -- FSM
    -----------------------------------------------------------
    fsm : PROCESS (clk)
    BEGIN
        IF rising_edge(clk) THEN
            done     <= '0';
            h_start  <= '0';
            sn_start <= '0';

            CASE state IS

                WHEN idle =>
                    IF start = '1' THEN
                        k_reg   <= k;
                        ek_reg  <= (OTHERS => (OTHERS => '0'));
                        dk_reg  <= (OTHERS => (OTHERS => '0'));
                        i_cnt   <= 0;
                        j_cnt   <= 0;
                        h_mode  <= mode_g;                  -- (rho, sigma) = G(d || k)
                        h_start <= '1';
                        state   <= g_wait;
                    END IF;

                -- 1. G
                WHEN g_wait =>
                    IF h_done = '1' THEN
                        rho     <= h_digest(31 DOWNTO 0);
                        sigma   <= h_digest(63 DOWNTO 32);
                        h_mode  <= mode_prf;                -- s[0] = CBD(PRF(sigma, 0))
                        h_nonce <= 0;
                        h_start <= '1';
                        state   <= s_prf_wait;
                    END IF;

                -- 2. s_hat[j] = NTT(CBD_eta1(PRF(sigma, j))), dk[j] = ByteEncode_12(s_hat[j])
                WHEN s_prf_wait =>
                    IF h_done = '1' THEN
                        state <= s_store;
                    END IF;

                WHEN s_store =>
                    s_hat(j_cnt) <= ntt_out;
                    FOR jj IN 0 TO 3 LOOP
                        IF j_cnt = jj THEN
                            dk_reg(384*jj + 383 DOWNTO 384*jj) <= enc12_out;
                        END IF;
                    END LOOP;
                    IF j_cnt = k_reg - 1 THEN
                        j_cnt    <= 0;
                        acc      <= POLY_ZERO;
                        sn_start <= '1';                    -- A_hat[0, 0]
                        state    <= a_arm;
                    ELSE
                        j_cnt   <= j_cnt + 1;
                        h_nonce <= j_cnt + 1;
                        h_start <= '1';
                        state   <= s_prf_wait;
                    END IF;

                -- 3. acc = sum_j A_hat[i, j] x s_hat[j]
                WHEN a_arm =>                               -- sample_ntt clears its old done here
                    state <= a_wait;

                WHEN a_wait =>
                    IF sn_done = '1' THEN
                        state <= a_mac;
                    END IF;

                WHEN a_mac =>
                    acc <= as_r;
                    IF j_cnt = k_reg - 1 THEN
                        j_cnt   <= 0;
                        h_nonce <= k_reg + i_cnt;           -- e[i] = CBD(PRF(sigma, k + i))
                        h_start <= '1';
                        state   <= e_prf_wait;
                    ELSE
                        j_cnt    <= j_cnt + 1;
                        sn_start <= '1';
                        state    <= a_arm;
                    END IF;

                WHEN e_prf_wait =>
                    IF h_done = '1' THEN
                        state <= e_add;
                    END IF;

                WHEN e_add =>
                    acc   <= as_r;                          -- t_hat[i] = acc + NTT(e[i])
                    state <= t_pack;

                -- ek[i] = ByteEncode_12(t_hat[i]); after the last one, ek[384k ..] = rho
                WHEN t_pack =>
                    FOR ii IN 0 TO 3 LOOP
                        IF i_cnt = ii THEN
                            ek_reg(384*ii + 383 DOWNTO 384*ii) <= enc12_out;
                        END IF;
                    END LOOP;
                    IF i_cnt = k_reg - 1 THEN
                        CASE k_reg IS
                            WHEN 2      => ek_reg(799  DOWNTO 768)  <= rho;
                            WHEN 3      => ek_reg(1183 DOWNTO 1152) <= rho;
                            WHEN OTHERS => ek_reg(1567 DOWNTO 1536) <= rho;
                        END CASE;
                        state <= finish;
                    ELSE
                        i_cnt    <= i_cnt + 1;
                        acc      <= POLY_ZERO;
                        sn_start <= '1';
                        state    <= a_arm;
                    END IF;

                WHEN finish =>
                    done  <= '1';
                    state <= idle;

            END CASE;
        END IF;
    END PROCESS fsm;

    ek <= ek_reg;
    dk <= dk_reg;

END ARCHITECTURE rtl;