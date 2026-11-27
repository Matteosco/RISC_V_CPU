-------------------------------------------------------------------------------
-- tb_sync_fifo.vhd -- Self-checking unit test for sync_fifo.vhd
-- (16-byte FIFO of the UART; rdata shows the oldest byte, rd_en removes it)
--
--   1. empty after reset, not full
--   2. 16 writes: full; a 17th write is ignored
--   3. 16 reads return the bytes in the order written; then empty
--   4. a read of an empty FIFO is ignored (nothing breaks)
--   5. read and write in the same cycle keep the number of bytes
--   6. 100 bytes through the FIFO: the pointers wrap around correctly
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;

entity tb_sync_fifo is
end entity tb_sync_fifo;

architecture sim of tb_sync_fifo is
    constant CLK_PERIOD : time := 10 ns;
    signal clk  : std_logic := '0';
    signal rst  : std_logic := '1';
    signal wr_en, rd_en : std_logic := '0';
    signal wdata, rdata : std_logic_vector(7 downto 0);
    signal empty, full  : std_logic;
    signal done : boolean := false;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s); writeline(output, l);
    end procedure;
    function b(n : natural) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(n mod 256, 8));
    end function;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    dut : entity work.sync_fifo
        port map (clk => clk, rst => rst, wr_en => wr_en, wdata => wdata, rd_en => rd_en,
                  rdata => rdata, empty => empty, full => full);

    process
        variable errors : natural := 0;
        variable next_in, next_out : natural := 0;
        procedure check(cond : boolean; msg : string) is
        begin
            if not cond then
                errors := errors + 1;
                print("[tb_sync_fifo] ERROR: " & msg);
            end if;
        end procedure;
        procedure cycle is
        begin
            wait until falling_edge(clk);
            wr_en <= '0'; rd_en <= '0';
        end procedure;
    begin
        wdata <= (others => '0');
        wait until falling_edge(clk);
        wait until falling_edge(clk);
        rst <= '0';

        check(empty = '1' and full = '0', "1. not empty after reset");          -- 1

        for i in 0 to 15 loop                                                  -- 2
            wr_en <= '1'; wdata <= b(16#A0# + i);
            cycle;
            check(empty = '0', "2. empty after a write");
            check((full = '1') = (i = 15), "2. full = " & std_logic'image(full) & " after " & integer'image(i + 1) & " writes");
        end loop;
        wr_en <= '1'; wdata <= x"FF";
        cycle;
        check(full = '1', "2. not full after the ignored write");

        for i in 0 to 15 loop                                                  -- 3
            check(rdata = b(16#A0# + i), "3. read " & integer'image(i) & ": 0x" & to_hstring(rdata) &
                  ", expected 0x" & to_hstring(b(16#A0# + i)));
            rd_en <= '1';
            cycle;
        end loop;
        check(empty = '1' and full = '0', "3. not empty after 16 reads (the 17th write was stored?)");

        rd_en <= '1';                                                          -- 4
        cycle;
        check(empty = '1' and full = '0', "4. read of an empty FIFO changed the flags");

        wr_en <= '1'; wdata <= x"11"; cycle;                                   -- 5
        wr_en <= '1'; wdata <= x"22"; rd_en <= '1'; cycle;
        check(empty = '0' and rdata = x"22", "5. read + write: expected one byte (0x22) left");
        rd_en <= '1'; cycle;
        check(empty = '1', "5. not empty at the end");

        for i in 0 to 99 loop                                                  -- 6
            wr_en <= '1'; wdata <= b(next_in); next_in := next_in + 1;
            if empty = '0' and (i mod 3 /= 0 or next_in - next_out > 12) then   -- between 0 and 13 bytes
                check(rdata = b(next_out), "6. byte " & integer'image(next_out) & " wrong");
                rd_en <= '1'; next_out := next_out + 1;
            end if;
            cycle;
        end loop;
        while empty = '0' loop
            check(rdata = b(next_out), "6. byte " & integer'image(next_out) & " wrong");
            rd_en <= '1'; next_out := next_out + 1;
            cycle;
        end loop;
        check(next_out = 100, "6. " & integer'image(next_out) & " bytes came out, expected 100");

        done <= true;
        if errors = 0 then
            print("[tb_sync_fifo] PASS");
            finish;
        else
            print("[tb_sync_fifo] FAIL (" & integer'image(errors) & " errors)");
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
