-- description: decodes a byte-array into a polynomial
--              LSB ordering!
-- author:      Julia Müller

LIBRARY IEEE;
USE IEEE.STD_LOGIC_1164.ALL;
USE IEEE.NUMERIC_STD.ALL;

USE work.mlkem_types_pkg.ALL;

-- GENERIC description
-- d:           Number of valid/used bits in input polynomial


-- PORT description
-- b:           Input bit array 
-- f:           Output polynomial with LSB logic (f(0) has b(0) as LSB)

ENTITY byte_decode IS 
    GENERIC (
        d : NATURAL RANGE 1 TO 12
    );

    PORT (
        b : IN byte_array_t(32*d-1 DOWNTO 0);
        f : OUT  poly_t
    );
END ENTITY byte_decode;

ARCHITECTURE parallel OF byte_decode IS
    SIGNAL bit_array : STD_LOGIC_VECTOR(32*d*8-1 DOWNTO 0);
BEGIN
    bit_array <= bytestobits(b);

    PROCESS(bit_array)
        VARIABLE temp : coeff_t;
        VARIABLE calc_temp : integer;
    BEGIN
        FOR coeff_index IN f'RANGE LOOP
            temp := (OTHERS => '0');
            temp(d-1 DOWNTO 0) := bit_array((coeff_index+1)*d-1 DOWNTO coeff_index*d); 
            -- modulo q if needed
            IF to_integer(unsigned(temp)) > MLKEM_Q THEN 
                calc_temp := to_integer(unsigned(temp)) - MLKEM_Q;
                temp := std_logic_vector(to_unsigned(calc_temp, COEFF_WL));
            END IF;

            f(coeff_index) <= temp;
        END LOOP;
    END PROCESS;

END ARCHITECTURE parallel;