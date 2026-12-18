LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;
USE work.mlkem_types_pkg.ALL;
USE work.kpke_types_pks.ALL;
USE work.keccak_types_pkg.ALL;

ENTITY mlkem_encaps IS
    PORT (
        clk: IN STD_LOGIC;
        start: IN STD_LOGIC;
        ek: IN byte_array_t(31 DOWNTO 0); --Clocks requires: 12k + 1

        k: IN INTEGER RANGE 2 TO 4;
        shared_key: OUT byte_array_t(31 DOWNTO 0);
        ciphertext: OUT byte_array_t(31 DOWNTO 0); --Clocks required: (d_u * k) + d_v

        done: OUT STD_LOGIC
    );
END ENTITY;

ARCHITECTURE behavioral OF mlkem_encaps IS
    CONSTANT max_k_value: INTEGER := 4;
    TYPE key_encaps_state_t IS (reading_ek, waiting_for_m, feeding_h, reading_h, feeding_g, reading_g, waiting_for_kpke, encaps_done);
    SIGNAL state: key_encaps_state_t;

    SIGNAL start_kpke: STD_LOGIC;
    SIGNAL ek_buffer: byte_array_t(KPKE_EK_MAX_BYTES - 1 DOWNTO 0);
    SIGNAL ciphertext_buffer: byte_array_t(KPKE_C_MAX_BYTES - 1 DOWNTO 0);
    SIGNAL done_kpke: STD_LOGIC;

    SIGNAL random_number: byte_array_t(31 DOWNTO 0);
    SIGNAL random_number_m: byte_array_t(31 DOWNTO 0);
    SIGNAL random_number_r: byte_array_t(31 DOWNTO 0);
    SIGNAL done_rng: STD_LOGIC;

    SIGNAL ek_counter: INTEGER RANGE 0 TO (((384 * max_k_value) + 32) / 32);

    SIGNAL keccak_reset: STD_LOGIC;
    SIGNAL keccak_mode: keccac_mode_t;
    SIGNAL keccak_data_in: byte_array_t(31 DOWNTO 0);
    SIGNAL keccak_in_len: NATURAL RANGE 0 TO 32;
    SIGNAL keccak_absorb: STD_LOGIC;
    SIGNAL keccak_squeeze: STD_LOGIC;
    SIGNAL keccak_data_out: byte_array_t(31 DOWNTO 0);
    SIGNAL keccak_next_in: STD_LOGIC;
    SIGNAL keccak_out_ready: STD_LOGIC;
    SIGNAL h_buffer: byte_array_t(31 DOWNTO 0);

    SIGNAL k_or_r: STD_LOGIC;
    
    SIGNAL keccak_counter: INTEGER RANGE 0 TO (((384 * max_k_value) + 32) / 32);

    SIGNAL ciphertext_counter: INTEGER RANGE 0 TO (KPKE_C_MAX_BYTES / 32);
BEGIN
    kpke: ENTITY work.kpke_encrypt
        PORT MAP (
            clk   => clk,
            start => start_kpke,
            k     => k,
            ek    => ek_buffer,
            m     => random_number_m,
            r     => random_number_r,
            ciphertext => ciphertext_buffer,
            done  => done_kpke
        );
    rng: ENTITY work.random_number_generator
        PORT MAP (
            clk => clk,
            random_number => random_number,
            done => done_rng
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
                start_kpke <= '0';
                state <= reading_ek;
                keccak_counter <= (12 * k) + 1;
                ek_counter <= (12 * k) + 1;
                keccak_reset <= '1';
                k_or_r <= '0';
                IF k = 2 THEN
                    ciphertext_counter <= (10 * 2) + 4;
                ELSIF k = 3 THEN
                    ciphertext_counter <= (10 * 3) + 4;
                ELSE
                    ciphertext_counter <= (11 * 4) + 5;
                END IF;
                done <= '0';

            ELSE
                CASE state IS
                    WHEN reading_ek =>
                        keccak_reset <= '0';
                        IF ek_counter /= 0 THEN
                            ek_counter <= ek_counter - 1;
                            ek_buffer((32 * (((12 * k) + 1) - ek_counter + 1)) DOWNTO (32 * (((12 * k) + 1) - ek_counter))) <= ek;
                        ELSE
                            state <= waiting_for_m;
                        END IF;

                    WHEN waiting_for_m =>
                        IF done_rng = '1' THEN
                            random_number_m <= random_number;
                            state <= feeding_h;
                            keccak_reset <= '1';
                            keccak_mode <= mode_h;
                        END IF;

                    WHEN feeding_h =>
                        keccak_reset <= '0';
                        IF keccak_next_in = '1' THEN
                            keccak_counter <= keccak_counter - 1;
                            keccak_absorb <= '1';
                            IF keccak_counter /= 0 THEN
                                keccak_in_len <= 32;
                                keccak_data_in <= ek_buffer((32 * (((12 * k) + 1) - keccak_counter + 1)) DOWNTO (32 * (((12 * k) + 1) - keccak_counter)));
                            ELSE
                                keccak_in_len <= 0;
                                state <= reading_h;
                            END IF;
                        ELSE
                            keccak_absorb <= '0';
                        END IF;

                    WHEN reading_h =>
                        keccak_absorb <= '0';
                        IF keccak_out_ready = '1' THEN
                            keccak_squeeze <= '1';
                        END IF;
                        IF keccak_squeeze = '1' THEN
                            keccak_squeeze <= '0';
                            h_buffer <= keccak_data_out;
                            keccak_reset <= '1';
                            keccak_mode <= mode_g;
                            state <= feeding_g;
                            keccak_counter <= 2;
                        END IF;

                    WHEN feeding_g =>
                        keccak_reset <= '0';
                        IF keccak_next_in = '1' THEN
                            keccak_counter <= keccak_counter - 1;
                            keccak_absorb <= '1';
                            IF keccak_counter = 2 THEN
                                keccak_data_in <= h_buffer;
                                keccak_in_len <= 32;
                            ELSIF keccak_counter = 1 THEN
                                keccak_data_in <= random_number_m;
                                keccak_in_len <= 32;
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
                                shared_key <= keccak_data_out;
                            ELSE
                                random_number_r <= keccak_data_out;
                                keccak_reset <= '1';
                                state <= waiting_for_kpke;
                                start_kpke <= '1';
                            END IF;
                        END IF;

                    WHEN waiting_for_kpke =>
                        start_kpke <= '0';
                        IF done_kpke = '1' THEN
                            state <= encaps_done;
                        END IF;

                    WHEN encaps_done =>
                        IF ciphertext_counter /= 0 THEN
                            done <= '1';
                            ciphertext_counter <= ciphertext_counter - 1;
                            ciphertext <= ciphertext_buffer((32 * (((12 * k) + 1) - ciphertext_counter + 1)) DOWNTO (32 * (((12 * k) + 1) - ciphertext_counter)));
                        ELSE
                            done <= '0';
                        END IF;

                    WHEN others =>
                        state <= encaps_done;
                        ciphertext_counter <= 0;
                END CASE;
            END IF;
        END IF;
    END PROCESS;
END ARCHITECTURE;
