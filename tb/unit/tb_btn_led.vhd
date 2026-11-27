-------------------------------------------------------------------------------
-- tb_btn_led.vhd -- Unit test: BTNR -> debouncer -> led_toggle -> LD17
--
-- A bouncing button must toggle the LED exactly ONCE per press:
--   1. bouncing press   -> LED goes on (exactly one toggle)
--   2. bouncing release -> LED stays on
--   3. second press     -> LED goes off
--   4. short glitches   -> no effect
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;
use std.env.all;

entity tb_btn_led is
end entity tb_btn_led;

architecture sim of tb_btn_led is
    constant N          : positive := 8;      -- debounce time (cycles) for the test
    constant CLK_PERIOD : time     := 10 ns;

    signal clk     : std_logic := '0';
    signal rst     : std_logic := '1';
    signal btnr    : std_logic := '0';                      -- raw button
    signal btn_db  : std_logic_vector(0 downto 0);          -- debounced
    signal led     : std_logic;
    signal toggles : natural := 0;                          -- LED changes seen
    signal done    : boolean := false;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s);
        writeline(output, l);
    end procedure;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    u_db : entity work.debouncer
        generic map (WIDTH => 1, STABLE_CYCLES => N)
        port map (clk => clk, rst => rst, din(0) => btnr, dout => btn_db);

    u_led : entity work.led_toggle
        port map (clk => clk, rst => rst, btn => btn_db(0), led => led);

    -- count every change of the LED
    process (clk)
        variable prev : std_logic := '0';
    begin
        if rising_edge(clk) then
            if rst = '0' and led /= prev then
                toggles <= toggles + 1;
            end if;
            prev := led;
        end if;
    end process;

    process
        variable errors : natural := 0;

        procedure tick(cycles : natural := 1) is
        begin
            for i in 1 to cycles loop
                wait until falling_edge(clk);
            end loop;
        end procedure;

        procedure check(cond : boolean; msg : string) is
        begin
            if not cond then
                errors := errors + 1;
                print("[tb_btn_led] ERROR: " & msg);
            end if;
        end procedure;

        -- mechanical bounce: short random-looking pulses, ending at 'final'
        procedure bounce(final : std_logic) is
            type pattern_t is array (natural range <>) of natural;
            constant widths : pattern_t := (1, 2, 1, 3, 2, 1, 4, 1);
        begin
            for i in widths'range loop
                btnr <= not btnr;
                tick(widths(i));                       -- every pulse < N
            end loop;
            btnr <= final;
        end procedure;
    begin
        tick(3);
        rst <= '0';
        tick(3);
        check(led = '0', "LED must start off");

        -- 1. bouncing press
        bounce('1');
        tick(N + 5);
        check(led = '1', "LED should be on after the first press");
        check(toggles = 1, "first press toggled " & integer'image(toggles) & " times, expected 1");

        -- 2. bouncing release
        bounce('0');
        tick(N + 5);
        check(led = '1', "LED must stay on after release");
        check(toggles = 1, "release must not toggle the LED");

        -- 3. second press
        bounce('1');
        tick(N + 5);
        check(led = '0', "LED should be off after the second press");
        check(toggles = 2, "second press: " & integer'image(toggles) & " toggles, expected 2");
        bounce('0');
        tick(N + 5);

        -- 4. glitches only
        for i in 1 to 5 loop
            btnr <= '1'; tick(2);
            btnr <= '0'; tick(3);
        end loop;
        tick(N + 5);
        check(toggles = 2, "glitches must not toggle the LED");

        if errors = 0 then
            print("[tb_btn_led] PASS");
            done <= true;
            finish;
        else
            print("[tb_btn_led] FAIL (" & integer'image(errors) & " errors)");
            done <= true;
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
