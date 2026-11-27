-------------------------------------------------------------------------------
-- tb_hazard_unit.vhd -- Self-checking unit test for hazard_unit.vhd
--
--   1. no hazard                                    -> nothing
--   2. load in EX, its rd used as rs1 / rs2 in ID   -> stall (PC and IF/ID
--      hold, bubble into ID/EX)
--   3. the same with a non-load in EX              -> no stall (forwarding)
--   4. load to x0                                   -> no stall
--   5. matching register field that the instruction does not read
--      (uses_rs = 0, e.g. lui or jal)               -> no stall
--   6. mispredict       -> flush IF/ID, ID/EX and EX/MEM
--   7. interrupt taken  -> flush IF/ID, ID/EX and EX/MEM (EX cancelled)
--   8. mret             -> flush IF/ID and ID/EX only (mret completes)
--   9. load-use and redirect in the same cycle      -> the flush wins, no stall
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;
use work.riscv_pkg.all;

entity tb_hazard_unit is
end entity tb_hazard_unit;

architecture sim of tb_hazard_unit is
    signal id_rs1, id_rs2, ex_rd : reg_addr_t := "00000";
    signal u1, u2, is_load, mis, irq, mret : std_logic := '0';
    signal stall_if, stall_id, flush_id, flush_ex, flush_mem : std_logic;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s); writeline(output, l);
    end procedure;
    function r(n : natural) return reg_addr_t is
    begin
        return std_logic_vector(to_unsigned(n, 5));
    end function;
begin
    dut : entity work.hazard_unit
        port map (id_rs1 => id_rs1, id_rs2 => id_rs2, id_uses_rs1 => u1, id_uses_rs2 => u2,
                  ex_rd => ex_rd, ex_is_load => is_load, mispredict => mis, irq_take => irq,
                  mret_take => mret, stall_if => stall_if, stall_id => stall_id,
                  flush_id => flush_id, flush_ex => flush_ex, flush_mem => flush_mem);

    process
        variable errors : natural := 0;
        variable n      : natural := 0;
        -- expect = stall_if stall_id flush_id flush_ex flush_mem
        procedure t(txt : string; s1 : natural; us1 : std_logic; s2 : natural; us2 : std_logic;
                    rd : natural; ld, m, i, mr : std_logic; expect : std_logic_vector(4 downto 0)) is
            variable got : std_logic_vector(4 downto 0);
        begin
            id_rs1 <= r(s1); u1 <= us1; id_rs2 <= r(s2); u2 <= us2; ex_rd <= r(rd);
            is_load <= ld; mis <= m; irq <= i; mret <= mr;
            wait for 1 ns;
            n := n + 1;
            got := stall_if & stall_id & flush_id & flush_ex & flush_mem;
            if got /= expect then
                errors := errors + 1;
                print("[tb_hazard_unit] ERROR: " & txt & ": got " & to_string(got) & ", expected " &
                      to_string(expect) & "  (stall_if stall_id flush_id flush_ex flush_mem)");
            end if;
        end procedure;
    begin
        --  case                              rs1 use rs2 use  rd  load mis irq mret   expected
        t("no hazard",                        1, '1', 2, '1',  3, '1', '0', '0', '0', "00000");
        t("load-use on rs1",                  3, '1', 2, '1',  3, '1', '0', '0', '0', "11010");
        t("load-use on rs2",                  1, '1', 3, '1',  3, '1', '0', '0', '0', "11010");
        t("ALU result used: forwarding",      3, '1', 3, '1',  3, '0', '0', '0', '0', "00000");
        t("load to x0",                       0, '1', 0, '1',  0, '1', '0', '0', '0', "00000");
        t("rs field not read (lui/jal)",      3, '0', 3, '0',  3, '1', '0', '0', '0', "00000");
        t("rs2 field not read (addi)",        1, '1', 3, '0',  3, '1', '0', '0', '0', "00000");
        t("mispredict",                       1, '1', 2, '1',  3, '0', '1', '0', '0', "00111");
        t("interrupt taken",                  1, '1', 2, '1',  3, '0', '0', '1', '0', "00111");
        t("mret",                             1, '1', 2, '1',  3, '0', '0', '0', '1', "00110");
        t("load-use + mispredict",            3, '1', 2, '1',  3, '1', '1', '0', '0', "00111");
        t("load-use + interrupt",             3, '1', 2, '1',  3, '1', '0', '1', '0', "00111");
        t("load-use + mret",                  3, '1', 2, '1',  3, '1', '0', '0', '1', "00110");

        if errors = 0 then
            print("[tb_hazard_unit] PASS (" & integer'image(n) & " cases)");
            finish;
        else
            print("[tb_hazard_unit] FAIL (" & integer'image(errors) & " errors)");
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
