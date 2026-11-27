-------------------------------------------------------------------------------
-- tb_comparator.vhd -- Self-checking unit test for comparator.vhd
--
-- The six branch conditions (beq, bne, blt, bge, bltu, bgeu) on equal values,
-- on small values and on values that compare differently as signed and as
-- unsigned numbers (e.g. -1 = 0xFFFFFFFF against 1). The unused funct3
-- codes 010 and 011 must never give a taken branch.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;
use std.env.all;
use work.riscv_pkg.all;

entity tb_comparator is
end entity tb_comparator;

architecture sim of tb_comparator is
    signal cond : std_logic_vector(2 downto 0) := "000";
    signal a, b : word_t := ZERO_WORD;
    signal taken : std_logic;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s); writeline(output, l);
    end procedure;
begin
    dut : entity work.comparator port map (cond_opcode => cond, rs1_value => a, rs2_value => b, branch_cond => taken);

    process
        variable errors : natural := 0;
        variable n      : natural := 0;
        type vec_t is array (natural range <>) of word_t;
        -- pairs (rs1, rs2) and the expected result of beq bne blt bge bltu bgeu
        constant A_V : vec_t := (x"00000005", x"00000003", x"00000005", x"FFFFFFFF", x"00000001", x"80000000", x"00000000");
        constant B_V : vec_t := (x"00000005", x"00000005", x"00000003", x"00000001", x"FFFFFFFF", x"7FFFFFFF", x"00000000");
        type res_t is array (natural range <>) of std_logic_vector(0 to 5);
        constant RES : res_t := (
            "100101",    --  5 vs 5          equal
            "011010",    --  3 < 5
            "010101",    --  5 > 3
            "011001",    -- -1 vs 1: signed less, unsigned greater
            "010110",    --  1 vs -1: signed greater, unsigned less
            "011001",    -- 0x80000000 vs 0x7FFFFFFF: signed less, unsigned greater
            "100101");   --  0 vs 0
        type f3_t is array (0 to 5) of std_logic_vector(2 downto 0);
        constant CODES : f3_t := ("000", "001", "100", "101", "110", "111");
        constant NAMES : string := "beq bne blt bge bltubgeu";
    begin
        for p in A_V'range loop
            a <= A_V(p); b <= B_V(p);
            for k in 0 to 5 loop
                cond <= CODES(k);
                wait for 1 ns;
                n := n + 1;
                if taken /= RES(p)(k) then
                    errors := errors + 1;
                    print("[tb_comparator] ERROR: " & NAMES(4 * k + 1 to 4 * k + 4) & " 0x" & to_hstring(A_V(p)) &
                          ", 0x" & to_hstring(B_V(p)) & " -> " & std_logic'image(taken));
                end if;
            end loop;
            for c in 0 to 1 loop                      -- funct3 010 / 011: not a branch
                cond <= "010" when c = 0 else "011";
                wait for 1 ns;
                n := n + 1;
                if taken /= '0' then
                    errors := errors + 1;
                    print("[tb_comparator] ERROR: unused funct3 gives a taken branch");
                end if;
            end loop;
        end loop;

        if errors = 0 then
            print("[tb_comparator] PASS (" & integer'image(n) & " cases)");
            finish;
        else
            print("[tb_comparator] FAIL (" & integer'image(errors) & " errors)");
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
