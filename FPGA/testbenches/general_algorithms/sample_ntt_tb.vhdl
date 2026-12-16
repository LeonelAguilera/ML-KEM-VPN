LIBRARY vunit_lib;
USE vunit_lib.run_pkg.ALL;
USE vunit_lib.string_ops.ALL;
context vunit_lib.vunit_context;

LIBRARY IEEE;
USE IEEE.STD_LOGIC_1164.ALL;
USE IEEE.NUMERIC_STD.ALL;
USE STD.textio.ALL;

USE work.mlkem_types_pkg.ALL;

ENTITY sample_ntt_tb IS
  GENERIC (
    runner_cfg       : STRING;
    clk_period       : TIME := 20 ns
    );
END ENTITY;

ARCHITECTURE behavioral OF sample_ntt_tb is
    SIGNAL done         : STD_LOGIC := '0';
    SIGNAL data_count   : INTEGER   := 0;

    SIGNAL clk          : STD_LOGIC := '0';

    SIGNAL dummy_in     : byte_array_t(33 DOWNTO 0) := (
        "11111111",
        "00000000",
        "11111110",
        "00000011",
        "11110000",
        "00111110",
        "00001111",
        "00001110",
        "00110010",
        "11111111",
        "00000000",
        "11111110",
        "00000011",
        "11110000",
        "00111110",
        "00001111",
        "00001110",
        "00110010",
        "11111111",
        "00000000",
        "11111110",
        "00000011",
        "11110000",
        "00111110",
        "00001111",
        "00001110",
        "00110010",
        "11111111",
        "00000000",
        "11111110",
        "00000011",
        "11110000",
        "11111111",
        "11111111"
        );
    SIGNAL sampled_poly : poly_t;
    SIGNAL absorb       : STD_LOGIC := '0';
    SIGNAL squeeze      : STD_LOGIC := '0';
    SIGNAL reset        : STD_LOGIC := '0';
    SIGNAL start        : STD_LOGIC := '0';
    SIGNAL busy         : STD_LOGIC;

    SIGNAL reset_done   : STD_LOGIC := '0';
    SIGNAL sample_done  : STD_LOGIC;
BEGIN
    -- --------------------------------------------------------------
    -- Connections to unit under test
    -- --------------------------------------------------------------
    UUT : ENTITY work.sample_ntt
        PORT MAP(
            clk     => clk,
            reset   => reset,
            start   => start,
            b       => dummy_in,
            a       => sampled_poly,
            busy    => busy,
            done    => sample_done
          );

    -- --------------------------------------------------------------
    -- Main process
    -- --------------------------------------------------------------    
    main : PROCESS
        VARIABLE absorb_cnt : INTEGER := 0;
    BEGIN
        test_runner_setup(runner, runner_cfg);  --Vunit test simulation starts
        WHILE done /= '1' LOOP
            WAIT UNTIL RISING_EDGE(clk);

            IF reset_done = '0' THEN
                reset <= '1';
                reset_done <= '1';
            ELSE
                IF reset = '1' THEN
                    start <= '1';
                    REPORT "start TEST";
                ELSE 
                    start <= '0';
                END IF;
                reset <= '0';

                IF sample_done = '1' THEN
                    REPORT "TEST done";
                    REPORT "poly coeff " & to_string(sampled_poly(0));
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