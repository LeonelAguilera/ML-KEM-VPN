LIBRARY vunit_lib;
USE vunit_lib.run_pkg.ALL;
USE vunit_lib.string_ops.ALL;
context vunit_lib.vunit_context;

LIBRARY IEEE;
USE IEEE.STD_LOGIC_1164.ALL;
USE IEEE.NUMERIC_STD.ALL;

USE work.mlkem_types_pkg.ALL;
USE work.kpke_types_pks.ALL;

-- description: testbench for kpke_decrypt_ctrl, from template_tb.vhdl.
--              Plays the role of the datapath: checks that the operations arrive in
--              the order of FIPS 203 Algorithm 15 for k = 2, 3 and 4, with the right
--              poly_index and k_latched, and answers each one with op_done after a
--              few cycles. No test file is needed: the expected order is fixed.
-- author:      Melih

ENTITY tb_kpke_decrypt_ctrl IS
  GENERIC (
    runner_cfg       : STRING;
    clk_period       : TIME := 20 ns
    );
END ENTITY;

ARCHITECTURE behavioral OF tb_kpke_decrypt_ctrl is
    SIGNAL clk        : STD_LOGIC := '0';
    SIGNAL start      : STD_LOGIC := '0';
    SIGNAL k          : INTEGER RANGE 2 TO 4 := 2;
    SIGNAL k_latched  : INTEGER RANGE 2 TO 4;
    SIGNAL op_start   : STD_LOGIC;
    SIGNAL op_code    : INTEGER RANGE 0 TO 8;
    SIGNAL poly_index : INTEGER RANGE 0 TO 3;
    SIGNAL op_done    : STD_LOGIC := '0';
    SIGNAL done       : STD_LOGIC;
BEGIN
    -- Connections to unit under test
    UUT : ENTITY work.kpke_decrypt_ctrl
        PORT MAP(
            clk        => clk,
            start      => start,
            k          => k,
            k_latched  => k_latched,
            op_start   => op_start,
            op_code    => op_code,
            poly_index => poly_index,
            op_done    => op_done,
            done       => done
          );

    -- Main process
    main : PROCESS
        VARIABLE test_k : INTEGER := 2;

        -- Wait for the next operation, check it, then answer after delay cycles.
        PROCEDURE expect_op (
            CONSTANT exp_code : IN NATURAL;
            CONSTANT exp_idx  : IN NATURAL;
            CONSTANT delay    : IN NATURAL
        ) IS
            CONSTANT where : STRING := "k = " & to_string(test_k) & ", op " & to_string(exp_code) & ", i = " & to_string(exp_idx);
        BEGIN
            WAIT UNTIL RISING_EDGE(clk) AND op_start = '1';
            check_equal(op_code,    exp_code, where & ": op_code");
            check_equal(poly_index, exp_idx,  where & ": poly_index");
            check_equal(k_latched,  test_k,   where & ": k_latched");

            FOR n IN 1 TO delay LOOP
                WAIT UNTIL RISING_EDGE(clk);
                check_equal(op_start, '0', where & ": op_start must be a one-cycle pulse");
                check_equal(done,     '0', where & ": done too early");
            END LOOP;

            op_done <= '1';
            WAIT UNTIL RISING_EDGE(clk);
            op_done <= '0';
        END PROCEDURE expect_op;

    BEGIN
      test_runner_setup(runner, runner_cfg);  --Vunit test simulation starts
      WAIT UNTIL RISING_EDGE(clk);

      FOR kk IN 2 TO 4 LOOP
        test_k := kk;
        REPORT "TEST k = " & to_string(kk);
        k     <= kk;
        start <= '1';
        WAIT UNTIL RISING_EDGE(clk);
        start <= '0';

        FOR i IN 0 TO kk - 1 LOOP
          expect_op(DEC_OP_DECODE_SK, i, 1);
        END LOOP;
        FOR i IN 0 TO kk - 1 LOOP
          expect_op(DEC_OP_DECODE_U, i, 2);
        END LOOP;
        expect_op(DEC_OP_DECODE_V, 0, 1);
        expect_op(DEC_OP_CLEAR_ACC, 0, 0);
        FOR i IN 0 TO kk - 1 LOOP
          expect_op(DEC_OP_NTT_U, i, 5);
          expect_op(DEC_OP_MUL_ACC, i, 3);
        END LOOP;
        expect_op(DEC_OP_INTT_ACC, 0, 5);
        expect_op(DEC_OP_SUBTRACT_V, 0, 0);
        expect_op(DEC_OP_PACK_MSG, 0, 1);

        WAIT UNTIL RISING_EDGE(clk) AND done = '1';
        WAIT UNTIL RISING_EDGE(clk);
        check_equal(done,     '0', "k = " & to_string(kk) & ": done must be a one-cycle pulse");
        check_equal(op_start, '0', "k = " & to_string(kk) & ": controller restarted without start");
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
    
    -- Stop the simulation if the controller gets stuck
    test_runner_watchdog(runner, 1 ms);
    -- Show information about passing tests as well
    show(get_logger(default_checker), display_handler, pass);
    -- Do not stop on failing tests.
    disable_stop(get_logger(default_checker), error);

END ARCHITECTURE;
