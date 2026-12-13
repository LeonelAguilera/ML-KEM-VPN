LIBRARY vunit_lib;
USE vunit_lib.run_pkg.ALL;
USE vunit_lib.string_ops.ALL;
context vunit_lib.vunit_context;

LIBRARY IEEE;
USE IEEE.STD_LOGIC_1164.ALL;
USE IEEE.NUMERIC_STD.ALL;
USE STD.textio.ALL;

USE work.mlkem_types_pkg.ALL;
USE work.kpke_types_pks.ALL;

-- description: testbench for kpke_encrypt (FIPS 203, Algorithm 14), from template_tb.vhdl.
--              K-PKE takes many clock cycles per result, so instead of one check per
--              clock (template), each line of the file is one test:
--                apply inputs -> pulse start -> wait for done -> check every ciphertext byte
-- file format: k ; ek bytes ; m bytes ; r bytes ; expected ciphertext bytes
--              (decimal, byte i = FIPS byte i; made by unittests/K_PKE/gen_kpke_vectors.py)
-- note:        the expected values are real FIPS 203 results, so the test only passes
--              with the real keccak (PRF, SampleNTT), not with keccak(dummy).
-- author:      Melih

ENTITY tb_kpke_encrypt IS
  GENERIC (
    runner_cfg       : STRING;
    pipeline         : INTEGER := 0;        -- kept from the template, not used (one result per done)
    file_name        : STRING;
    clk_period       : TIME := 20 ns
    );
END ENTITY;

ARCHITECTURE behavioral OF tb_kpke_encrypt is
    CONSTANT timeout_c : TIME := 20 ms;     -- per test: k*k SampleNTT and 2k+1 PRF calls

    SIGNAL clk        : STD_LOGIC := '0';
    SIGNAL start      : STD_LOGIC := '0';
    SIGNAL k          : INTEGER RANGE 2 TO 4 := 2;
    SIGNAL ek         : byte_array_t(KPKE_EK_MAX_BYTES - 1 DOWNTO 0) := (OTHERS => (OTHERS => '0'));
    SIGNAL m          : byte_array_t(KPKE_SEED_BYTES - 1 DOWNTO 0)   := (OTHERS => (OTHERS => '0'));
    SIGNAL r          : byte_array_t(KPKE_SEED_BYTES - 1 DOWNTO 0)   := (OTHERS => (OTHERS => '0'));
    SIGNAL ciphertext : byte_array_t(KPKE_C_MAX_BYTES - 1 DOWNTO 0);
    SIGNAL done       : STD_LOGIC;

    FILE intext : TEXT OPEN read_mode IS file_name;
BEGIN
    -- Connections to unit under test
    UUT : ENTITY work.kpke_encrypt
        PORT MAP(
            clk        => clk,
            start      => start,
            k          => k,
            ek         => ek,
            m          => m,
            r          => r,
            ciphertext => ciphertext,
            done       => done
          );

    -- Main process: one line of the test file per test
    main : PROCESS
        VARIABLE Iline      : LINE;
        VARIABLE chk_line   : lines_t;
        VARIABLE elements   : lines_t;
        VARIABLE value      : INTEGER;
        VARIABLE file_k     : INTEGER;
        VARIABLE c_len      : INTEGER;
        VARIABLE test_nr    : INTEGER := 0;
        VARIABLE v_ek       : byte_array_t(KPKE_EK_MAX_BYTES - 1 DOWNTO 0);
        VARIABLE v_m        : byte_array_t(KPKE_SEED_BYTES - 1 DOWNTO 0);
        VARIABLE v_r        : byte_array_t(KPKE_SEED_BYTES - 1 DOWNTO 0);
        VARIABLE v_c        : byte_array_t(KPKE_C_MAX_BYTES - 1 DOWNTO 0);
    BEGIN
      test_runner_setup(runner, runner_cfg);  --Vunit test simulation starts

      WHILE NOT(ENDFILE(intext)) LOOP
        READLINE(intext, Iline);
        NEXT WHEN Iline'LENGTH = 0;           -- skip empty lines
        test_nr  := test_nr + 1;
        chk_line := split(strip(Iline.all), ";");

        -- Read test file input
        READ(chk_line(0), file_k);

        v_ek := (OTHERS => (OTHERS => '0'));
        elements := split(strip(chk_line(1).all), ",");
        FOR i IN 0 TO elements'LENGTH - 1 LOOP
          READ(elements(i), value);
          v_ek(i) := STD_LOGIC_VECTOR(TO_UNSIGNED(value, 8));
        END LOOP;

        elements := split(strip(chk_line(2).all), ",");
        FOR i IN 0 TO KPKE_SEED_BYTES - 1 LOOP
          READ(elements(i), value);
          v_m(i) := STD_LOGIC_VECTOR(TO_UNSIGNED(value, 8));
        END LOOP;

        elements := split(strip(chk_line(3).all), ",");
        FOR i IN 0 TO KPKE_SEED_BYTES - 1 LOOP
          READ(elements(i), value);
          v_r(i) := STD_LOGIC_VECTOR(TO_UNSIGNED(value, 8));
        END LOOP;

        v_c := (OTHERS => (OTHERS => '0'));
        elements := split(strip(chk_line(4).all), ",");
        c_len := elements'LENGTH;             -- 32*(du*k + dv) bytes
        FOR i IN 0 TO c_len - 1 LOOP
          READ(elements(i), value);
          v_c(i) := STD_LOGIC_VECTOR(TO_UNSIGNED(value, 8));
        END LOOP;

        -- Apply inputs and start
        k  <= file_k;
        ek <= v_ek;
        m  <= v_m;
        r  <= v_r;
        WAIT UNTIL RISING_EDGE(clk);
        start <= '1';
        WAIT UNTIL RISING_EDGE(clk);
        start <= '0';

        -- Wait for the result and check it
        WAIT UNTIL done = '1' FOR timeout_c;
        check_equal(done, '1', "TEST #" & to_string(test_nr) & " (k = " & to_string(file_k) & "): no done within " & TIME'IMAGE(timeout_c));
        IF done = '1' THEN
          REPORT "TEST #" & to_string(test_nr) & ": k = " & to_string(file_k) & ", " & to_string(c_len) & " ciphertext bytes";
          FOR i IN 0 TO c_len - 1 LOOP
            check_equal(UNSIGNED(ciphertext(i)), UNSIGNED(v_c(i)),
                        "TEST #" & to_string(test_nr) & " (k = " & to_string(file_k) & "): ciphertext byte " & to_string(i));
          END LOOP;
        END IF;
        WAIT UNTIL RISING_EDGE(clk);
      END LOOP;

      test_runner_cleanup(runner);      -- Simulation ends here
    END PROCESS;

    -- Clock generation
    clk_gen : PROCESS
    BEGIN
        clk <= not(clk);
        WAIT FOR clk_period;
    END PROCESS clk_gen;

    -- Vunit settings

    -- Stop the simulation if something hangs (e.g. keccak still without a real architecture)
    test_runner_watchdog(runner, 200 ms);
    -- Show information about passing tests as well
    show(get_logger(default_checker), display_handler, pass);
    -- Do not stop on failing tests. Useful here as we test many dIFferent inputs.
    disable_stop(get_logger(default_checker), error);

END ARCHITECTURE;
