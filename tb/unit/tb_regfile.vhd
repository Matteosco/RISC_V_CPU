-------------------------------------------------------------------------------
-- tb_regfile.vhd -- Self-checking unit test for regfile.vhd
--
--   1. write all 31 registers x1..x31 and read them back on both ports
--   2. x0 always reads 0, also right after a write to x0
--   3. write-through: in the cycle of a write, a read of the same register
--      already returns the new value (WB -> ID in the same cycle)
--   4. with we = 0 nothing is written
--   5. the two read ports are independent
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;
use work.riscv_pkg.all;

entity tb_regfile is
end entity tb_regfile;

architecture sim of tb_regfile is
    constant CLK_PERIOD : time := 10 ns;
    signal clk  : std_logic := '0';
    signal rs1_addr, rs2_addr, rd_addr : reg_addr_t := "00000";
    signal rs1_data, rs2_data, rd_data : word_t;
    signal we   : std_logic := '0';
    signal done : boolean := false;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s); writeline(output, l);
    end procedure;
    function r(n : natural) return reg_addr_t is
    begin
        return std_logic_vector(to_unsigned(n, 5));
    end function;
    function pattern(n : natural) return word_t is      -- a different value per register
    begin
        return std_logic_vector(to_unsigned(n * 16#01010101# + 16#00A0B000#, 32));
    end function;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    dut : entity work.regfile
        port map (clk => clk, rs1_addr => rs1_addr, rs2_addr => rs2_addr, rs1_data => rs1_data,
                  rs2_data => rs2_data, we => we, rd_addr => rd_addr, rd_data => rd_data);

    process
        variable errors : natural := 0;
        procedure check(cond : boolean; msg : string) is
        begin
            if not cond then
                errors := errors + 1;
                print("[tb_regfile] ERROR: " & msg);
            end if;
        end procedure;
    begin
        rd_data <= ZERO_WORD;
        wait until falling_edge(clk);

        -- 1. write x1..x31
        for i in 1 to 31 loop
            we <= '1'; rd_addr <= r(i); rd_data <= pattern(i);
            wait until falling_edge(clk);
        end loop;
        we <= '0';
        for i in 0 to 31 loop
            rs1_addr <= r(i); rs2_addr <= r(31 - i);           -- 5. different registers on the two ports
            wait for 1 ns;
            if i = 0 then
                check(rs1_data = ZERO_WORD, "x0 is not 0 on port 1");
            else
                check(rs1_data = pattern(i), "x" & integer'image(i) & " = 0x" & to_hstring(rs1_data) & " on port 1");
            end if;
            if 31 - i = 0 then
                check(rs2_data = ZERO_WORD, "x0 is not 0 on port 2");
            else
                check(rs2_data = pattern(31 - i), "x" & integer'image(31 - i) & " = 0x" & to_hstring(rs2_data) & " on port 2");
            end if;
        end loop;

        -- 2. writing x0 has no effect, also not through the write-through path
        wait until falling_edge(clk);
        we <= '1'; rd_addr <= r(0); rd_data <= x"DEADBEEF";
        rs1_addr <= r(0); rs2_addr <= r(0);
        wait for 1 ns;
        check(rs1_data = ZERO_WORD and rs2_data = ZERO_WORD, "x0 forwarded during a write to x0");
        wait until falling_edge(clk);
        we <= '0';
        wait for 1 ns;
        check(rs1_data = ZERO_WORD, "x0 changed after a write");

        -- 3. write-through: new value visible in the same cycle, on both ports
        we <= '1'; rd_addr <= r(7); rd_data <= x"12345678";
        rs1_addr <= r(7); rs2_addr <= r(7);
        wait for 1 ns;
        check(rs1_data = x"12345678", "no write-through on port 1 (read 0x" & to_hstring(rs1_data) & ")");
        check(rs2_data = x"12345678", "no write-through on port 2");
        wait until falling_edge(clk);
        we <= '0';
        wait for 1 ns;
        check(rs1_data = x"12345678", "x7 not stored after the write-through cycle");

        -- 4. we = 0: no write
        rd_addr <= r(9); rd_data <= x"FFFFFFFF"; rs1_addr <= r(9);
        wait until falling_edge(clk);
        wait for 1 ns;
        check(rs1_data = pattern(9), "x9 written with we = 0");

        done <= true;
        if errors = 0 then
            print("[tb_regfile] PASS");
            finish;
        else
            print("[tb_regfile] FAIL (" & integer'image(errors) & " errors)");
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
