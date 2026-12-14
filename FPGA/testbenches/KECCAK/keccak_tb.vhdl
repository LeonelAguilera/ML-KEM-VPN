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


ENTITY keccak_tb IS
  GENERIC (
    runner_cfg       : STRING;
    file_msg         : STRING;
    file_hash        : STRING;
    clk_period       : TIME := 20 ns
    );
END ENTITY;

ARCHITECTURE behavioral OF keccak_tb IS
    -- General test 
    CONSTANT test_number    : NATURAL := 1;

    -- byte width of interface between keccak and tb
    CONSTANT data_in_size   : INTEGER := 3;
    CONSTANT data_out_size  : INTEGER := 3;

    -- signals to keccak unit
    SIGNAL clk              : STD_LOGIC := '0';
    SIGNAL reset            : STD_LOGIC;
    SIGNAL mode             : keccac_mode_t;
    SIGNAL data_in          : byte_array_t(data_in_size-1 DOWNTO 0);
    SIGNAL data_out         : byte_array_t(data_out_size-1 DOWNTO 0);
    SIGNAL in_len           : NATURAL RANGE 0 TO data_in_size;
    SIGNAL absorb           : STD_LOGIC;
    SIGNAL squeeze          : STD_LOGIC;
    SIGNAL next_in          : STD_LOGIC;
    SIGNAL out_ready        : STD_LOGIC;
    SIGNAL busy             : STD_LOGIC;

    -- signals for the test
    SIGNAL test_message     : byte_array_t(1599 DOWNTO 0) := (OTHERS => (OTHERS => '0'));
    SIGNAL test_hash        : byte_array_t(191 DOWNTO 0) := (OTHERS => (OTHERS => '0'));
    SIGNAL out_hash         : byte_array_t(191 DOWNTO 0) := (OTHERS => (OTHERS => '0'));
    SIGNAL flag_files_read  : STD_LOGIC := '0';
    SIGNAL msg_byte_cnt     : NATURAL;
    SIGNAL hash_byte_cnt    : NATURAL;
    
BEGIN
    -- --------------------------------------------------------------
    -- Connections to unit under test
    -- --------------------------------------------------------------
    UUT : ENTITY work.keccak(behavioral)
        GENERIC MAP(
            data_in_size    => data_in_size,
            data_out_size   => data_out_size
          )
        PORT MAP(
            clk         => clk,
            reset       => reset,
            mode        => mode,
            data_in     => data_in,
            in_len      => in_len,
            absorb      => absorb,
            squeeze     => squeeze,
            data_out    => data_out,
            next_in     => next_in,
            out_ready   => out_ready,
            busy        => busy
          );

    -- --------------------------------------------------------------
    -- Read test data files and set mode of keccak
    -- --------------------------------------------------------------  
    read_files : PROCESS
        FILE     text_msg           : TEXT OPEN READ_MODE IS file_msg;
        FILE     text_hash          : TEXT OPEN READ_MODE IS file_hash;
        VARIABLE Iline              : LINE;
        VARIABLE full_text          : LINE;
        VARIABLE chk_line           : lines_t;
        VARIABLE file_input_bit     : BIT;
        VARIABLE file_bit_cnt       : NATURAL;
        VARIABLE file_byte_cnt      : NATURAL;

        VARIABLE char_bits          : UNSIGNED(7 DOWNTO 0);
    BEGIN 
        WAIT UNTIL RISING_EDGE(clk);
        IF flag_files_read /= '1' THEN
            -- Read in message file
            full_text := new string'("");
            WHILE NOT(ENDFILE(text_msg)) LOOP
                READLINE(text_msg, Iline);
                full_text := new string'(full_text.all & Iline.all);
            END LOOP;
            chk_line := split(strip(full_text.all), ",");
            -- mode of keccak unit
            mode <= keccac_mode_t'VALUE(chk_line(0).all);
            -- read in message
            -- file_byte_cnt := 0;
            -- file_bit_cnt := 0;
            -- FOR index IN 0 TO chk_line(1)'length-1 LOOP
            --     IF chk_line(1)(index+1) = '1' THEN
            --         test_message(file_byte_cnt)(file_bit_cnt) <= '1';
            --     ELSE 
            --         test_message(file_byte_cnt)(file_bit_cnt) <= '0';
            --     END IF;
            --     IF file_bit_cnt = 7 THEN
            --         file_bit_cnt := 0;
            --         file_byte_cnt := file_byte_cnt + 1;
            --     ELSE 
            --         file_bit_cnt := file_bit_cnt + 1;
            --     END IF;
            -- END LOOP;
            -- -- only accept messages that have full bytes
            -- IF file_bit_cnt /= 0 THEN
            --     REPORT "only full byte messages should be used!" SEVERITY WARNING;
            -- END IF;
            -- msg_byte_cnt <= file_byte_cnt;
            file_byte_cnt := 0;

            FOR index IN chk_line(1)'RANGE LOOP

                char_bits := TO_UNSIGNED(CHARACTER'POS(chk_line(1)(index)), 8);

                FOR bit_index IN 0 TO 7 LOOP
                    test_message(file_byte_cnt)(bit_index) <= char_bits(bit_index);
                END LOOP;

                file_byte_cnt := file_byte_cnt + 1;

            END LOOP;


            -- Read in hash file
            full_text := new string'("");
            WHILE NOT(ENDFILE(text_hash)) LOOP
                READLINE(text_hash, Iline);
                full_text := new string'(full_text.all & Iline.all);
            END LOOP;
            file_byte_cnt := 0;
            file_bit_cnt := 0;
            FOR index IN 0 TO full_text'length - 1 LOOP
                IF full_text(index+1) = '1' THEN
                    test_hash(file_byte_cnt)(file_bit_cnt) <= '1';
                ELSE 
                    test_hash(file_byte_cnt)(file_bit_cnt) <= '0';
                END IF;
                IF file_bit_cnt = 7 THEN
                    file_bit_cnt := 0;
                    file_byte_cnt := file_byte_cnt + 1;
                ELSE 
                    file_bit_cnt := file_bit_cnt + 1;
                END IF;
            END LOOP;
            -- only accept hashes that have full bytes
            IF file_bit_cnt /= 0 THEN
                REPORT "only full byte hashes are possible!" SEVERITY WARNING;
            END IF;
            hash_byte_cnt <= file_byte_cnt;
            flag_files_read <= '1';
        END IF;

    END PROCESS;

    -- --------------------------------------------------------------
    -- Main process
    -- --------------------------------------------------------------    
    main : PROCESS
        TYPE state_tb_t IS (START, DEBUG_READ, FEED, READ_OUT, COMPARE);
        -- shared vars
        VARIABLE state              : state_tb_t := DEBUG_READ;
        VARIABLE test_finished      : STD_LOGIC := '0';
        VARIABLE test_counter       : NATURAL := 0;
        VARIABLE absorb_cnt         : NATURAL;
        VARIABLE var_in_len         : NATURAL;
        VARIABLE squeeze_cnt        : NATURAL;
    BEGIN
        test_runner_setup(runner, runner_cfg);  --Vunit test simulation starts
        reset <= '1';

        state := START;

        WHILE test_finished /= '1' LOOP
            WAIT UNTIL RISING_EDGE(clk);
            CASE state is
                WHEN START => -- ------------------------------------
                    IF reset = '1' AND flag_files_read = '1' THEN
                        reset <= '0';
                        absorb <= '0';
                        state := FEED;
                        absorb_cnt := 0;
                    END IF;

                WHEN DEBUG_READ => -- -------------------------------
                    test_counter := test_counter + 1;
                    IF test_counter > 10 THEN 
                        test_finished := '1';
                    END IF;
                    REPORT "test_message: " & to_string(test_message(0));
                    REPORT "test_hash: " & to_string(test_hash(0));

                WHEN FEED => -- -------------------------------------
                    absorb <= '1';
                    squeeze <= '0';
                    -- apply current input data
                    var_in_len := 0;
                    FOR index IN 0 TO data_in_size-1 LOOP
                        IF absorb_cnt+index < msg_byte_cnt THEN
                            data_in(index) <= test_message(absorb_cnt+index);
                            var_in_len := var_in_len+1;
                        END IF;
                    END LOOP;
                    in_len <= var_in_len;

                    -- read acknowledged -> increase absorb count
                    IF absorb = '1' AND next_in = '1' THEN
                        absorb_cnt := absorb_cnt + in_len;
                        -- check for end of absorb
                        IF in_len < data_in_size THEN 
                            state := READ_OUT;
                            absorb <= '0';
                            squeeze <= '1';
                            squeeze_cnt := 0;
                        END IF;
                    END IF;

                WHEN READ_OUT => -- ----------------------------------
                    absorb <= '0';
                    squeeze <= '1';
                    IF squeeze = '1' AND out_ready = '1' THEN
                        -- read output data
                        FOR index IN 0 TO data_out_size-1 LOOP
                            IF squeeze_cnt < hash_byte_cnt THEN
                                out_hash(squeeze_cnt) <= data_out(index);
                                squeeze_cnt := squeeze_cnt + 1;
                            ELSE 
                                state := COMPARE;
                            END IF;
                        END LOOP;
                    END IF;

                WHEN COMPARE => -- ----------------------------------
                    FOR index IN 0 TO hash_byte_cnt-1 LOOP
                        check_equal(out_hash(index), test_hash(index),"Byte mismatch at index " & INTEGER'IMAGE(index));
                    END LOOP;
                    test_finished := '1';
            END CASE;            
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