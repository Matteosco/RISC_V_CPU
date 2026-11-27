-------------------------------------------------------------------------------
-- tb_imm_gen.vhd -- Self-checking unit test for imm_gen.vhd
--
-- The five immediate formats of RV32I (I, S, B, U, J), each with a positive,
-- a negative and the extreme values, so that every bit of the immediate is
-- taken from the right instruction bit and the sign is extended from bit 31.
-- The instruction words were encoded independently from the RISC-V
-- specification (Volume I, chapter 2.3).
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;
use std.env.all;
use work.riscv_pkg.all;

entity tb_imm_gen is
end entity tb_imm_gen;

architecture sim of tb_imm_gen is
    signal instr    : word_t := ZERO_WORD;
    signal imm_type : imm_type_t := IMM_I;
    signal imm      : word_t;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s); writeline(output, l);
    end procedure;
begin
    dut : entity work.imm_gen port map (instr => instr, imm_type => imm_type, imm => imm);

    process
        variable errors : natural := 0;
        variable n      : natural := 0;
        procedure t(ty : imm_type_t; w, expect : word_t; txt : string) is
        begin
            instr <= w; imm_type <= ty;
            wait for 1 ns;
            n := n + 1;
            if imm /= expect then
                errors := errors + 1;
                print("[tb_imm_gen] ERROR: " & txt & " (" & imm_type_t'image(ty) & "): imm = 0x" &
                      to_hstring(imm) & ", expected 0x" & to_hstring(expect));
            end if;
        end procedure;
    begin
        t(IMM_I, x"FFF10093", x"FFFFFFFF", "addi x1,x2,-1");
        t(IMM_I, x"7FF00093", x"000007FF", "addi x1,x0,2047");
        t(IMM_I, x"80032283", x"FFFFF800", "lw x5,-2048(x6)");
        t(IMM_S, x"FE21AC23", x"FFFFFFF8", "sw x2,-8(x3)");
        t(IMM_S, x"7E21AFA3", x"000007FF", "sw x2,2047(x3)");
        t(IMM_S, x"80908023", x"FFFFF800", "sb x9,-2048(x1)");
        t(IMM_B, x"FE000EE3", x"FFFFFFFC", "beq x0,x0,-4");
        t(IMM_B, x"7E209FE3", x"00000FFE", "bne x1,x2,+4094");
        t(IMM_B, x"8020C063", x"FFFFF000", "blt x1,x2,-4096");
        t(IMM_B, x"0041F0E3", x"00000800", "bgeu x3,x4,+2048");
        t(IMM_U, x"ABCDE0B7", x"ABCDE000", "lui x1,0xABCDE");
        t(IMM_U, x"00001117", x"00001000", "auipc x2,0x00001");
        t(IMM_J, x"FF9FF06F", x"FFFFFFF8", "jal x0,-8");
        t(IMM_J, x"7FE000EF", x"000007FE", "jal x1,+2046");
        t(IMM_J, x"800000EF", x"FFF00000", "jal x1,-1048576");
        t(IMM_J, x"7FFFF0EF", x"000FFFFE", "jal x1,+1048574");
        t(IMM_NONE, x"003100B3", x"00000000", "add x1,x2,x3");

        if errors = 0 then
            print("[tb_imm_gen] PASS (" & integer'image(n) & " cases)");
            finish;
        else
            print("[tb_imm_gen] FAIL (" & integer'image(errors) & " errors)");
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
