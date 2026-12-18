LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;
USE work.mlkem_types_pkg.ALL;
USE work.kpke_types_pks.ALL;
USE work.keccak_types_pkg.ALL;

ENTITY mlkem_decaps IS
    PORT (
        clk: IN STD_LOGIC;
        start: IN STD_LOGIC;
        dk: IN byte_array_t(31 DOWNTO 0); --Clocks requires: 24k + 3
        ciphertext: IN byte_array_t(31 DOWNTO 0); --Clocks required: (d_u * k) + d_v

        k: IN INTEGER RANGE 2 TO 4;
        shared_key: OUT byte_array_t(31 DOWNTO 0);

        done: OUT STD_LOGIC
    );
END ENTITY;

ARCHITECTURE behavioral OF mlkem_decaps IS
    CONSTANT max_k_value: INTEGER := 4;
    TYPE key_decaps_state_t IS (reading_input_vectors, waiting_for_kpke_decrypt, feeding_g, reading_g, feeding_j, reading_j, waiting_for_kpke_encrypt, decaps_done);
    SIGNAL state: key_decaps_state_t;
    TYPE dk_read_state_t IS (dk_dk, dk_ek, dk_h, dk_z, dk_done);
    SIGNAL dk_state: dk_read_state_t;

    SIGNAL dk_buffer: byte_array_t(KPKE_DK_MAX_BYTES - 1 DOWNTO 0);
    SIGNAL ek_buffer: byte_array_t(KPKE_EK_MAX_BYTES - 1 DOWNTO 0);
    SIGNAL h_buffer: byte_array_t(31 DOWNTO 0);
    SIGNAL z_buffer: byte_array_t(31 DOWNTO 0);
    SIGNAL ciphertext_buffer: byte_array_t(KPKE_C_MAX_BYTES - 1 DOWNTO 0);
    SIGNAL alt_ciphertext: byte_array_t(KPKE_C_MAX_BYTES - 1 DOWNTO 0);
    SIGNAL alt_ciphertext_buffer: byte_array_t(KPKE_C_MAX_BYTES - 1 DOWNTO 0);

    SIGNAL start_kpke_decrypt: STD_LOGIC;
    SIGNAL random_number_m: byte_array_t(31 DOWNTO 0);
    SIGNAL random_number_m_buffer: byte_array_t(31 DOWNTO 0);
    SIGNAL done_kpke_decrypt: STD_LOGIC;

    SIGNAL start_kpke_encrypt: STD_LOGIC;
    SIGNAL random_number_r: byte_array_t(31 DOWNTO 0);
    SIGNAL done_kpke_encrypt: STD_LOGIC;

    SIGNAL dk_counter: INTEGER RANGE 0 TO (((768 * max_k_value) + 96) / 32);

    SIGNAL keccak_reset: STD_LOGIC;
    SIGNAL keccak_mode: keccac_mode_t;
    SIGNAL keccak_data_in: byte_array_t(31 DOWNTO 0);
    SIGNAL keccak_in_len: NATURAL RANGE 0 TO 32;
    SIGNAL keccak_absorb: STD_LOGIC;
    SIGNAL keccak_squeeze: STD_LOGIC;
    SIGNAL keccak_data_out: byte_array_t(31 DOWNTO 0);
    SIGNAL keccak_next_in: STD_LOGIC;
    SIGNAL keccak_out_ready: STD_LOGIC;

    SIGNAL k_or_r: STD_LOGIC;
    SIGNAL k_buffer:  byte_array_t(31 DOWNTO 0);
    SIGNAL alt_k_buffer:  byte_array_t(31 DOWNTO 0);
    
    SIGNAL keccak_counter: INTEGER RANGE 0 TO (KPKE_C_MAX_BYTES + 32) / 32;

    SIGNAL ciphertext_counter: INTEGER RANGE 0 TO (KPKE_C_MAX_BYTES / 32);
BEGIN
    kpke_decrypt: ENTITY work.kpke_decrypt
        PORT MAP (
            clk   => clk,
            start => start_kpke_decrypt,
            k     => k,
            dk    => dk_buffer,
            ciphertext => ciphertext_buffer,
            m     => random_number_m,
            done  => done_kpke_decrypt
        );
    kpke_encrypt: ENTITY work.kpke_encrypt
        PORT MAP (
            clk   => clk,
            start => start_kpke_encrypt,
            k     => k,
            ek    => ek_buffer,
            m     => random_number_m,
            r     => random_number_r,
            ciphertext => alt_ciphertext,
            done  => done_kpke_encrypt
        );

    h: ENTITY work.keccak(behavioral)
        GENERIC MAP (data_in_size => 32, data_out_size => 32)
        PORT MAP (
            clk       => clk,
            reset     => keccak_reset,
            mode      => keccak_mode,
            data_in   => keccak_data_in,
            in_len    => keccak_in_len,
            absorb    => keccak_absorb,
            squeeze   => keccak_squeeze,
            data_out  => keccak_data_out,
            next_in   => keccak_next_in,
            out_ready => keccak_out_ready,
            busy      => OPEN
        );

    PROCESS (clk, start) IS
    BEGIN
        IF RISING_EDGE(clk) THEN
            IF start = '1' THEN
                start_kpke_decrypt <= '0';
                start_kpke_encrypt <= '0';
                state <= reading_input_vectors;
                keccak_counter <= 2;
                dk_counter <= 0; --(24 * k) + 3;
                IF k = 2 THEN
                    ciphertext_counter <= (10 * 2) + 4;
                ELSIF k = 3 THEN
                    ciphertext_counter <= (10 * 3) + 4;
                ELSE
                    ciphertext_counter <= (11 * 4) + 5;
                END IF;
                dk_state <= dk_dk;
                done <= '0';
            ELSE
                CASE state IS
                    WHEN reading_input_vectors =>
                        CASE dk_state IS
                            WHEN dk_dk =>
                                dk_buffer((32 * (dk_counter + 1)) - 1 DOWNTO 32 * dk_counter) <= dk;
                            WHEN dk_ek =>
                                dk_buffer((32 * ((dk_counter - (12*k)) + 1)) - 1 DOWNTO 32 * (dk_counter - (12*k))) <= dk;
                            WHEN dk_h =>
                                h_buffer <= dk;
                                dk_state <= dk_z;
                            WHEN dk_z =>
                                z_buffer <= dk;
                                dk_state <= dk_done;
                                state <= waiting_for_kpke_decrypt;
                                start_kpke_decrypt <= '1';
                            WHEN dk_done =>
                                state <= waiting_for_kpke_decrypt;
                                start_kpke_decrypt <= '1';
                        END CASE;

                        IF dk_counter = (12 * k) - 1 THEN
                            dk_state <= dk_ek;
                        ELSIF dk_counter = 24 * k THEN
                            dk_state <= dk_h;
                        END IF;

                        dk_counter <= dk_counter - 1;

                        IF ciphertext_counter /= 0 THEN
                            dk_buffer((32 * (ciphertext_counter + 1)) - 1 DOWNTO 32 * ciphertext_counter) <= ciphertext;
                            ciphertext_counter <= ciphertext_counter - 1;
                        END IF;

                    WHEN waiting_for_kpke_decrypt =>
                        start_kpke_decrypt <= '0';
                        IF done_kpke_decrypt = '1' THEN
                            random_number_m_buffer <= random_number_m;
                            state <= feeding_g;
                            keccak_reset <= '1';
                            keccak_mode <= mode_g;
                        END IF;

                    WHEN feeding_g =>
                        keccak_reset <= '0';
                        IF keccak_next_in = '1' THEN
                            keccak_counter <= keccak_counter - 1;
                            keccak_absorb <= '1';
                            IF keccak_counter /= 0 THEN
                                keccak_in_len <= 32;
                                IF keccak_counter = 2 THEN
                                    keccak_data_in <= h_buffer;
                                ELSE
                                    keccak_data_in <= random_number_m_buffer;
                                END IF;
                            ELSE
                                keccak_in_len <= 0;
                                state <= reading_g;
                            END IF;
                        ELSE
                            keccak_absorb <= '0';
                        END IF;

                    WHEN reading_g =>
                        keccak_absorb <= '0';
                        IF keccak_out_ready = '1' THEN
                            keccak_squeeze <= '1';
                        END IF;
                        IF keccak_squeeze = '1' THEN
                            keccak_squeeze <= '0';
                            IF k_or_r = '0' THEN
                                k_buffer <= keccak_data_out;
                            ELSE
                                random_number_r <= keccak_data_out;
                                keccak_reset <= '1';
                                state <= feeding_j;
                                keccak_mode <= mode_j;
                                keccak_counter <= (KPKE_C_MAX_BYTES + 32) / 32;
                            END IF;
                        END IF;

                    WHEN feeding_j =>
                        keccak_reset <= '0';
                        IF keccak_next_in = '1' THEN
                            keccak_absorb <= '1';
                            IF keccak_counter = 0 THEN
                                keccak_in_len <= 0;
                                state <= reading_j;
                            ELSIF keccak_counter = 1 THEN
                                keccak_counter <= keccak_counter - 1;
                                keccak_data_in <= z_buffer;
                            ELSE
                                keccak_counter <= keccak_counter - 1;
                                keccak_data_in <= ciphertext((32 * keccak_counter) - 1 DOWNTO 32 * (keccak_counter - 1));
                            END IF;
                        ELSE
                            keccak_absorb <= '0';
                        END IF;

                    WHEN reading_j =>
                        keccak_absorb <= '0';
                        IF keccak_out_ready = '1' THEN
                            keccak_squeeze <= '1';
                        END IF;
                        IF keccak_squeeze = '1' THEN
                            keccak_squeeze <= '0';
                            alt_k_buffer <= keccak_data_out;
                            state <= waiting_for_kpke_encrypt;
                            start_kpke_encrypt <= '1';
                        END IF;

                    WHEN waiting_for_kpke_encrypt =>
                        start_kpke_encrypt <= '0';
                        IF done_kpke_encrypt = '1' THEN
                            state <= decaps_done;
                            alt_ciphertext_buffer <= alt_ciphertext;
                        END IF;

                    WHEN decaps_done =>
                            done <= '1';
                            IF ciphertext_buffer = alt_ciphertext_buffer THEN
                                shared_key <= k_buffer;
                            ELSE
                                shared_key <= alt_k_buffer;
                            END IF;

                    WHEN others =>
                        state <= decaps_done;
                END CASE;
            END IF;
        END IF;
    END PROCESS;
END ARCHITECTURE;
