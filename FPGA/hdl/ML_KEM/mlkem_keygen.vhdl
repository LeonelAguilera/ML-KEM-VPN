LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE ieee.numeric_std.ALL;
USE work.mlkem_types_pkg.ALL;
USE work.kpke_types_pks.ALL;
USE work.keccak_types_pkg.ALL;

ENTITY mlkem_keygen IS
    GENERIC(
        data_in_size: NATURAL := 32
    );
    PORT (
        clk: IN STD_LOGIC;
        start: IN STD_LOGIC;

        k: IN INTEGER RANGE 2 TO 4;
        ek: OUT byte_array_t(31 DOWNTO 0); --Clocks required: 12k + 1
        dk: OUT byte_array_t(31 DOWNTO 0); --Clocks required: 12k |+| 12k + 1 |+| 1 |+| 1 = 24k + 3

        done: OUT STD_LOGIC
    );
END ENTITY;

ARCHITECTURE behavioral OF mlkem_keygen IS
    CONSTANT max_k_value: INTEGER := 4;
    TYPE key_gen_state_t IS (generating_d, waiting_for_kpke, waiting_for_h, key_gen_done);
    SIGNAL state: key_gen_state_t;
    TYPE dk_print_state_t IS (print_dk, print_ek, print_h, print_z, dk_done);
    SIGNAL dk_state: dk_print_state_t;

    SIGNAL start_kpke: STD_LOGIC;
    SIGNAL ek_buffer: byte_array_t(KPKE_EK_MAX_BYTES - 1 DOWNTO 0);
    SIGNAL dk_buffer: byte_array_t(KPKE_DK_MAX_BYTES - 1 DOWNTO 0);
    SIGNAL done_kpke: STD_LOGIC;

    SIGNAL random_number: byte_array_t(31 DOWNTO 0);
    SIGNAL done_rng: STD_LOGIC;

    SIGNAL ek_counter: INTEGER RANGE 0 TO (((384 * max_k_value) + 32) / 32);
    SIGNAL dk_counter: INTEGER RANGE 0 TO (((384 * max_k_value) + 32) / 32);

    SIGNAL keccak_reset: STD_LOGIC;
    CONSTANT keccak_mode: keccac_mode_t := mode_h;
    SIGNAL keccak_data_in: byte_array_t(31 DOWNTO 0);
    SIGNAL keccak_in_len: NATURAL RANGE 0 TO 32;
    SIGNAL keccak_absorb: STD_LOGIC;
    SIGNAL keccak_squeeze: STD_LOGIC;
    SIGNAL keccak_data_out: byte_array_t(31 DOWNTO 0);
    SIGNAL keccak_next_in: STD_LOGIC;
    SIGNAL keccak_out_ready: STD_LOGIC;
    
    SIGNAL keccak_in_count: INTEGER RANGE 0 TO (((384 * max_k_value) + 32) / 32);

    FUNCTION get_block(arr : byte_array_t; idx : NATURAL) RETURN byte_array_t IS
        VARIABLE result : byte_array_t(31 DOWNTO 0);
    BEGIN
        FOR j IN 0 TO 31 LOOP
            result(j) := arr(32 * idx + j);
        END LOOP;
        RETURN result;
    END FUNCTION;
BEGIN
    kpke: ENTITY work.kpke_keygen
        PORT MAP (
                clk   => clk,
                start => start_kpke,
                k     => k,
                d     => random_number,
                ek    => ek_buffer,
                dk    => dk_buffer,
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
                state <= generating_d;
                keccak_in_count <= (12 * k) + 1;
                ek_counter <= (12 * k) + 1;
                dk_counter <= (12 * k) - 1;
                dk_state <= print_dk;
                done <= '0';
            ELSE
                CASE state IS
                    WHEN generating_d =>
                        IF done_rng = '1' THEN
                            state <= waiting_for_kpke;
                            start_kpke <= '1';
                        END IF;

                    WHEN waiting_for_kpke =>
                        start_kpke <= '0';
                        IF done_kpke = '1' THEN
                            state <= waiting_for_h;
                            keccak_reset <= '1';
                        END IF;

                    WHEN waiting_for_h =>
                        keccak_reset <= '0';
                        IF keccak_in_count /= 0 THEN
                            IF keccak_next_in = '1' THEN
                                keccak_in_count <= keccak_in_count - 1;
                                keccak_data_in <= get_block(ek_buffer, ((12 * k) + 1) - keccak_in_count);
                                keccak_absorb <= '1';
                            ELSE
                                keccak_absorb <= '0';
                            END IF;
                        ELSE
                            state <= key_gen_done;
                        END IF;

                    WHEN key_gen_done =>
                        IF ek_counter /= 0 THEN
                            ek <= get_block(ek_buffer, ((12 * k) + 1) - ek_counter);
                        END IF;

                        CASE dk_state IS
                            WHEN print_dk =>
                                done <= '1';
                                dk_counter <= dk_counter - 1;
                                dk <= get_block(dk_buffer, ((12 * k) - 1) - dk_counter);
                                IF dk_counter = 0 THEN
                                    dk_counter <= ((12 * k) + 1) - 1;
                                    dk_state <= print_ek;
                                    keccak_squeeze <= '1';
                                END IF;
                            WHEN print_ek =>
                                keccak_squeeze <= '0';
                                dk_counter <= dk_counter - 1;
                                dk <= get_block(ek_buffer, (12 * k) - dk_counter);
                                IF dk_counter = 0 THEN
                                    dk_counter <= 1 - 1;
                                    dk_state <= print_ek;
                                END IF;
                            WHEN print_h =>
                                dk_counter <= dk_counter - 1;
                                dk <= keccak_data_out;
                                IF dk_counter = 0 THEN
                                    dk_counter <= 1 - 1;
                                    dk_state <= print_ek;
                                END IF;
                            WHEN print_z =>
                                dk_counter <= dk_counter - 1;
                                dk <= random_number;
                                IF dk_counter = 0 THEN
                                    dk_state <= dk_done;
                                END IF;
                            WHEN dk_done =>
                                dk <= (others => "00000000");
                                done <= '0';
                        END CASE;

                    WHEN others =>
                        state <= generating_d;
                END CASE;
            END IF;
        END IF;
    END PROCESS;
END ARCHITECTURE;
