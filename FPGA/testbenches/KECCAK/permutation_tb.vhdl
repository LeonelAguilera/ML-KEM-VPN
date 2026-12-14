LIBRARY vunit_lib;
USE vunit_lib.run_pkg.ALL;
USE vunit_lib.string_ops.ALL;
context vunit_lib.vunit_context;

LIBRARY IEEE;
USE IEEE.STD_LOGIC_1164.ALL;
USE IEEE.NUMERIC_STD.ALL;
USE STD.textio.ALL;

USE work.mlkem_types_pkg.ALL;
USE work.keccak_types_pkg.ALL;

-- --------------------------------------------------------------------
-- TESTBENCH Guide
-- --------------------------------------------------------------------
-- This is not an automated testbench. Instead run the testbench and check the signals manually.
-- For checking correctness, compare to testvectors here: 
-- https://github.com/XKCP/XKCP/blob/master/tests/TestVectors/KeccakF-1600-IntermediateValues.txt
-- --------------------------------------------------------------------


ENTITY permutation_tb IS
  GENERIC (
    runner_cfg       : STRING;
    clk_period       : TIME := 20 ns
    );
END ENTITY;

ARCHITECTURE behavioral OF permutation_tb IS
    SIGNAL done         : STD_LOGIC := '0';

    SIGNAL clk          : STD_LOGIC := '0';
    SIGNAL round_index  : NATURAL RANGE 0 TO 24;

    -- Set test input vector to all zeros
    SIGNAL keccak_buffer, perm_out : keccak_string_t;

BEGIN
    -- --------------------------------------------------------------
    -- Connections to unit under test
    -- --------------------------------------------------------------
    UUT : ENTITY work.permutation
        PORT MAP(
            a_in        => keccak_buffer,
            round_index => round_index,
            a_out       => perm_out
        );

    -- --------------------------------------------------------------
    -- Main process
    -- --------------------------------------------------------------    
    main : PROCESS
        VARIABLE flag_reset_done : STD_LOGIC := '0';
    BEGIN
        test_runner_setup(runner, runner_cfg);  --Vunit test simulation starts

        WHILE done /= '1' LOOP
            WAIT UNTIL RISING_EDGE(clk);
            
            IF flag_reset_done = '0' THEN
                keccak_buffer <= (OTHERS => '0');
                round_index <= 0;
                flag_reset_done := '1';
            ELSE 
                IF round_index < 23 THEN
                    round_index <= round_index + 1;
                    keccak_buffer <= perm_out;
                ELSE 
                    done <= '1';
                END IF;
            END IF;           
        END LOOP;

        test_runner_cleanup(runner);      -- Simulation ends here
    END PROCESS;

    -- --------------------------------------------------------------
    -- clock generation
    -- --------------------------------------------------------------
    clk_gen : PROCESS
    BEGIN
        clk <= not(clk);
        WAIT FOR clk_period;
    END PROCESS clk_gen;

    -- --------------------------------------------------------------
    -- Vunit settings
    -- --------------------------------------------------------------
    -- Show information about passing tests as well
    show(get_logger(default_checker), display_handler, pass);
    -- Do not stop on failing tests. Useful here as we test many dIFferent inputs.
    disable_stop(get_logger(default_checker), error);

END ARCHITECTURE;

