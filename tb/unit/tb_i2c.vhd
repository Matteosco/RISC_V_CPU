-------------------------------------------------------------------------------
-- tb_i2c.vhd -- Self-checking test of the I2C master (i2c_master.vhd) with
-- the model of the ADT7420 temperature sensor (tb/adt7420_model.vhd) on an
-- open-drain bus with pull-ups, at the real board speed (50 MHz, 100 kHz).
-- tb/i2c_timing_check.vhd watches the bus during the whole test and stops
-- it at the first violation of the Standard-mode timing (UM10204, Table 11).
--
--   1. temperature read, as the program does it:
--        START, 0x96 (address 0x4B, write), 0x00 (register pointer),
--        repeated START, 0x97 (address, read), read MSB with ACK,
--        read LSB with NACK, STOP           -> MSB:LSB = TEMP_RAW
--   2. read of the ID register 0x0B          -> 0xCB
--   3. a write to an address with no device  -> nack = 1
--   4. busy is high while a command runs and a command sent while busy is
--      ignored
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;
use std.env.all;

entity tb_i2c is
end entity tb_i2c;

architecture sim of tb_i2c is
    constant CLK_PERIOD : time := 20 ns;                 -- 50 MHz, as on the board
    constant TEMP       : std_logic_vector(15 downto 0) := x"1A38";   -- 52.4375 C

    constant C_START : std_logic_vector(4 downto 0) := "00001";
    constant C_WRITE : std_logic_vector(4 downto 0) := "00010";
    constant C_READ  : std_logic_vector(4 downto 0) := "00100";
    constant C_STOP  : std_logic_vector(4 downto 0) := "01000";
    constant C_NACK  : std_logic_vector(4 downto 0) := "10000";

    signal clk  : std_logic := '0';
    signal rst  : std_logic := '1';
    signal cmd_valid : std_logic := '0';
    signal cmd  : std_logic_vector(4 downto 0) := (others => '0');
    signal tx_byte, rx_byte : std_logic_vector(7 downto 0) := (others => '0');
    signal busy, nack : std_logic;
    signal scl_o, sda_o, scl_i, sda_i : std_logic;
    signal scl, sda : std_logic;
    signal done : boolean := false;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s); writeline(output, l);
    end procedure;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    dut : entity work.i2c_master
        generic map (QUARTER => 125)
        port map (clk => clk, rst => rst, cmd_valid => cmd_valid, cmd => cmd, tx_byte => tx_byte,
                  rx_byte => rx_byte, busy => busy, nack => nack,
                  scl_o => scl_o, sda_o => sda_o, scl_i => scl_i, sda_i => sda_i);

    -- open-drain bus: pull-up resistors ('H'), devices only pull low
    scl <= 'H';
    sda <= 'H';
    scl <= '0' when scl_o = '0' else 'Z';
    sda <= '0' when sda_o = '0' else 'Z';
    scl_i <= '0' when scl = '0' else '1';
    sda_i <= '0' when sda = '0' else '1';

    u_sensor : entity work.adt7420_model
        generic map (TEMP_RAW => TEMP)
        port map (scl => scl, sda => sda);

    u_check : entity work.i2c_timing_check
        generic map (CLK_SIM => CLK_PERIOD, CLK_BOARD => 20 ns)
        port map (scl => scl, sda => sda);

    process
        variable errors : natural := 0;
        variable msb, lsb : std_logic_vector(7 downto 0);
        procedure check(cond : boolean; msg : string) is
        begin
            if not cond then
                errors := errors + 1;
                print("[tb_i2c] ERROR: " & msg);
            end if;
        end procedure;
        -- one command, as io_ctrl gives it; waits until it has finished
        procedure run(c : std_logic_vector(4 downto 0); b : std_logic_vector(7 downto 0) := x"00") is
        begin
            wait until falling_edge(clk);
            cmd <= c; tx_byte <= b; cmd_valid <= '1';
            wait until falling_edge(clk);
            cmd_valid <= '0';
            check(busy = '1', "busy not set by command " & to_string(c));
            wait until busy = '0';
        end procedure;
    begin
        wait for 10 * CLK_PERIOD;
        wait until falling_edge(clk);
        rst <= '0';
        wait for 10 us;

        -- 1. temperature read
        run(C_START or C_WRITE, x"96");          check(nack = '0', "1. no ACK for address 0x4B (write)");
        run(C_WRITE, x"00");                     check(nack = '0', "1. no ACK for the register pointer");
        run(C_START or C_WRITE, x"97");          check(nack = '0', "1. no ACK for address 0x4B (read)");
        run(C_READ);                             msb := rx_byte;
        run(C_READ or C_NACK or C_STOP);         lsb := rx_byte;
        check(msb & lsb = TEMP, "1. temperature 0x" & to_hstring(msb & lsb) & ", expected 0x" & to_hstring(TEMP));

        -- 2. ID register
        wait for 10 us;
        run(C_START or C_WRITE, x"96");
        run(C_WRITE, x"0B");
        run(C_START or C_WRITE, x"97");
        run(C_READ or C_NACK or C_STOP);
        check(rx_byte = x"CB", "2. ID register = 0x" & to_hstring(rx_byte) & ", expected 0xCB");

        -- 3. no device at address 0x50
        wait for 10 us;
        run(C_START or C_WRITE, x"A0");
        check(nack = '1', "3. address 0x50 acknowledged, but no device is there");
        run(C_STOP);

        -- 4. a command while busy is ignored
        wait for 10 us;
        wait until falling_edge(clk);
        cmd <= C_START or C_WRITE; tx_byte <= x"96"; cmd_valid <= '1';
        wait until falling_edge(clk);
        cmd_valid <= '0';
        wait for 20 us;                          -- in the middle of the byte
        cmd <= C_STOP; cmd_valid <= '1';
        wait until falling_edge(clk);
        cmd_valid <= '0';
        wait until busy = '0';
        check(nack = '0', "4. first command disturbed by the ignored one");
        wait for 100 us;                         -- the STOP must not run by itself
        check(busy = '0', "4. ignored command was executed later");
        run(C_STOP);

        wait for 10 us;
        done <= true;
        if errors = 0 then
            print("[tb_i2c] PASS (timing checked against UM10204 Table 11)");
            finish;
        else
            print("[tb_i2c] FAIL (" & integer'image(errors) & " errors)");
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
