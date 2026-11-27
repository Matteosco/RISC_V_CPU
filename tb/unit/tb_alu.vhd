-------------------------------------------------------------------------------
-- tb_alu.vhd -- Self-checking unit test for alu.vhd
--
-- Every one of the 10 operations with ordinary and corner-case operands:
-- overflow of ADD/SUB, signed against unsigned compare (SLT / SLTU),
-- arithmetic against logical right shift, shift amounts 0 and 31, and
-- shift amounts above 31 (only the 5 low bits of b count, as in RV32I).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;
use work.riscv_pkg.all;

entity tb_alu is
end entity tb_alu;

architecture sim of tb_alu is
    signal op     : alu_op_t := ALU_ADD;
    signal a, b   : word_t := ZERO_WORD;
    signal result : word_t;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s); writeline(output, l);
    end procedure;
begin
    dut : entity work.alu port map (alu_opcode => op, a => a, b => b, result => result);

    process
        variable errors : natural := 0;
        variable n      : natural := 0;
        procedure t(o : alu_op_t; x, y, expect : word_t) is
        begin
            op <= o; a <= x; b <= y;
            wait for 1 ns;
            n := n + 1;
            if result /= expect then
                errors := errors + 1;
                print("[tb_alu] ERROR: " & alu_op_t'image(o) & " 0x" & to_hstring(x) & ", 0x" &
                      to_hstring(y) & " = 0x" & to_hstring(result) & ", expected 0x" & to_hstring(expect));
            end if;
        end procedure;
    begin
        -- ADD / SUB, with wrap-around
        t(ALU_ADD,  x"00000005", x"00000003", x"00000008");
        t(ALU_ADD,  x"FFFFFFFF", x"00000001", x"00000000");
        t(ALU_ADD,  x"7FFFFFFF", x"00000001", x"80000000");
        t(ALU_SUB,  x"00000005", x"00000003", x"00000002");
        t(ALU_SUB,  x"00000003", x"00000005", x"FFFFFFFE");
        t(ALU_SUB,  x"80000000", x"00000001", x"7FFFFFFF");
        -- logic
        t(ALU_AND,  x"F0F0F0F0", x"FF00FF00", x"F000F000");
        t(ALU_OR,   x"F0F0F0F0", x"0F000F00", x"FFF0FFF0");
        t(ALU_XOR,  x"FFFF0000", x"FF00FF00", x"00FFFF00");
        t(ALU_XOR,  x"12345678", x"FFFFFFFF", x"EDCBA987");   -- xori -1 = not
        -- set less than: signed vs unsigned
        t(ALU_SLT,  x"FFFFFFFF", x"00000001", x"00000001");   -- -1 < 1
        t(ALU_SLTU, x"FFFFFFFF", x"00000001", x"00000000");   -- 0xFFFFFFFF > 1
        t(ALU_SLT,  x"00000001", x"FFFFFFFF", x"00000000");
        t(ALU_SLTU, x"00000001", x"FFFFFFFF", x"00000001");
        t(ALU_SLT,  x"80000000", x"7FFFFFFF", x"00000001");   -- most negative < most positive
        t(ALU_SLT,  x"00000007", x"00000007", x"00000000");   -- equal -> 0
        t(ALU_SLTU, x"00000000", x"00000001", x"00000001");   -- sltu rd,x0,rs = (rs /= 0)
        -- shifts
        t(ALU_SLL,  x"00000001", x"00000004", x"00000010");
        t(ALU_SLL,  x"00000001", x"0000001F", x"80000000");
        t(ALU_SLL,  x"12345678", x"00000000", x"12345678");
        t(ALU_SLL,  x"00000001", x"00000021", x"00000002");   -- 33: only bits 4..0 -> 1
        t(ALU_SRL,  x"80000000", x"0000001F", x"00000001");
        t(ALU_SRL,  x"F0000000", x"00000004", x"0F000000");   -- logical: zeros in
        t(ALU_SRA,  x"F0000000", x"00000004", x"FF000000");   -- arithmetic: sign in
        t(ALU_SRA,  x"70000000", x"00000004", x"07000000");
        t(ALU_SRA,  x"80000000", x"0000001F", x"FFFFFFFF");
        t(ALU_SRA,  x"80000000", x"00000420", x"80000000");   -- 0x420: low bits 0 -> no shift

        if errors = 0 then
            print("[tb_alu] PASS (" & integer'image(n) & " cases)");
            finish;
        else
            print("[tb_alu] FAIL (" & integer'image(errors) & " errors)");
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
