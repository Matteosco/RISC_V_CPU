-------------------------------------------------------------------------------
-- tb_csr_unit.vhd -- Self-checking unit test for csr_unit.vhd
-- (machine-mode CSRs, interrupt entry and mret)
--
--   1. reset values: mstatus.MPP = 11, misa = RV32I, the others 0
--   2. csrrw / csrrs / csrrc, register and immediate forms; rdata = old value
--   3. csrrs / csrrc with rs1 = x0 only read (no write)
--   4. mtvec and mepc keep bits 1..0 at 0; mip is read only and shows the
--      interrupt line; a CSR that is not implemented reads 0
--   5. irq_req = MIE and MEIE and line, for every combination
--   6. interrupt entry: mepc = PC, mcause = 0x8000000B, MPIE = MIE, MIE = 0
--   7. mret: MIE = MPIE, MPIE = 1
--   8. an interrupt in the same cycle as a CSR write wins (the write is lost)
--   9. with the clock enable at 0 nothing changes
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use std.env.all;
use work.riscv_pkg.all;

entity tb_csr_unit is
end entity tb_csr_unit;

architecture sim of tb_csr_unit is
    constant CLK_PERIOD : time := 10 ns;
    signal clk  : std_logic := '0';
    signal rst  : std_logic := '1';
    signal en   : std_logic := '1';
    signal csr_valid, csr_imm, trap, mret, ext_irq : std_logic := '0';
    signal csr_op    : csr_op_t := CSR_NONE;
    signal csr_addr  : csr_addr_t := (others => '0');
    signal rs1_field : reg_addr_t := "00000";
    signal rs1_val, trap_pc : word_t := ZERO_WORD;
    signal rdata, mtvec, mepc : word_t;
    signal irq_req   : std_logic;
    signal bits      : std_logic_vector(2 downto 0);   -- MEIE, MPIE, MIE
    signal done      : boolean := false;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s); writeline(output, l);
    end procedure;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    dut : entity work.csr_unit
        port map (clk => clk, rst => rst, en => en, csr_valid => csr_valid, csr_op => csr_op,
                  csr_imm => csr_imm, csr_addr => csr_addr, rs1_field => rs1_field, rs1_val => rs1_val,
                  rdata => rdata, trap => trap, trap_pc => trap_pc, mret => mret, ext_irq => ext_irq,
                  irq_req => irq_req, mtvec => mtvec, mepc => mepc, dbg_bits => bits);

    process
        variable errors : natural := 0;
        procedure check(cond : boolean; msg : string) is
        begin
            if not cond then
                errors := errors + 1;
                print("[tb_csr_unit] ERROR: " & msg);
            end if;
        end procedure;
        function read_csr_name(a : csr_addr_t) return string is
        begin
            return "CSR 0x" & to_hstring(a);
        end function;
        -- read a CSR (combinational rdata, nothing written); ends on a falling edge
        procedure rd(a : csr_addr_t; expect : word_t; msg : string) is
        begin
            csr_valid <= '0'; csr_addr <= a;
            wait for 1 ns;
            check(rdata = expect, msg & ": " & read_csr_name(a) & " = 0x" & to_hstring(rdata) &
                  ", expected 0x" & to_hstring(expect));
            wait until falling_edge(clk);          -- inputs change only at falling edges
        end procedure;
        -- one CSR instruction in EX for one clock cycle; returns the old value
        procedure op(o : csr_op_t; a : csr_addr_t; src : word_t; field : natural; imm : std_logic;
                     old : out word_t) is
        begin
            csr_valid <= '1'; csr_op <= o; csr_addr <= a; rs1_val <= src;
            rs1_field <= std_logic_vector(to_unsigned(field, 5)); csr_imm <= imm;
            wait for 1 ns;
            old := rdata;
            wait until falling_edge(clk);
            csr_valid <= '0'; csr_op <= CSR_NONE;
        end procedure;
        variable old : word_t;
    begin
        wait until falling_edge(clk);
        wait until falling_edge(clk);
        rst <= '0';

        -- 1. reset values
        rd(CSR_MSTATUS,  x"00001800", "1. reset");
        rd(CSR_MISA,     x"40000100", "1. reset");
        rd(CSR_MIE,      ZERO_WORD,   "1. reset");
        rd(CSR_MTVEC,    ZERO_WORD,   "1. reset");
        rd(CSR_MEPC,     ZERO_WORD,   "1. reset");
        rd(CSR_MCAUSE,   ZERO_WORD,   "1. reset");
        rd(CSR_MSCRATCH, ZERO_WORD,   "1. reset");

        -- 2. csrrw (register), csrrs / csrrc (immediate)
        op(CSR_RW, CSR_MSCRATCH, x"CAFEF00D", 5, '0', old);
        check(old = ZERO_WORD, "2. csrrw returned 0x" & to_hstring(old) & " as old value");
        rd(CSR_MSCRATCH, x"CAFEF00D", "2. csrrw mscratch");
        op(CSR_RW, CSR_MSCRATCH, x"11111111", 5, '0', old);
        check(old = x"CAFEF00D", "2. csrrw old value");
        op(CSR_RS, CSR_MSTATUS, ZERO_WORD, 8, '1', old);        -- csrsi mstatus, 8 (MIE)
        rd(CSR_MSTATUS, x"00001808", "2. csrsi mstatus,8");
        op(CSR_RC, CSR_MSTATUS, ZERO_WORD, 8, '1', old);        -- csrci mstatus, 8
        rd(CSR_MSTATUS, x"00001800", "2. csrci mstatus,8");
        op(CSR_RS, CSR_MIE, x"00000800", 6, '0', old);          -- csrs mie, x6 (MEIE)
        rd(CSR_MIE, x"00000800", "2. csrs mie (MEIE)");

        -- 3. rs1 = x0: read only
        op(CSR_RS, CSR_MSCRATCH, x"FFFFFFFF", 0, '0', old);     -- csrr: rs1_val is ignored
        check(old = x"11111111", "3. csrr read 0x" & to_hstring(old));
        rd(CSR_MSCRATCH, x"11111111", "3. csrrs with rs1 = x0 wrote");
        op(CSR_RC, CSR_MSCRATCH, x"FFFFFFFF", 0, '0', old);
        rd(CSR_MSCRATCH, x"11111111", "3. csrrc with rs1 = x0 wrote");

        -- 4. alignment, read-only mip, unimplemented CSR
        op(CSR_RW, CSR_MTVEC, x"00000103", 1, '0', old);
        rd(CSR_MTVEC, x"00000100", "4. mtvec bits 1..0");
        check(mtvec = x"00000100", "4. mtvec output");
        op(CSR_RW, CSR_MEPC, x"00000206", 1, '0', old);
        rd(CSR_MEPC, x"00000204", "4. mepc bits 1..0");
        op(CSR_RW, CSR_MIP, x"FFFFFFFF", 1, '0', old);
        rd(CSR_MIP, ZERO_WORD, "4. mip written");
        ext_irq <= '1';
        rd(CSR_MIP, x"00000800", "4. mip.MEIP with the line high");
        ext_irq <= '0';
        rd(x"7C0", ZERO_WORD, "4. unimplemented CSR");

        -- 5. irq_req: MEIE = 1 now; try MIE and the line
        for mie_v in 0 to 1 loop
            if mie_v = 1 then op(CSR_RS, CSR_MSTATUS, ZERO_WORD, 8, '1', old); end if;
            for line_v in 0 to 1 loop
                ext_irq <= '1' when line_v = 1 else '0';
                wait for 1 ns;
                check((irq_req = '1') = (mie_v = 1 and line_v = 1),
                      "5. irq_req with MIE = " & integer'image(mie_v) & ", line = " & integer'image(line_v));
                wait until falling_edge(clk);
            end loop;
        end loop;
        op(CSR_RC, CSR_MIE, x"00000800", 6, '0', old);          -- MEIE = 0
        check(irq_req = '0', "5. irq_req with MEIE = 0");
        op(CSR_RS, CSR_MIE, x"00000800", 6, '0', old);          -- MEIE = 1 again

        -- 6. interrupt entry (MIE = 1, MPIE = 0)
        check(bits = "101", "6. before the trap: MEIE MPIE MIE = " & to_string(bits));
        trap <= '1'; trap_pc <= x"00000123";
        wait until falling_edge(clk);
        trap <= '0';
        rd(CSR_MEPC, x"00000120", "6. mepc after the trap");
        check(mepc = x"00000120", "6. mepc output");
        rd(CSR_MCAUSE, x"8000000B", "6. mcause");
        check(bits = "110", "6. after the trap: MEIE MPIE MIE = " & to_string(bits) & ", expected 110");
        check(irq_req = '0', "6. irq_req still high inside the handler");

        -- 7. mret
        mret <= '1';
        wait until falling_edge(clk);
        mret <= '0';
        check(bits = "111", "7. after mret: MEIE MPIE MIE = " & to_string(bits) & ", expected 111");
        check(irq_req = '1', "7. irq_req after mret with the line still high");
        ext_irq <= '0';

        -- 8. trap and CSR write in the same cycle: the trap wins
        csr_valid <= '1'; csr_op <= CSR_RW; csr_addr <= CSR_MEPC; rs1_val <= x"00000AAC";
        rs1_field <= "00001"; csr_imm <= '0';
        trap <= '1'; trap_pc <= x"00000300";
        wait until falling_edge(clk);
        trap <= '0'; csr_valid <= '0'; csr_op <= CSR_NONE;
        rd(CSR_MEPC, x"00000300", "8. trap and csr write together");

        -- 9. clock enable low
        en <= '0';
        op(CSR_RW, CSR_MSCRATCH, x"22222222", 1, '0', old);
        trap <= '1'; trap_pc <= x"00000400";
        wait until falling_edge(clk);
        trap <= '0';
        en <= '1';
        rd(CSR_MSCRATCH, x"11111111", "9. CSR written with en = 0");
        rd(CSR_MEPC, x"00000300", "9. trap taken with en = 0");

        done <= true;
        if errors = 0 then
            print("[tb_csr_unit] PASS");
            finish;
        else
            print("[tb_csr_unit] FAIL (" & integer'image(errors) & " errors)");
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
