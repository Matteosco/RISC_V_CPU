-------------------------------------------------------------------------------
-- tb_uart_rx.vhd -- Self-checking unit test for uart_rx.vhd
--
--  1. all 256 byte values, back to back, at the nominal baud rate
--  2. sender 3 % faster and 3 % slower than the receiver (clock tolerance)
--  3. a glitch on the idle line shorter than half a bit -> ignored
--  4. a frame with a bad stop bit -> no byte, frame_err pulses
--  5. normal byte right after the bad frame -> received correctly
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;

entity tb_uart_rx is
end entity tb_uart_rx;

architecture sim of tb_uart_rx is
    constant CPB        : positive := 16;     -- clock cycles per bit
    constant CLK_PERIOD : time     := 10 ns;

    signal clk   : std_logic := '0';
    signal rst   : std_logic := '1';
    signal rx    : std_logic := '1';
    signal data  : std_logic_vector(7 downto 0);
    signal valid, ferr : std_logic;
    signal done  : boolean := false;

    -- bytes received, in order
    type byte_list_t is array (0 to 511) of std_logic_vector(7 downto 0);
    signal got     : byte_list_t;
    signal n_got   : natural := 0;
    signal n_ferr  : natural := 0;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s);
        writeline(output, l);
    end procedure;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    dut : entity work.uart_rx
        generic map (CLKS_PER_BIT => CPB)
        port map (clk => clk, rst => rst, rx => rx, data => data, valid => valid, frame_err => ferr);

    process (clk)
    begin
        if rising_edge(clk) then
            if valid = '1' then
                got(n_got) <= data;
                n_got <= n_got + 1;
            end if;
            if ferr = '1' then
                n_ferr <= n_ferr + 1;
            end if;
        end if;
    end process;

    process
        variable errors : natural := 0;

        -- send one frame; bit_time sets the sender's speed, stop = stop bit value
        procedure send(b : std_logic_vector(7 downto 0); bit_time : time; stop : std_logic := '1') is
        begin
            rx <= '0'; wait for bit_time;
            for i in 0 to 7 loop
                rx <= b(i); wait for bit_time;
            end loop;
            rx <= stop; wait for bit_time;
            rx <= '1';
        end procedure;

        procedure check(cond : boolean; msg : string) is
        begin
            if not cond then
                errors := errors + 1;
                print("[tb_uart_rx] ERROR: " & msg);
            end if;
        end procedure;

        constant BIT_T : time := CPB * CLK_PERIOD;
        variable base  : natural;
    begin
        wait for 5 * CLK_PERIOD;
        rst <= '0';
        wait for 3 * BIT_T;

        -- 1. every byte value, nominal speed, no gap between frames
        for v in 0 to 255 loop
            send(std_logic_vector(to_unsigned(v, 8)), BIT_T);
        end loop;
        wait for 2 * BIT_T;
        check(n_got = 256, "nominal: received " & integer'image(n_got) & " bytes, expected 256");
        for v in 0 to 255 loop
            if n_got > v then
                check(got(v) = std_logic_vector(to_unsigned(v, 8)), "nominal: byte " & integer'image(v) & " wrong");
            end if;
        end loop;

        -- 2. sender 3 % fast / 3 % slow
        base := n_got;
        send(x"A5", BIT_T * 97 / 100);
        wait for 2 * BIT_T;
        send(x"3C", BIT_T * 103 / 100);
        wait for 2 * BIT_T;
        check(n_got = base + 2, "clock tolerance: bytes missing");
        if n_got = base + 2 then
            check(got(base) = x"A5", "3 % fast: wrong byte");
            check(got(base + 1) = x"3C", "3 % slow: wrong byte");
        end if;

        -- 3. glitch on the idle line (a quarter of a bit)
        base := n_got;
        rx <= '0'; wait for BIT_T / 4; rx <= '1';
        wait for 12 * BIT_T;
        check(n_got = base, "glitch was taken as a start bit");

        -- 4. bad stop bit
        base := n_got;
        send(x"77", BIT_T, '0');
        wait for 3 * BIT_T;
        check(n_got = base, "frame with bad stop bit was accepted");
        check(n_ferr = 1, "frame_err did not pulse");

        -- 5. recovers afterwards
        send(x"5A", BIT_T);
        wait for 2 * BIT_T;
        check(n_got = base + 1 and got(base) = x"5A", "no recovery after the bad frame");

        if errors = 0 then
            print("[tb_uart_rx] PASS");
            done <= true;
            finish;
        else
            print("[tb_uart_rx] FAIL (" & integer'image(errors) & " errors)");
            done <= true;
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
