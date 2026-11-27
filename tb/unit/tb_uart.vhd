-------------------------------------------------------------------------------
-- tb_uart.vhd -- Self-checking test of the UART: uart_tx, and uart_tx ->
-- uart_rx in loopback (115200 baud, 8 data bits, no parity, 1 stop bit)
--
--   1. transmitter frame: an independent monitor samples tx in the middle
--      of every bit (checking that it has not changed since the start of
--      the bit): start bit = 0, 8 data bits LSB first, stop bit = 1
--   2. busy is high for exactly 10 bit times; start while busy is ignored
--   3. loopback: all 256 byte values, sent back to back, are received
--      correctly by uart_rx, with no framing error
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;

entity tb_uart is
end entity tb_uart;

architecture sim of tb_uart is
    constant CPB        : positive := 16;    -- clock cycles per bit (shortened for simulation)
    constant CLK_PERIOD : time     := 10 ns;
    constant BIT_T      : time     := CPB * CLK_PERIOD;

    signal clk   : std_logic := '0';
    signal rst   : std_logic := '1';
    signal start : std_logic := '0';
    signal data  : std_logic_vector(7 downto 0) := (others => '0');
    signal busy, tx : std_logic;
    signal rx_data : std_logic_vector(7 downto 0);
    signal rx_valid, rx_ferr : std_logic;
    signal done  : boolean := false;

    type byte_list_t is array (0 to 511) of std_logic_vector(7 downto 0);
    signal mon_got : byte_list_t;               -- bytes seen by the line monitor
    signal mon_n   : natural := 0;
    signal mon_err : natural := 0;
    signal rx_got  : byte_list_t;               -- bytes received by uart_rx
    signal rx_n    : natural := 0;
    signal ferr_n  : natural := 0;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s); writeline(output, l);
    end procedure;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    u_tx : entity work.uart_tx
        generic map (CLKS_PER_BIT => CPB)
        port map (clk => clk, rst => rst, start => start, data => data, busy => busy, tx => tx);

    u_rx : entity work.uart_rx
        generic map (CLKS_PER_BIT => CPB)
        port map (clk => clk, rst => rst, rx => tx, data => rx_data, valid => rx_valid,
                  frame_err => rx_ferr, dbg_rx => open, dbg_state => open, dbg_bit => open);

    -- 1. line monitor: waits for a falling edge (start bit), samples every
    --    bit in its middle and checks that tx is stable for the whole bit
    monitor : process
        variable b  : std_logic_vector(7 downto 0);
        procedure bit_ok(expect : std_logic; name : string) is
        begin
            if tx /= expect then
                mon_err <= mon_err + 1;
                print("[tb_uart] ERROR: " & name & " = " & std_logic'image(tx));
            end if;
        end procedure;
    begin
        wait until falling_edge(tx);
        wait for BIT_T / 2;
        bit_ok('0', "start bit");
        for i in 0 to 7 loop
            wait for BIT_T;
            b(i) := tx;
            if not tx'stable(BIT_T / 2 - 1 ns) then
                mon_err <= mon_err + 1;
                print("[tb_uart] ERROR: data bit " & integer'image(i) & " too short");
            end if;
        end loop;
        wait for BIT_T;
        bit_ok('1', "stop bit");
        mon_got(mon_n) <= b;
        mon_n <= mon_n + 1;            -- the next start bit is the next falling edge
    end process;

    process (clk)
    begin
        if rising_edge(clk) then
            if rx_valid = '1' then rx_got(rx_n) <= rx_data; rx_n <= rx_n + 1; end if;
            if rx_ferr = '1' then ferr_n <= ferr_n + 1; end if;
        end if;
    end process;

    process
        variable errors : natural := 0;
        variable t_busy : time;
        variable cycles : natural;
        procedure check(cond : boolean; msg : string) is
        begin
            if not cond then
                errors := errors + 1;
                print("[tb_uart] ERROR: " & msg);
            end if;
        end procedure;
        procedure send(b : std_logic_vector(7 downto 0)) is
        begin
            wait until falling_edge(clk) and busy = '0';
            data <= b; start <= '1';
            wait until falling_edge(clk);
            start <= '0';
        end procedure;
    begin
        wait for 5 * CLK_PERIOD;
        wait until falling_edge(clk);
        rst <= '0';
        wait for 2 * BIT_T;
        check(tx = '1', "line not idle (1) after reset");

        -- 2. busy length; a second start while busy is ignored
        data <= x"C3"; start <= '1';
        wait until falling_edge(clk);
        start <= '0';
        check(busy = '1', "busy not set by start");
        cycles := 0;
        while busy = '1' loop
            if cycles = 3 * CPB then                 -- in the middle of the frame
                data <= x"00"; start <= '1';
            else
                start <= '0';
            end if;
            wait until falling_edge(clk);
            cycles := cycles + 1;
        end loop;
        start <= '0';
        check(cycles = 10 * CPB, "busy lasted " & integer'image(cycles) & " cycles, expected " & integer'image(10 * CPB));
        wait for 2 * BIT_T;
        check(mon_n = 1 and mon_got(0) = x"C3", "first frame wrong on the line");
        check(rx_n = 1 and rx_got(0) = x"C3", "first frame not received");

        -- 3. all byte values back to back
        for v in 0 to 255 loop
            send(std_logic_vector(to_unsigned(v, 8)));
        end loop;
        wait until falling_edge(clk) and busy = '0';
        wait for 2 * BIT_T;
        check(mon_n = 257, "line monitor saw " & integer'image(mon_n) & " frames, expected 257");
        check(rx_n = 257, "uart_rx received " & integer'image(rx_n) & " bytes, expected 257");
        for v in 0 to 255 loop
            if rx_n > v + 1 then
                check(rx_got(v + 1) = std_logic_vector(to_unsigned(v, 8)), "byte " & integer'image(v) & " received wrong");
            end if;
            if mon_n > v + 1 then
                check(mon_got(v + 1) = std_logic_vector(to_unsigned(v, 8)), "byte " & integer'image(v) & " wrong on the line");
            end if;
        end loop;
        check(ferr_n = 0, integer'image(ferr_n) & " framing errors");
        check(mon_err = 0, integer'image(mon_err) & " errors in the frame format");

        done <= true;
        if errors = 0 then
            print("[tb_uart] PASS (257 frames)");
            finish;
        else
            print("[tb_uart] FAIL (" & integer'image(errors) & " errors)");
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
