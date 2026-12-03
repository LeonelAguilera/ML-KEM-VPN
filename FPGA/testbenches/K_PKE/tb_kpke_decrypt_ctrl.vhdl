LIBRARY ieee;
USE ieee.std_logic_1164.ALL;
USE std.env.ALL;
USE work.kpke_pkg.ALL;

ENTITY tb_kpke_decrypt_ctrl IS
END ENTITY tb_kpke_decrypt_ctrl;

ARCHITECTURE sim OF tb_kpke_decrypt_ctrl IS

    CONSTANT CLK_PERIOD : TIME := 10 ns;

    SIGNAL clk        : STD_LOGIC := '0';
    SIGNAL start      : STD_LOGIC := '0';
    SIGNAL k          : INTEGER RANGE 2 TO 4 := 2;
    SIGNAL op_start   : STD_LOGIC;
    SIGNAL op_code    : INTEGER RANGE 0 TO 8;
    SIGNAL poly_index : INTEGER RANGE 0 TO 3;
    SIGNAL op_done    : STD_LOGIC := '0';
    SIGNAL done       : STD_LOGIC;

BEGIN

    clk <= NOT clk AFTER CLK_PERIOD / 2;

    dut : ENTITY work.kpke_decrypt_ctrl
        PORT MAP(
            clk        => clk,
            start      => start,
            k          => k,
            op_start   => op_start,
            op_code    => op_code,
            poly_index => poly_index,
            op_done    => op_done,
            done       => done
        );

    watchdog : PROCESS
    BEGIN
        WAIT FOR 100 us;
        REPORT "timeout: controller is stuck" SEVERITY failure;
        WAIT;
    END PROCESS watchdog;

    stimulus : PROCESS

        -- Wait for the next operation, check it, then answer after `delay` cycles.
        PROCEDURE expect_op (
            CONSTANT exp_code : IN NATURAL;
            CONSTANT exp_idx  : IN NATURAL;
            CONSTANT delay    : IN NATURAL
        ) IS
        BEGIN
            WAIT UNTIL rising_edge(clk) AND op_start = '1';
            ASSERT op_code = exp_code
                REPORT "op_code is " & INTEGER'image(op_code) &
                       ", expected " & INTEGER'image(exp_code)
                SEVERITY failure;
            ASSERT poly_index = exp_idx
                REPORT "poly_index is " & INTEGER'image(poly_index) &
                       ", expected " & INTEGER'image(exp_idx) &
                       " (op_code " & INTEGER'image(exp_code) & ")"
                SEVERITY failure;

            FOR n IN 1 TO delay LOOP
                WAIT UNTIL rising_edge(clk);
                ASSERT op_start = '0'
                    REPORT "op_start must be a one-cycle pulse" SEVERITY failure;
                ASSERT done = '0'
                    REPORT "done asserted too early" SEVERITY failure;
            END LOOP;

            op_done <= '1';
            WAIT UNTIL rising_edge(clk);
            op_done <= '0';
        END PROCEDURE expect_op;

    BEGIN
        WAIT UNTIL rising_edge(clk);

        FOR kk IN 2 TO 4 LOOP
            k     <= kk;
            start <= '1';
            WAIT UNTIL rising_edge(clk);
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

            WAIT UNTIL rising_edge(clk) AND done = '1';
            WAIT UNTIL rising_edge(clk);
            ASSERT done = '0'
                REPORT "done must be a one-cycle pulse" SEVERITY failure;
            ASSERT op_start = '0'
                REPORT "controller restarted without start" SEVERITY failure;

            REPORT "k = " & INTEGER'image(kk) & " passed";
        END LOOP;

        REPORT "all tests passed";
        finish;
    END PROCESS stimulus;
