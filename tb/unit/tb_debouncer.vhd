-------------------------------------------------------------------------------
-- tb_debouncer.vhd -- Self-checking unit test for debouncer.vhd
--
--  1. bouncing press shorter than STABLE_CYCLES   -> output must stay 0
--  2. bounce, then a clean press                  -> output goes to 1, with
--                                                    exactly the expected latency
--  3. bouncing release                            -> output stays 1 until stable
--  4. clean release                               -> output goes back to 0
--  5. two buttons at once                         -> handled independently
--  6. single-cycle glitch                         -> ignored
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;
use std.env.all;

entity tb_debouncer is
end entity tb_debouncer;

architecture sim of tb_debouncer is
    constant N          : positive := 8;      -- STABLE_CYCLES for the test
    constant CLK_PERIOD : time     := 10 ns;
    constant LATENCY    : natural  := N + 2;  -- sync (2) + stable count (N)

    signal clk  : std_logic := '0';
    signal rst  : std_logic := '1';
    signal din  : std_logic_vector(1 downto 0) := "00";
    signal dout : std_logic_vector(1 downto 0);
    signal done : boolean := false;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s);
        writeline(output, l);
    end procedure;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    dut : entity work.debouncer
        generic map (WIDTH => 2, STABLE_CYCLES => N)
        port map (clk => clk, rst => rst, din => din, dout => dout);

    process
        variable errors : natural := 0;

        procedure tick(cycles : natural := 1) is
        begin
            for i in 1 to cycles loop
                wait until rising_edge(clk);
            end loop;
            wait for 1 ns;   -- look at outputs after the edge
        end procedure;

        procedure check(cond : boolean; msg : string) is
        begin
            if not cond then
                errors := errors + 1;
                print("[tb_debouncer] ERROR: " & msg);
            end if;
        end procedure;

        variable t : natural;
    begin
        tick(3);
        rst <= '0';
        tick(2);

        -- 1. bouncing press: every pulse shorter than N -> output stays 0
        for i in 1 to 6 loop
            din(0) <= '1'; tick(N / 2);
            check(dout(0) = '0', "bounce (press) leaked to output");
            din(0) <= '0'; tick(2);
            check(dout(0) = '0', "bounce (press) leaked to output");
        end loop;
        tick(LATENCY);
        check(dout(0) = '0', "output changed after bounce only");

        -- 2. clean press: output must rise exactly LATENCY cycles later
        din(0) <= '1';
        t := 0;
        while dout(0) = '0' and t < 4 * LATENCY loop
            tick; t := t + 1;
        end loop;
        check(dout(0) = '1', "clean press not detected");
        check(t = LATENCY, "press latency " & integer'image(t) &
                           " cycles, expected " & integer'image(LATENCY));

        -- 3. bouncing release: output stays 1
        for i in 1 to 6 loop
            din(0) <= '0'; tick(N / 2);
            check(dout(0) = '1', "bounce (release) leaked to output");
            din(0) <= '1'; tick(2);
        end loop;
        check(dout(0) = '1', "output dropped during release bounce");

        -- 4. clean release
        din(0) <= '0';
        tick(LATENCY);
        check(dout(0) = '0', "clean release not detected");

        -- 5. two buttons independently
        din <= "11";
        tick(LATENCY);
        check(dout = "11", "both buttons should be pressed");
        din(1) <= '0';
        tick(LATENCY);
        check(dout = "01", "only button 0 should remain pressed");
        din(0) <= '0';
        tick(LATENCY);
        check(dout = "00", "both buttons should be released");

        -- 6. one-cycle glitch
        din(1) <= '1'; tick(1); din(1) <= '0';
        tick(2 * LATENCY);
        check(dout(1) = '0', "single-cycle glitch leaked to output");

        if errors = 0 then
            print("[tb_debouncer] PASS");
            done <= true;
            finish;
        else
            print("[tb_debouncer] FAIL (" & integer'image(errors) & " errors)");
            done <= true;
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
