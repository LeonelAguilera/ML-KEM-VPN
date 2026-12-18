-- description: The keccak unit implements the functions H, G, XOF, J and PRF, which are
--              based on SHA3-256, SHA3-512, SHAKE128 and SHAKE256. 
--              Because those use the same underlying keccak algorithms with different
--              input and output sizes as well as rates, this unit is called keccak.
-- author:      Julia Müller

-- ----------------------------------------------------------------------------------------
-- HOW TO USE
-- ----------------------------------------------------------------------------------------
-- - set mode
-- - reset for at least one cycle
-- - apply input data and set absorb high
-- - readin is acknowledged when next_in is high
--   -> (while both absorb and next_in are high, data can be fed each clock cycle)
-- - IMPORTANT: end of absorb is important for internal function and triggered by in_len < data_in_size,
--              if input is a multiple of data_in_size give it one additional clock cycle with 
--              absorb = '1' and in_len = 0
-- - Set squeeze high as long as you need new output
-- - Fresh data_out is indicated by out_ready
--   -> (while both squeeze and out_ready are high, data can be read each clock cycle)
-- ----------------------------------------------------------------------------------------

LIBRARY IEEE;
USE IEEE.STD_LOGIC_1164.ALL;
USE IEEE.NUMERIC_STD.ALL;

USE work.mlkem_types_pkg.ALL;
USE work.keccak_types_pkg.ALL;

-- GENERIC description
-- data_in_size:    Defines size of input data package (meaning number of parallel bytes)
-- data_out_size:   Defines size of output data package (meaning number of parallel bytes)


-- PORT description
-- clk:         Wow, look at this! A clock!
-- reset:       used to reset internal permutation state
--              active high reset
--              -> for H, G, J, PRF: reset at start of each "function call"
--              -> for XOF: reset only when new context is used
-- mode:        selects the SHA3 function that is used, defined in keccak_types_pkg -> set before reset to apply it
-- data_in:     input_data -> data_in_size bytes
-- in_len:      length of valid bytes of current input = index of first invalid byte
--              (valid bytes are expected at LSB end) -> used to signal end of absorb (and trigger internal padding and permutation)
-- absorb:      set high to indicate that data_in is ready (next_in being high indicates that 
--              entity is ready for next input)
-- squeeze:     set high to indicate that data_out should be given
--              (wait for out_ready to read data_out)
-- data_out:    hashed output data, all data_out_size bytes are valid always
--              The data_out array is filled starting from data_out(0)(0) upwards (kinda LSB ordering)
--              (only throw them away when you know what you're doing)
-- next_in:     stays high as long as the unit is ready to read new input data
-- out_ready:   stays high as long as the current output is ready
-- busy:        busy-flag in case FSM is used 

ENTITY keccak IS 
    GENERIC (
        data_in_size    : NATURAL;
        data_out_size   : NATURAL
    );
    PORT (
        clk         : IN  STD_LOGIC;
        reset       : IN  STD_LOGIC;
        mode        : IN  keccac_mode_t;
        data_in     : IN  byte_array_t (data_in_size-1 DOWNTO 0);
        in_len      : IN  NATURAL RANGE 0 TO data_in_size;
        absorb      : IN  STD_LOGIC;
        squeeze     : IN  STD_LOGIC;
        data_out    : OUT byte_array_t (data_out_size-1 DOWNTO 0);
        next_in     : OUT STD_LOGIC;
        out_ready   : OUT STD_LOGIC;
        busy        : OUT STD_LOGIC
    );
END ENTITY keccak;

-- ----------------------------------------------------------------------------------------
-- ----------------------------------------------------------------------------------------
-- ----------------------------------------------------------------------------------------

ARCHITECTURE dummy OF keccak IS 
    CONSTANT dummy_out : byte_array_t(8 DOWNTO 0) := ("11111111","00000000","11111110","00000011","11110000","00111110","00001111","00001110","00110010");
    SIGNAL flag_absorb_done : STD_LOGIC;
BEGIN
    busy <= '0';

    -- -------------------------------------
    -- ABSORB PROCESS
    -- -------------------------------------
    PROCESS(clk)
        VARIABLE absorb_count : INTEGER;
    BEGIN 
        IF RISING_EDGE(clk) THEN
            IF reset = '1' THEN
                absorb_count := 0;
                next_in <= '0';
                flag_absorb_done <= '0';
            ELSE 
                next_in <= '1';
                IF absorb_count < 5 THEN
                    absorb_count := absorb_count + 1;
                ELSIF absorb_count < 8 THEN
                    next_in <= '0';
                    absorb_count := absorb_count + 1;
                ELSE 
                    absorb_count := 0;
                END IF;
                IF absorb = '1' THEN
                    flag_absorb_done <= '0';
                    IF in_len < data_in_size THEN 
                        flag_absorb_done <= '1';
                    END IF;
                END IF;
            END IF;
        END IF;
    END PROCESS;

    -- -------------------------------------
    -- SQUEEZE PROCESS
    -- -------------------------------------
    PROCESS(clk)
        VARIABLE index_count : INTEGER;
        VARIABLE squeeze_count : INTEGER;
        VARIABLE output_count : INTEGER;
        VARIABLE continue : STD_LOGIC;
        VARIABLE var_out_ready : STD_LOGIC;
    BEGIN 
        IF RISING_EDGE(clk) THEN
            IF reset = '1' THEN
                squeeze_count := 0;
                out_ready <= '0';
                output_count := 0;
                index_count := 0;
                continue := '0';
                var_out_ready := '0';
            ELSE 
                -- simulates delay before next output can be read (in reality 24 rounds of permutation)
                IF continue = '0' AND flag_absorb_done = '1' THEN 
                    IF squeeze_count < 2 THEN 
                        squeeze_count := squeeze_count + 1;
                    ELSE 
                        continue := '1';
                    END IF;
                END IF;

                -- simulates interface
                IF squeeze = '1' AND out_ready = '1' THEN
                    var_out_ready := '0';
                END IF;

                IF var_out_ready = '0' AND continue = '1' THEN
                    FOR index IN output_count TO data_out_size-1 LOOP
                        IF index_count < 9 THEN
                            data_out(index) <= dummy_out(index_count);
                            index_count := index_count + 1;
                            output_count := output_count + 1;
                        ELSE 
                            index_count := 0;
                            squeeze_count := 0;
                            continue := '0';
                            EXIT;
                        END IF;
                    END LOOP;
                    IF output_count = data_out_size THEN
                        var_out_ready := '1';
                        output_count := 0;
                    ELSE 
                        var_out_ready := '0';
                    END IF;
                END IF;

                out_ready <= var_out_ready;
            END IF;
        END IF;
    END PROCESS;

END ARCHITECTURE dummy;

-- ----------------------------------------------------------------------------------------
-- ----------------------------------------------------------------------------------------
-- ----------------------------------------------------------------------------------------

ARCHITECTURE behavioral OF keccak IS 
    CONSTANT max_rate : NATURAL := 1344;
    SIGNAL capacity : NATURAL;
    SIGNAL keccak_buffer, perm_out : keccak_string_t;
    SIGNAL round_index : NATURAL RANGE 0 TO KECCAK_N_R-1;
    SIGNAL rate : NATURAL RANGE 1 TO max_rate;
    SIGNAL rate_overflow_buff : STD_LOGIC_VECTOR(data_in_size*8-1 DOWNTO 0);

    SIGNAL rate_buffer : STD_LOGIC_VECTOR(max_rate-1 DOWNTO 0);

    SIGNAL flag_absorb_done : STD_LOGIC;
    SIGNAL flag_padding_done : STD_LOGIC;
    SIGNAL flag_r_buff_full : STD_LOGIC;
    SIGNAL flag_r_buff_read : STD_LOGIC;
    SIGNAL flag_permutation_done : STD_LOGIC;
    SIGNAL flag_squeeze_new : STD_LOGIC;

BEGIN
    -- -------------------------------------
    -- SUB ENTITY DEFINITION
    -- -------------------------------------
    perm : ENTITY work.permutation
        PORT MAP(
            a_in        => keccak_buffer,
            round_index => round_index,
            a_out       => perm_out
        );
    
    -- -------------------------------------
    -- RESET OF "SHARED" VARIABLES
    -- -------------------------------------
    PROCESS(clk)
    BEGIN 
        IF RISING_EDGE(clk) THEN
            IF reset = '1' THEN
                CASE mode is
                    WHEN mode_g =>
                        rate <= 1600 - 1024;
                    WHEN mode_xof =>
                        rate <= 1600 - 256;
                    WHEN OTHERS =>
                        rate <= 1600 - 512;
                END CASE;
            END IF;
        END IF;
    END PROCESS;


    -- -------------------------------------
    -- ABSORB PROCESS
    -- -------------------------------------
    PROCESS(clk)
        TYPE absorb_state_t IS (READY, PADDING, FULL);
        VARIABLE absorb_count : NATURAL;
        VARIABLE overflow_count : NATURAL;
        VARIABLE padding_count : NATURAL;
        VARIABLE absorb_state : absorb_state_t;
    BEGIN 
        IF RISING_EDGE(clk) THEN
            IF reset = '1' THEN
                absorb_count := 0;
                overflow_count := 0;
                next_in <= '0';
                flag_absorb_done <= '0';
                flag_padding_done <= '0';
                flag_r_buff_full <= '0';
                absorb_state := READY;
                rate_buffer <= (OTHERS => '0');
            ELSE 
                CASE absorb_state IS
                    WHEN READY => 
                        IF absorb = '1' AND next_in = '1' THEN
                            flag_absorb_done <= '0';
                            overflow_count := 0;
                            -- read in data
                            FOR index IN 0 TO data_in_size*8-1 LOOP
                              IF index < in_len*8 THEN
                                IF absorb_count < rate THEN
                                    -- main buffer
                                    rate_buffer(absorb_count) <= data_in(index/8)(index MOD 8);
                                    absorb_count := absorb_count + 1;
                                ELSE 
                                    -- overflow buffer
                                    rate_overflow_buff(overflow_count) <= data_in(index/8)(index MOD 8);
                                    overflow_count := overflow_count + 1;
                                END IF;
                              END IF;
                            END LOOP;
                            -- Check for end of absorb
                            IF in_len < data_in_size THEN
                                absorb_state := PADDING;
                            END IF;
                        END IF;
                    WHEN PADDING =>
                        -- Extra padding for SHA-3
                        CASE mode IS 
                            WHEN mode_h | mode_g => 
                                --rate_buffer(absorb_count + 1 DOWNTO absorb_count) <= "10"; -- inverse padding for LSB logic
                                rate_buffer(absorb_count)     <= '0';
                                rate_buffer(absorb_count + 1) <= '1';
                                absorb_count := absorb_count + 2;
                            WHEN OTHERS => 
                                --rate_buffer(absorb_count + 3 DOWNTO absorb_count) <= "1111"; 
                                rate_buffer(absorb_count)     <= '1';
                                rate_buffer(absorb_count + 1) <= '1';
                                rate_buffer(absorb_count + 2) <= '1';
                                rate_buffer(absorb_count + 3) <= '1';
                                absorb_count := absorb_count + 4;
                        END CASE;

                        -- pad 10*1
                        rate_buffer(absorb_count) <= '1'; -- first 1
                        absorb_count := absorb_count + 1;
                        --WHILE absorb_count < rate LOOP
                         --   IF absorb_count = rate-1 THEN
                           --     rate_buffer(absorb_count) <= '1'; -- last 1
                            --ELSE 
                             --   rate_buffer(absorb_count) <= '0'; -- fill up with zeros
                            --END IF;
                            --absorb_count := absorb_count + 1;
                        --END LOOP;
                        padding_count := absorb_count;
                        FOR index IN 0 TO max_rate-1 LOOP
                            IF index >= padding_count AND index < rate THEN
                                IF index = rate-1 THEN
                                    rate_buffer(index) <= '1';
                                ELSE
                                    rate_buffer(index) <= '0';
                                END IF;
                            END IF;
                        END LOOP;
                        IF absorb_count < rate THEN
                            absorb_count := rate;
                        END IF;
                        flag_padding_done <= '1';
                    WHEN FULL => 
                        -- wait for permutation process to read buffer
                        IF flag_r_buff_read = '1' THEN
                            absorb_state := READY;
                            flag_r_buff_full <= '0';
                            absorb_count := 0;
                            -- Fill up buffer with overflow from before
                            --FOR index IN 0 TO overflow_count-1 LOOP
                            --    rate_buffer(absorb_count) <= rate_overflow_buff(absorb_count);
                            --    absorb_count := absorb_count + 1;
                            --END LOOP;
                            -- Check if absorb is done
                            
                            -- new loop
                            FOR index IN 0 TO data_in_size*8-1 LOOP
                                IF index < overflow_count THEN
                                    rate_buffer(index) <= rate_overflow_buff(index);
                                END IF;
                            END LOOP;
                            absorb_count := overflow_count;
                            IF flag_padding_done = '1' THEN
                                flag_absorb_done <= '1'; --> used by squeeze to check if squeeze is allowed
                                flag_padding_done <= '0';
                            END IF;
                        END IF;
                    WHEN OTHERS =>
                        --absorb_state := READY;
                END CASE;

                -- check if rate_buffer is full
                IF absorb_count = rate THEN
                    absorb_state := FULL;
                    flag_r_buff_full <= '1';
                    next_in <= '0';
                ELSE 
                    next_in <= '1';
                END IF;                   

            END IF;
        END IF;
    END PROCESS;

    -- -------------------------------------
    -- PERMUTATION PROCESS
    -- -------------------------------------
    PROCESS(clk)
        TYPE permutation_state_t IS (IDLE, BUSY);
        VARIABLE permutation_state : permutation_state_t;    
    BEGIN 
        IF RISING_EDGE(clk) THEN
            IF reset = '1' THEN
                flag_r_buff_read <= '0';
                round_index <= 0;
                flag_permutation_done <= '0';
                permutation_state := IDLE;
                keccak_buffer <= (OTHERS => '0');
            ELSE 
                flag_r_buff_read <= '0';
                CASE permutation_state IS
                    WHEN IDLE => 
                        keccak_buffer <= keccak_buffer;
                        IF flag_r_buff_full = '1' THEN
                            -- read rate buffer into keccak state
                            --keccak_buffer(rate-1 DOWNTO 0) <= keccak_buffer(rate-1 DOWNTO 0) XOR rate_buffer(rate-1 DOWNTO 0);
     
                        FOR index IN 0 TO max_rate-1 LOOP
                            IF index < rate THEN
                                keccak_buffer(index) <= keccak_buffer(index) XOR rate_buffer(index);
                            END IF;
                        END LOOP;
                            flag_r_buff_read <= '1';
                            round_index <= 0;
                            permutation_state := BUSY;
                            flag_permutation_done <= '0';
                        ELSIF flag_squeeze_new = '1' THEN
                            -- start new permutation to create new output
                            round_index <= 0;
                            permutation_state := BUSY;
                            flag_permutation_done <= '0';
                        END IF;
                    WHEN BUSY => 
                        keccak_buffer <= perm_out;
                        IF round_index < KECCAK_N_R-1 THEN
                            round_index <= round_index + 1;
                        ELSE 
                            permutation_state := IDLE;
                            flag_permutation_done <= '1';
                        END IF;
                    WHEN OTHERS => 
                        permutation_state := IDLE;
                END CASE;
            END IF;
        END IF;
    END PROCESS;

    -- -------------------------------------
    -- SQUEEZE PROCESS
    -- -------------------------------------
    PROCESS(clk)
        VARIABLE index_count : NATURAL;         -- index in keccak string
        VARIABLE output_count : NATURAL;        -- index in output buffer     
        VARIABLE var_out_ready : STD_LOGIC;
        VARIABLE var_flag_squeeze_new : STD_LOGIC;
    BEGIN 
        IF RISING_EDGE(clk) THEN
            IF reset = '1' THEN
                out_ready <= '0';
                output_count := 0;
                index_count := 0;
                var_out_ready := '0';
                var_flag_squeeze_new := '0';
                flag_squeeze_new <= '0';
            ELSE 
                -- interface
                IF squeeze = '1' AND out_ready = '1' THEN
                    var_out_ready := '0';
                END IF;
                IF var_flag_squeeze_new = '1' AND flag_permutation_done = '0' THEN
                    var_flag_squeeze_new := '0';
                END IF;

                IF var_out_ready = '0' AND flag_permutation_done = '1' AND flag_absorb_done = '1' THEN
                FOR STEP IN 0 TO data_out_size*8 LOOP    
                -- copy data from keccak string to output buffer
                    IF output_count < data_out_size*8 AND var_flag_squeeze_new = '0' THEN
                        -- check if keccak string has been entirely read
                        IF index_count < rate THEN
                            data_out(output_count/8)(output_count MOD 8) <= keccak_buffer(index_count);
                            index_count := index_count + 1;
                            output_count := output_count + 1;
                        ELSE 
                            index_count := 0;
                            var_flag_squeeze_new := '1';
                        END IF;
                    END IF;
                END LOOP;
                    -- check if output buffer is full
                    IF output_count = data_out_size*8 THEN
                        var_out_ready := '1';
                        output_count := 0;
                    ELSE 
                        var_out_ready := '0';
                    END IF;
                END IF;

                out_ready <= var_out_ready;
                flag_squeeze_new <= var_flag_squeeze_new;

            END IF;
        END IF;
    END PROCESS;

END ARCHITECTURE behavioral;