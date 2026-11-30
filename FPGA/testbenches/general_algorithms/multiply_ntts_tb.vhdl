library vunit_lib;
use vunit_lib.run_pkg.all;
use vunit_lib.string_ops.all;
context vunit_lib.vunit_context;
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use STD.textio.all;
LIBRARY work;
USE work.mlkem_types_pkg.ALL;


ENTITY multiply_ntts_tb IS
    GENERIC (
        runner_cfg       : STRING;
        pipeline         : INTEGER := 0;
        file_name        : STRING;
        clk_period       : TIME := 20 NS
    );
END multiply_ntts_tb;

ARCHITECTURE tb OF multiply_ntts_tb IS
    TYPE multiply_ntts_data IS RECORD
        f: poly_t;
		g: poly_t;
		h: poly_t;
		
    END RECORD multiply_ntts_data;

    SIGNAL data1, ref_data: multiply_ntts_data;
    SIGNAL done, delayeddone: STD_LOGIC := '0';
    SIGNAL clk: STD_LOGIC := '0';
    SIGNAL data_count : INTEGER := 0;
    
    SIGNAL h, h_d : poly_t;
		

    FILE intext: TEXT OPEN read_mode IS file_name;
    TYPE pipeddata IS ARRAY(INTEGER RANGE <>) OF multiply_ntts_data;
    SIGNAL pipedout : pipeddata(0 TO pipeline);
    SIGNAL pipeddone : STD_LOGIC_VECTOR(0 TO pipeline);
BEGIN
    -- Show information about passing tests as well
    SHOW(GET_LOGGER(DEFAULT_CHECKER), DISPLAY_HANDLER, PASS);

    -- Do not stop on failing tests. Useful here as we test many different inputs.
    DISABLE_STOP(GET_LOGGER(DEFAULT_CHECKER), ERROR);

    -- Read inputs, operation, and expected outputs from file
    read_inputs : PROCESS
        VARIABLE iline: LINE;
        VARIABLE chk_line: LINES_T;
        VARIABLE array_elements: LINES_T;
        VARIABLE file_f_element: INTEGER;
VARIABLE file_g_element: INTEGER;
VARIABLE file_h_element: INTEGER;

    BEGIN
        WAIT UNTIL rising_edge(clk);
        IF NOT(ENDFILE(intext)) THEN
            READLINE(intext, iline);
            chk_line := SPLIT(STRIP(iline.ALL), ";");


			array_elements := SPLIT(STRIP(chk_line(0).ALL), ",");
			FOR i IN 0 TO 255 LOOP
				READ(array_elements(i), file_f_element);
				data1.f(i) <= STD_LOGIC_VECTOR(TO_UNSIGNED(file_f_element, COEFF_WL));
			END LOOP;



			array_elements := SPLIT(STRIP(chk_line(1).ALL), ",");
			FOR i IN 0 TO 255 LOOP
				READ(array_elements(i), file_g_element);
				data1.g(i) <= STD_LOGIC_VECTOR(TO_UNSIGNED(file_g_element, COEFF_WL));
			END LOOP;



			array_elements := SPLIT(STRIP(chk_line(2).ALL), ",");
			FOR i IN 0 TO 255 LOOP
				READ(array_elements(i), file_h_element);
				data1.h(i) <= STD_LOGIC_VECTOR(TO_UNSIGNED(file_h_element, COEFF_WL));
			END LOOP;




            data_count <= data_count + 1;
        ELSE
            done <= '1';
        END IF;
    END PROCESS;

    delayblock: PROCESS(clk)
        VARIABLE i: INTEGER;
    BEGIN
        IF RISING_EDGE(clk) THEN
            pipedout(0) <= data1;
            pipeddone(0) <= done;

            IF pipeline >= 1 THEN
                FOR i IN 1 TO pipeline LOOP
                    pipedout(i) <= pipedout(i - 1);
                    pipeddone(i) <= pipeddone(i - 1);
                END LOOP;
            END IF;
        END IF;
    END PROCESS;

    delayeddone <= pipeddone(pipeline);
    ref_data    <= pipedout(pipeline);

    storeoutput: PROCESS(clk)
    BEGIN
        IF RISING_EDGE(clk) THEN
			h_d <= h;

        END IF;
    END PROCESS;

    clk_gen: PROCESS
    BEGIN
        clk <= NOT(clk);
        WAIT FOR clk_period;
    END PROCESS clk_gen;

    dut: ENTITY work.multiply_ntts
        
        PORT MAP(
			f => data1.f,
			g => data1.g,
			h => h
        );

    main: PROCESS
    BEGIN
        TEST_RUNNER_SETUP(RUNNER, RUNNER_CFG);
        WHILE delayeddone /= '1' LOOP
            WAIT UNTIL RISING_EDGE(clk);
            IF data_count >= PIPELINE + 1 AND delayeddone = '0' THEN
                WAIT FOR 0.1 NS;
				-- CHECK_EQUAL(h_d, ref_data.h, "Inputs: [THIS IS A PLACEHOLDER, TO GET INPUT DISPLAY MODIFY THE TESTBENCH DIRECTLY]");
                FOR index IN 0 TO 255 LOOP
                    CHECK_EQUAL(UNSIGNED(h_d(index)), UNSIGNED(ref_data.h(index)), "Inputs: [THIS IS A PLACEHOLDER, TO GET INPUT DISPLAY MODIFY THE TESTBENCH DIRECTLY]");
                END LOOP;

            END IF;
        END LOOP;

        TEST_RUNNER_CLEANUP(RUNNER);
    END PROCESS main;
END ARCHITECTURE;
