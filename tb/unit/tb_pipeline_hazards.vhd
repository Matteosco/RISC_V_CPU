-------------------------------------------------------------------------------
-- tb_pipeline_hazards.vhd -- Self-checking test of the data hazards in the
-- real pipeline (cpu_core with instruction and data memory models)
--
-- The program below creates every kind of dependence; the testbench records
-- the register writes in WB and the data memory, and checks the results:
--   * distance 1 (EX/MEM forwarding), distance 2 (MEM/WB forwarding),
--     distance 3 (write-through register file)
--   * store data forwarded from the instruction just before
--   * load-use on rs1 and rs2, load followed by a store of the loaded value,
--     load followed by a branch on it: one stall each (3 in total)
--   * load at distance 2: forwarded from MEM/WB with no stall
--   * a write to x0 is not forwarded (x0 stays 0)
--   * the link register of jal is forwarded to the next instruction
--   * the wrong-path instruction after the taken branch writes nothing
--
--   [00] addi x1,x0,5      x1 = 5
--   [01] addi x2,x1,1      x2 = 6     distance 1
--   [02] addi x3,x1,2      x3 = 7     distance 2
--   [03] addi x4,x1,3      x4 = 8     distance 3
--   [04] add  x5,x2,x3     x5 = 13
--   [05] sub  x6,x5,x1     x6 = 8
--   [06] sw   x6,0(x0)     mem[0] = 8 (store data forwarded)
--   [07] lw   x7,0(x0)     x7 = 8
--   [08] add  x8,x7,x7     x8 = 16    load-use (stall)
--   [09] lw   x9,0(x0)     x9 = 8
--   [0a] addi x10,x0,1     x10 = 1
--   [0b] add  x11,x9,x10   x11 = 9    load at distance 2 (no stall)
--   [0c] lw   x12,0(x0)    x12 = 8
--   [0d] sw   x12,4(x0)    mem[1] = 8 load-use on the store data (stall)
--   [0e] lw   x13,4(x0)    x13 = 8
--   [0f] beq  x13,x6,ok    taken      load-use on the branch (stall)
--   [10] addi x14,x0,1     wrong path: never written
--   [11] ok: addi x0,x1,7  x0 stays 0
--   [12] add  x15,x0,x1    x15 = 5    (not 12)
--   [13] jal  x16,next     x16 = 0x50
--   [14] next: addi x17,x16,0   x17 = 0x50 (link forwarded)
--   [15] end: jal x0,end
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;
use work.riscv_pkg.all;

entity tb_pipeline_hazards is
end entity tb_pipeline_hazards;

architecture sim of tb_pipeline_hazards is
    constant CLK_PERIOD : time := 10 ns;
    constant ROM : word_array_t(0 to 31) := (
        x"00500093", x"00108113", x"00208193", x"00308213",
        x"003102B3", x"40128333", x"00602023", x"00002383",
        x"00738433", x"00002483", x"00100513", x"00A485B3",
        x"00002603", x"00C02223", x"00402683", x"00668463",
        x"00100713", x"00708013", x"001007B3", x"0040086F",
        x"00080893", x"0000006F", others => x"0000006F");

    signal clk, rst : std_logic := '1';
    signal imem_addr, imem_rdata : word_t := ZERO_WORD;
    signal dbus_addr, dbus_wdata, dbus_rdata : word_t := ZERO_WORD;
    signal dbus_be  : std_logic_vector(3 downto 0);
    signal dbus_we, dbus_re : std_logic;
    signal retire, stall_evt, flush_evt, branch_evt : std_logic;
    signal wb_we : std_logic;
    signal wb_rd : reg_addr_t;
    signal wb_data : word_t;
    signal ram  : word_array_t(0 to 15) := (others => ZERO_WORD);
    signal regs : word_array_t(0 to 31) := (others => ZERO_WORD);
    signal written : std_logic_vector(31 downto 0) := (others => '0');
    signal n_stall : natural := 0;
    signal done : boolean := false;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s); writeline(output, l);
    end procedure;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    -- instruction memory (registered address, as the Block RAM)
    process (clk)
    begin
        if rising_edge(clk) then
            imem_rdata <= ROM(to_integer(unsigned(imem_addr(6 downto 2))));
        end if;
    end process;

    -- data memory: samples address and data at the EX->MEM edge, byte enables
    process (clk)
        variable i : natural;
    begin
        if rising_edge(clk) then
            i := to_integer(unsigned(dbus_addr(5 downto 2)));
            if dbus_we = '1' then
                for b in 0 to 3 loop
                    if dbus_be(b) = '1' then
                        ram(i)(8 * b + 7 downto 8 * b) <= dbus_wdata(8 * b + 7 downto 8 * b);
                    end if;
                end loop;
            end if;
            dbus_rdata <= ram(i);
        end if;
    end process;

    dut : entity work.cpu_core
        port map (
            clk => clk, rst => rst, en => '1', ext_irq => '0',
            imem_addr => imem_addr, imem_rdata => imem_rdata,
            dbus_addr => dbus_addr, dbus_wdata => dbus_wdata, dbus_be => dbus_be,
            dbus_we => dbus_we, dbus_re => dbus_re, dbus_rdata => dbus_rdata,
            retire => retire, stall_evt => stall_evt, flush_evt => flush_evt,
            branch_evt => branch_evt, dbg_pc_wb => open,
            dbg_pc_if => open, dbg_pc_id => open, dbg_pc_ex => open, dbg_pc_mem => open,
            dbg_valid => open, dbg_stall_now => open, dbg_flush_now => open,
            dbg_irq_now => open, dbg_csr => open,
            dbg_wb_we => wb_we, dbg_wb_rd => wb_rd, dbg_wb_data => wb_data);

    -- copy of the register file from the writes in WB
    process (clk)
    begin
        if rising_edge(clk) then
            if wb_we = '1' then
                regs(to_integer(unsigned(wb_rd))) <= wb_data;
                written(to_integer(unsigned(wb_rd))) <= '1';
            end if;
            if stall_evt = '1' then n_stall <= n_stall + 1; end if;
        end if;
    end process;

    process
        variable errors : natural := 0;
        procedure check(cond : boolean; msg : string) is
        begin
            if not cond then
                errors := errors + 1;
                print("[tb_pipeline_hazards] ERROR: " & msg);
            end if;
        end procedure;
        procedure reg(r : natural; expect : natural; why : string) is
        begin
            check(regs(r) = std_logic_vector(to_unsigned(expect, 32)),
                  "x" & integer'image(r) & " = 0x" & to_hstring(regs(r)) & ", expected " &
                  integer'image(expect) & " (" & why & ")");
        end procedure;
    begin
        wait for 3 * CLK_PERIOD;
        wait until falling_edge(clk);
        rst <= '0';
        wait for 60 * CLK_PERIOD;

        reg(1, 5, "addi");
        reg(2, 6, "distance 1, EX/MEM");
        reg(3, 7, "distance 2, MEM/WB");
        reg(4, 8, "distance 3, write-through");
        reg(5, 13, "x2 distance 3, x3 distance 2");
        reg(6, 8, "distance 1");
        check(ram(0) = x"00000008", "mem[0] = 0x" & to_hstring(ram(0)) & ", expected 8 (store data forwarding)");
        reg(7, 8, "load");
        reg(8, 16, "load-use on rs1 and rs2");
        reg(9, 8, "load");
        reg(10, 1, "addi");
        reg(11, 9, "load at distance 2");
        reg(12, 8, "load");
        check(ram(1) = x"00000008", "mem[1] = 0x" & to_hstring(ram(1)) & ", expected 8 (loaded value stored)");
        reg(13, 8, "load");
        check(written(14) = '0', "x14 written by the wrong-path instruction");
        reg(0, 0, "x0");
        reg(15, 5, "x0 must not be forwarded");
        reg(16, 16#50#, "jal link");
        reg(17, 16#50#, "link forwarded");
        check(n_stall = 3, integer'image(n_stall) & " load-use stalls, expected 3");

        done <= true;
        if errors = 0 then
            print("[tb_pipeline_hazards] PASS");
            finish;
        else
            print("[tb_pipeline_hazards] FAIL (" & integer'image(errors) & " errors)");
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
