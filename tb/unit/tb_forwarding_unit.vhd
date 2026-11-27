-------------------------------------------------------------------------------
-- tb_forwarding_unit.vhd -- Self-checking unit test for forwarding_unit.vhd
--
-- fwd = "00" register file, "10" EX/MEM (instruction in MEM), "01" MEM/WB
-- (instruction in WB). Cases:
--   1. no match                         -> 00
--   2. rs1 / rs2 written by MEM         -> 10
--   3. rs1 / rs2 written by WB          -> 01
--   4. both MEM and WB write the source -> 10 (the most recent value)
--   5. matching rd but no write enable (store, branch, bubble) -> 00
--   6. source x0, even if rd = x0 is "written" -> 00
--   7. rs1 and rs2 forwarded from different stages at the same time
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;
use work.riscv_pkg.all;

entity tb_forwarding_unit is
end entity tb_forwarding_unit;

architecture sim of tb_forwarding_unit is
    signal rs1, rs2, mem_rd, wb_rd : reg_addr_t := "00000";
    signal mem_we, wb_we : std_logic := '0';
    signal fwd_a, fwd_b  : std_logic_vector(1 downto 0);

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
    dut : entity work.forwarding_unit
        port map (ex_rs1 => rs1, ex_rs2 => rs2, mem_rd => mem_rd, mem_rd_write_en => mem_we,
                  wb_rd => wb_rd, wb_rd_write_en => wb_we, fwd_a => fwd_a, fwd_b => fwd_b);

    process
        variable errors : natural := 0;
        variable n      : natural := 0;
        procedure t(txt : string; s1, s2, md : natural; mw : std_logic; wd : natural; ww : std_logic;
                    ea, eb : std_logic_vector(1 downto 0)) is
        begin
            rs1 <= r(s1); rs2 <= r(s2); mem_rd <= r(md); mem_we <= mw; wb_rd <= r(wd); wb_we <= ww;
            wait for 1 ns;
            n := n + 1;
            if fwd_a /= ea or fwd_b /= eb then
                errors := errors + 1;
                print("[tb_forwarding_unit] ERROR: " & txt & ": fwd_a = " & to_string(fwd_a) & ", fwd_b = " &
                      to_string(fwd_b) & ", expected " & to_string(ea) & ", " & to_string(eb));
            end if;
        end procedure;
    begin
        --  case                           rs1 rs2 memrd we  wbrd we   fwd_a fwd_b
        t("no match",                      1,  2,  3, '1',  4, '1',  "00", "00");
        t("rs1 from EX/MEM",               5,  2,  5, '1',  4, '1',  "10", "00");
        t("rs2 from EX/MEM",               1,  5,  5, '1',  4, '1',  "00", "10");
        t("rs1 from MEM/WB",               6,  2,  3, '1',  6, '1',  "01", "00");
        t("rs2 from MEM/WB",               1,  6,  3, '1',  6, '1',  "00", "01");
        t("both stages: EX/MEM wins",      7,  7,  7, '1',  7, '1',  "10", "10");
        t("MEM rd matches, no write",      8,  8,  8, '0',  4, '1',  "00", "00");
        t("WB rd matches, no write",       9,  9,  3, '1',  9, '0',  "00", "00");
        t("MEM no write, WB writes",      10, 10, 10, '0', 10, '1',  "01", "01");
        t("x0 is never forwarded",         0,  0,  0, '1',  0, '1',  "00", "00");
        t("rs1 from MEM, rs2 from WB",    11, 12, 11, '1', 12, '1',  "10", "01");
        t("rs1 from WB, rs2 from MEM",    12, 11, 11, '1', 12, '1',  "01", "10");
        t("x31",                          31, 31, 31, '1',  1, '1',  "10", "10");

        if errors = 0 then
            print("[tb_forwarding_unit] PASS (" & integer'image(n) & " cases)");
            finish;
        else
            print("[tb_forwarding_unit] FAIL (" & integer'image(errors) & " errors)");
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
