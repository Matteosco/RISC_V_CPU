-------------------------------------------------------------------------------
-- tb_if_stage.vhd -- Self-checking test of the instruction fetch (IF) stage
--
-- The real cpu_core runs a short program from a synchronous instruction
-- memory model (one-cycle read, as the Block RAM). The testbench watches the
-- PC in IF (dbg_pc_if) and the instructions that retire, and checks:
--   1. after reset the fetch starts at 0x00 and goes on with PC + 4
--   2. the instructions retire in program order: [00] [01], the loop
--      [02] [03] five times, [04], then [06] [07] [08] [09]
--   3. the wrong-path instruction [05] (after the jump) never retires
--   4. a misprediction redirects IF: the first taken bne and the first jal
--      flush the pipeline, then the branch target buffer predicts them and
--      IF goes 0x0C -> 0x08 directly, without a flush
--   5. during a load-use stall the PC holds for one cycle
--   6. with the clock enable at 0 (debug mode) the PC does not move
--
-- Program (word address: instruction):
--   [00] addi x1,x0,5     [01] addi x2,x0,0
--   [02] loop: addi x2,x2,1               [03] bne x2,x1,loop
--   [04] jal x0,skip      [05] addi x3,x0,99   (wrong path)
--   [06] skip: lw x4,0(x0)   [07] add x5,x4,x4 (load-use)
--   [08] addi x6,x0,7     [09] end: jal x0,end
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;
use work.riscv_pkg.all;

entity tb_if_stage is
end entity tb_if_stage;

architecture sim of tb_if_stage is
    constant CLK_PERIOD : time := 10 ns;

    constant ROM : word_array_t(0 to 15) := (
        x"00500093", x"00000113", x"00110113", x"fe111ee3",
        x"0080006f", x"06300193", x"00002203", x"004202b3",
        x"00700313", x"0000006f", others => x"0000006f");

    signal clk, rst : std_logic := '1';
    signal en       : std_logic := '1';
    signal imem_addr, imem_rdata : word_t := ZERO_WORD;
    signal dbus_addr, dbus_wdata, dbus_rdata : word_t := ZERO_WORD;
    signal dbus_be  : std_logic_vector(3 downto 0);
    signal dbus_we, dbus_re : std_logic;
    signal retire, stall_evt, flush_evt, branch_evt : std_logic;
    signal pc_if, pc_wb : word_t;
    signal stall_now : std_logic;
    signal wb_we : std_logic;
    signal wb_rd : reg_addr_t;
    signal wb_data : word_t;
    signal done : boolean := false;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s); writeline(output, l);
    end procedure;
    function hx(w : word_t) return string is
    begin
        return to_hstring(w);
    end function;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    -- instruction memory: registers the address, like the Block RAM
    process (clk)
    begin
        if rising_edge(clk) then
            imem_rdata <= ROM(to_integer(unsigned(imem_addr(5 downto 2))));
        end if;
    end process;

    -- data memory: word 0 holds 3 (read by lw x4,0(x0))
    process (clk)
    begin
        if rising_edge(clk) then
            if en = '1' then
                dbus_rdata <= x"00000003";
            end if;
        end if;
    end process;

    dut : entity work.cpu_core
        port map (
            clk => clk, rst => rst, en => en, ext_irq => '0',
            imem_addr => imem_addr, imem_rdata => imem_rdata,
            dbus_addr => dbus_addr, dbus_wdata => dbus_wdata, dbus_be => dbus_be,
            dbus_we => dbus_we, dbus_re => dbus_re, dbus_rdata => dbus_rdata,
            retire => retire, stall_evt => stall_evt, flush_evt => flush_evt,
            branch_evt => branch_evt, dbg_pc_wb => pc_wb,
            dbg_pc_if => pc_if, dbg_pc_id => open, dbg_pc_ex => open, dbg_pc_mem => open,
            dbg_valid => open, dbg_stall_now => stall_now, dbg_flush_now => open,
            dbg_irq_now => open, dbg_csr => open,
            dbg_wb_we => wb_we, dbg_wb_rd => wb_rd, dbg_wb_data => wb_data);

    process
        variable errors : natural := 0;
        procedure check(cond : boolean; msg : string) is
        begin
            if not cond then
                errors := errors + 1;
                print("[tb_if_stage] ERROR: " & msg);
            end if;
        end procedure;

        type nat_list is array (natural range <>) of natural;
        constant EXPECT : nat_list := (0, 1, 2, 3, 2, 3, 2, 3, 2, 3, 2, 3, 4, 6, 7, 8, 9);
        variable n_ret    : natural := 0;
        variable n_flush  : natural := 0;
        variable n_stall  : natural := 0;
        variable n_pred   : natural := 0;   -- 0x0C -> 0x08 without a flush
        variable prev_pc  : word_t;
        variable prev_stall, prev_flush : std_logic := '0';
        variable x3_written : boolean := false;
        variable x5 : word_t := ZERO_WORD;
        variable w  : natural;
    begin
        wait for 3 * CLK_PERIOD;
        wait until falling_edge(clk);
        rst <= '0';

        -- 1. sequential fetch from the reset vector
        check(pc_if = x"00000000", "first fetch at 0x" & hx(pc_if) & ", expected 0x00000000");
        wait until falling_edge(clk);
        check(pc_if = x"00000004", "second fetch at 0x" & hx(pc_if) & ", expected 0x00000004");
        wait until falling_edge(clk);
        check(pc_if = x"00000008", "third fetch at 0x" & hx(pc_if) & ", expected 0x00000008");
        prev_pc := pc_if;

        -- run the program, sampling once per cycle
        for c in 0 to 80 loop
            wait until falling_edge(clk);
            -- 5. load-use stall: the PC of the stalled cycle is fetched again
            if prev_stall = '1' then
                check(pc_if = prev_pc, "PC moved during a load-use stall");
            end if;
            -- 4. predicted taken branch: IF goes from [03] to [02] directly
            if prev_pc = x"0000000C" and pc_if = x"00000008" and prev_flush = '0' and flush_evt = '0' then
                n_pred := n_pred + 1;
            end if;
            if retire = '1' then
                w := to_integer(unsigned(pc_wb(31 downto 2)));
                if n_ret <= EXPECT'high then
                    check(w = EXPECT(n_ret), "retire #" & integer'image(n_ret) & ": [" &
                          integer'image(w) & "], expected [" & integer'image(EXPECT(n_ret)) & "]");
                end if;
                check(w /= 5, "wrong-path instruction [05] retired");
                n_ret := n_ret + 1;
            end if;
            if wb_we = '1' and wb_rd = "00011" then x3_written := true; end if;
            if wb_we = '1' and wb_rd = "00101" then x5 := wb_data; end if;
            if flush_evt = '1' then n_flush := n_flush + 1; end if;
            if stall_evt = '1' then n_stall := n_stall + 1; end if;
            prev_pc := pc_if; prev_stall := stall_now; prev_flush := flush_evt;
        end loop;

        -- 2., 3.
        check(n_ret >= EXPECT'length, "only " & integer'image(n_ret) & " instructions retired");
        check(not x3_written, "x3 written by the wrong-path instruction");
        check(x5 = x"00000006", "x5 = 0x" & hx(x5) & ", expected 0x00000006 (load-use result)");
        -- 4. mispredictions: first bne taken, last bne not taken, first jal,
        --    first 'jal end'; the three middle loop iterations are predicted
        check(n_flush = 4, integer'image(n_flush) & " flushes, expected 4");
        check(n_pred >= 3, "loop branch predicted only " & integer'image(n_pred) & " times, expected 3");
        check(n_stall = 1, integer'image(n_stall) & " load-use stalls, expected 1");

        -- 6. clock enable low: the PC holds
        prev_pc := pc_if;
        en <= '0';
        for c in 1 to 5 loop
            wait until falling_edge(clk);
            check(pc_if = prev_pc, "PC moved with en = 0");
            check(retire = '0', "an instruction retired with en = 0");
        end loop;
        en <= '1';

        if errors = 0 then
            print("[tb_if_stage] PASS");
        else
            print("[tb_if_stage] FAIL (" & integer'image(errors) & " errors)");
        end if;
        done <= true;
        if errors /= 0 then
            assert false report "FAIL" severity failure;
        end if;
        finish;
    end process;
end architecture sim;
