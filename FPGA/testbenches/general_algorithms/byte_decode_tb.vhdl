LIBRARY vunit_lib;
USE vunit_lib.run_pkg.ALL;
USE vunit_lib.string_ops.ALL;
context vunit_lib.vunit_context;

LIBRARY IEEE;
USE IEEE.STD_LOGIC_1164.ALL;
USE IEEE.NUMERIC_STD.ALL;
USE STD.textio.ALL;

USE work.mlkem_types_pkg.ALL;

ENTITY tb_decode IS
  GENERIC (
    runner_cfg       : STRING;
    pipeline         : INTEGER := 0;
    clk_period       : TIME := 20 ns
    );
END ENTITY;

ARCHITECTURE behavioral OF tb_decode is
    CONSTANT number_of_bits     : NATURAL := 12;

    TYPE test_data IS RECORD
        f   : poly_t;
        b   : byte_array_t(32*number_of_bits-1 DOWNTO 0);
    END RECORD test_data;

    TYPE out_data IS RECORD
        f   : poly_t;
    END RECORD out_data;

    TYPE pipeddata IS ARRAY(INTEGER RANGE <>) OF test_data;

    SIGNAL pipedout                         : pipeddata(0 TO pipeline);
    SIGNAL pipeddone                        : STD_LOGIC_VECTOR(0 TO pipeline);
    SIGNAL actual_data, out_conn            : out_data;
    SIGNAL ref_data, delayed_ref_data       : test_data;
    SIGNAL done, delayed_done               : STD_LOGIC := '0';
    SIGNAL data_count                       : INTEGER   := 0;

    SIGNAL clk                              : STD_LOGIC := '0';
BEGIN
    -- --------------------------------------------------------------
    -- Connections to unit under test
    -- --------------------------------------------------------------
    UUT : ENTITY work.byte_decode
        GENERIC MAP(
            d => number_of_bits
          )
        PORT MAP(
            b => ref_data.b,
            f => out_conn.f
          );

    -- --------------------------------------------------------------
    -- Main process
    -- --------------------------------------------------------------    
    main : PROCESS
    BEGIN
      test_runner_setup(runner, runner_cfg);  --Vunit test simulation starts
      WHILE delayed_done /= '1' LOOP
        WAIT UNTIL RISING_EDGE(clk);
        WAIT FOR 0.1 ns;
        IF data_count >= pipeline + 1 AND delayed_done = '0' THEN
            REPORT "TEST #" & to_string(data_count-pipeline) & 
                ": f(0) = " & to_string(delayed_ref_data.f(0));
            FOR i IN 0 TO 5 LOOP
                check_equal(UNSIGNED(actual_data.f(i)), UNSIGNED(delayed_ref_data.f(i)));
            END LOOP;
        END IF;
      END LOOP;

      test_runner_cleanup(runner);      -- Simulation ends here
    END PROCESS;

    -- --------------------------------------------------------------
    -- Create test data
    -- --------------------------------------------------------------
    create_test : PROCESS
        CONSTANT number_of_tests    : INTEGER := 3;

        TYPE test_array_t IS ARRAY (0 TO number_of_tests-1) of STD_LOGIC_VECTOR(number_of_bits-1 DOWNTO 0);

        -- VARIABLE input_array : test_array_t := (
        --     "11000",
        --     "10001"
        -- );

        -- VARIABLE ref_array : test_array_t := (
        --     "11000",
        --     "10001"
        -- );

        VARIABLE input_array : test_array_t := (
            "110000110001",
            "100011010101",
            "111111111111"
        );

        VARIABLE ref_array : test_array_t := (
            "110000110001",
            "100011010101",
            "001011111110"
        );

        VARIABLE bit_array      : STD_LOGIC_VECTOR(32*8*number_of_bits-1 DOWNTO 0);
    BEGIN
        WAIT UNTIL RISING_EDGE(clk);
        IF data_count = number_of_tests THEN
            done <= '1';
        ELSE
            FOR i IN 0 TO 255 LOOP  
                ref_data.f(i) <= (COEFF_WL-1 DOWNTO number_of_bits => '0') & ref_array(data_count);
                bit_array((i+1)*number_of_bits-1 DOWNTO i*number_of_bits) := input_array(data_count);
            END LOOP;
            ref_data.b <= bitstobytes(bit_array);
            data_count <= data_count + 1;
        END IF;        
    END PROCESS;

    storeoutput : PROCESS(clk)
    BEGIN
        IF RISING_EDGE(clk) THEN
            actual_data.f <= out_conn.f;
        END IF;
    END PROCESS;

    -- --------------------------------------------------------------
    -- Delay block for pipeline and clock generation
    -- --------------------------------------------------------------
    delayblock : PROCESS(clk)
        VARIABLE i : INTEGER;
    BEGIN
        IF RISING_EDGE(clk) THEN
        pipedout(0)  <= ref_data;
        pipeddone(0) <= done;
        IF pipeline >= 1 THEN

            FOR i IN 1 TO pipeline LOOP
            pipedout(i)  <= pipedout(i-1);
            pipeddone(i) <= pipeddone(i-1);
            END LOOP;
        END IF;
        END IF;
    END PROCESS;

    delayed_done <= pipeddone(pipeline);
    delayed_ref_data <= pipedout(pipeline);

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