-------------------------------------------------------------------------------
-- tb_irq_ctrl.vhd -- Self-checking test of the interrupt controller in
-- io_ctrl.vhd, driven through the memory-mapped bus as the CPU does it
--
--   1. after reset no interrupt is pending and irq = 0
--   2. UART (bit 0, level): a received byte sets IRQ_PENDING bit 0; irq
--      stays 0 until IRQ_ENABLE bit 0 is set; reading UART_RX empties the
--      FIFO and the request goes away by itself; with two bytes it stays
--      until the second one is read
--   3. BTNC (bit 2, sticky): set on the press (after the debouncer), still
--      set after the release; writing 0 does not clear it, writing 1 does
--   4. SW5 (bit 3, sticky): set when the switch moves up; staying up does
--      not set it again after the clear; down and up again sets it
--   5. bit 1 is reserved and always reads 0
--   6. irq = OR(IRQ_PENDING and IRQ_ENABLE): every source alone and masked
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;
use work.riscv_pkg.all;

entity tb_irq_ctrl is
end entity tb_irq_ctrl;

architecture sim of tb_irq_ctrl is
    constant CLK_PERIOD : time     := 10 ns;
    constant CPB        : positive := 8;      -- UART clock cycles per bit
    constant DEB        : positive := 4;      -- debouncer: stable cycles
    signal clk  : std_logic := '0';
    signal rst  : std_logic := '1';
    signal sel, we, re : std_logic := '0';
    signal addr : std_logic_vector(7 downto 0) := (others => '0');
    signal be   : std_logic_vector(3 downto 0) := "0000";
    signal wdata, rdata : word_t := ZERO_WORD;
    signal irq  : std_logic;
    signal switches : std_logic_vector(15 downto 0) := (others => '0');
    signal buttons  : std_logic_vector(4 downto 0) := (others => '0');
    signal uart_rxd : std_logic := '1';
    signal done : boolean := false;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s); writeline(output, l);
    end procedure;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    dut : entity work.io_ctrl
        generic map (CLKS_PER_BIT => CPB, DEBOUNCE_CYCLES => DEB, I2C_QUARTER => 4)
        port map (clk => clk, rst => rst, sel => sel, addr => addr, we => we, re => re, be => be,
                  wdata => wdata, rdata => rdata, retire => '0', stall_evt => '0', flush_evt => '0',
                  irq => irq, switches => switches, buttons => buttons, buttons_clean => open,
                  leds => open, seg7_value => open, seg7_ctrl => open, uart_txd => open,
                  uart_rxd => uart_rxd, i2c_scl_o => open, i2c_sda_o => open,
                  tohost_valid => open, tohost_data => open, dbg_io => open);

    process
        variable errors : natural := 0;
        variable v : word_t;
        procedure check(cond : boolean; msg : string) is
        begin
            if not cond then
                errors := errors + 1;
                print("[tb_irq_ctrl] ERROR: " & msg);
            end if;
        end procedure;
        -- sw: one bus write (all byte enables)
        procedure bus_write(off : natural; d : word_t) is
        begin
            wait until falling_edge(clk);
            sel <= '1'; we <= '1'; be <= "1111"; addr <= std_logic_vector(to_unsigned(off, 8)); wdata <= d;
            wait until falling_edge(clk);
            sel <= '0'; we <= '0';
        end procedure;
        -- lw: address in one cycle, data in the next (registered read)
        procedure bus_read(off : natural; d : out word_t) is
        begin
            wait until falling_edge(clk);
            sel <= '1'; re <= '1'; addr <= std_logic_vector(to_unsigned(off, 8));
            wait until falling_edge(clk);
            sel <= '0'; re <= '0';
            d := rdata;
        end procedure;
        procedure pending(expect : std_logic_vector(3 downto 0); msg : string) is
            variable d : word_t;
        begin
            bus_read(IO_IRQ_PENDING, d);
            check(d = x"0000000" & expect, msg & ": IRQ_PENDING = " & to_string(d(3 downto 0)) &
                  ", expected " & to_string(expect));
        end procedure;
        procedure uart_send(b : std_logic_vector(7 downto 0)) is
        begin
            uart_rxd <= '0'; wait for CPB * CLK_PERIOD;
            for i in 0 to 7 loop
                uart_rxd <= b(i); wait for CPB * CLK_PERIOD;
            end loop;
            uart_rxd <= '1'; wait for 2 * CPB * CLK_PERIOD;
        end procedure;
        procedure settle is                     -- longer than synchroniser + debouncer
        begin
            wait for (DEB + 10) * CLK_PERIOD;
        end procedure;
    begin
        wait for 5 * CLK_PERIOD;
        wait until falling_edge(clk);
        rst <= '0';
        settle;

        -- 1.
        pending("0000", "1. after reset");
        check(irq = '0', "1. irq after reset");

        -- 2. UART, level-sensitive
        uart_send(x"35");
        pending("0001", "2. byte received");
        check(irq = '0', "2. irq with IRQ_ENABLE = 0");
        bus_write(IO_IRQ_ENABLE, x"00000001");
        wait for 1 ns;
        check(irq = '1', "2. irq not raised with bit 0 enabled");
        bus_read(IO_UART_RX, v);
        check(v = x"00000135", "2. UART_RX = 0x" & to_hstring(v) & ", expected 0x00000135");
        wait for 1 ns;
        check(irq = '0', "2. irq still high after the FIFO was emptied");
        pending("0000", "2. after the read");
        uart_send(x"41"); uart_send(x"42");
        bus_read(IO_UART_RX, v);
        wait for 1 ns;
        check(irq = '1', "2. irq dropped with one byte still in the FIFO");
        bus_read(IO_UART_RX, v);
        check(v = x"00000142", "2. second byte = 0x" & to_hstring(v));
        wait for 1 ns;
        check(irq = '0', "2. irq after the second read");

        -- 3. BTNC, sticky
        bus_write(IO_IRQ_ENABLE, x"00000004");
        buttons(0) <= '1'; settle;
        pending("0100", "3. BTNC pressed");
        check(irq = '1', "3. irq for BTNC");
        buttons(0) <= '0'; settle;
        pending("0100", "3. BTNC released (must stay pending)");
        bus_write(IO_IRQ_PENDING, x"00000000");
        pending("0100", "3. write 0 cleared it");
        bus_write(IO_IRQ_PENDING, x"00000004");
        pending("0000", "3. write 1 did not clear it");
        check(irq = '0', "3. irq after the clear");

        -- 4. SW5, sticky
        bus_write(IO_IRQ_ENABLE, x"00000008");
        switches(5) <= '1'; settle;
        pending("1000", "4. SW5 up");
        check(irq = '1', "4. irq for SW5");
        bus_write(IO_IRQ_PENDING, x"00000008");
        settle;
        pending("0000", "4. SW5 still up after the clear (no new event)");
        switches(5) <= '0'; settle;
        pending("0000", "4. SW5 moved down (not an event)");
        switches(5) <= '1'; settle;
        pending("1000", "4. SW5 up again");
        bus_write(IO_IRQ_PENDING, x"0000000F");                 -- also bit 1: nothing to clear

        -- 5. reserved bit
        bus_write(IO_IRQ_ENABLE, x"0000000F");
        bus_read(IO_IRQ_ENABLE, v);
        check(v = x"0000000F", "5. IRQ_ENABLE read back 0x" & to_hstring(v));
        pending("0000", "5. nothing pending (bit 1 reserved)");
        check(irq = '0', "5. irq with all sources enabled but none pending");

        -- 6. masking: BTNC pending, only the other sources enabled
        buttons(0) <= '1'; settle; buttons(0) <= '0'; settle;
        bus_write(IO_IRQ_ENABLE, x"0000000B");                  -- bits 0, 1, 3
        wait for 1 ns;
        check(irq = '0', "6. BTNC pending but masked: irq = 1");
        bus_write(IO_IRQ_ENABLE, x"00000004");
        wait for 1 ns;
        check(irq = '1', "6. BTNC pending and enabled: irq = 0");
        bus_write(IO_IRQ_PENDING, x"00000004");

        done <= true;
        if errors = 0 then
            print("[tb_irq_ctrl] PASS");
            finish;
        else
            print("[tb_irq_ctrl] FAIL (" & integer'image(errors) & " errors)");
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
