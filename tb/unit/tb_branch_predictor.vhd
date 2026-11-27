-------------------------------------------------------------------------------
-- tb_branch_predictor.vhd -- Self-checking unit test for branch_predictor.vhd
-- (16-entry branch target buffer with tags and 2-bit saturating counters)
--
--   1. after reset nothing is predicted
--   2. a branch that is not taken the first time is not even allocated
--   3. a taken branch is allocated in "weakly taken" (10): predicted, with
--      its target
--   4. 2-bit hysteresis: after "strongly taken" (11) one not-taken outcome
--      still predicts taken; a second one stops the prediction
--   5. a jump (jal / jalr) is allocated directly as "strongly taken"
--   6. a new target for a taken branch (jalr) replaces the old one
--   7. tags: a PC with the same index but a different tag is not predicted
--      and, when taken, replaces the entry
--   8. with the clock enable at 0 no update happens
--   9. reset clears all entries
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;
use std.env.all;
use work.riscv_pkg.all;

entity tb_branch_predictor is
end entity tb_branch_predictor;

architecture sim of tb_branch_predictor is
    constant CLK_PERIOD : time := 10 ns;
    signal clk  : std_logic := '0';
    signal rst  : std_logic := '1';
    signal en   : std_logic := '1';
    signal lookup_pc, upd_pc, upd_target, pred_target : word_t := ZERO_WORD;
    signal pred_taken, upd_valid, upd_taken, upd_jump : std_logic := '0';
    signal done : boolean := false;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s); writeline(output, l);
    end procedure;
begin
    clk <= not clk after CLK_PERIOD / 2 when not done;

    dut : entity work.branch_predictor
        port map (clk => clk, rst => rst, en => en, lookup_pc => lookup_pc,
                  pred_taken => pred_taken, pred_target => pred_target,
                  upd_valid => upd_valid, upd_pc => upd_pc, upd_taken => upd_taken,
                  upd_target => upd_target, upd_jump => upd_jump);

    process
        variable errors : natural := 0;
        constant A  : word_t := x"00000040";   -- index 0
        constant A2 : word_t := x"00000080";   -- same index 0, different tag
        constant J  : word_t := x"00000014";   -- index 5
        procedure check(cond : boolean; msg : string) is
        begin
            if not cond then
                errors := errors + 1;
                print("[tb_branch_predictor] ERROR: " & msg);
            end if;
        end procedure;
        -- one update, as when a branch/jump resolves in MEM
        procedure update(pc : word_t; taken : std_logic; target : word_t; jump : std_logic := '0') is
        begin
            upd_valid <= '1'; upd_pc <= pc; upd_taken <= taken; upd_target <= target; upd_jump <= jump;
            wait until falling_edge(clk);
            upd_valid <= '0';
        end procedure;
        procedure expect(pc : word_t; taken : std_logic; target : word_t; msg : string) is
        begin
            lookup_pc <= pc;
            wait for 1 ns;
            check(pred_taken = taken, msg & ": pred_taken = " & std_logic'image(pred_taken));
            if taken = '1' then
                check(pred_target = target, msg & ": target 0x" & to_hstring(pred_target) & ", expected 0x" & to_hstring(target));
            end if;
        end procedure;
    begin
        wait until falling_edge(clk);
        wait until falling_edge(clk);
        rst <= '0';

        expect(A, '0', ZERO_WORD, "1. after reset");                         -- 1
        update(A, '0', x"00000100");
        expect(A, '0', ZERO_WORD, "2. not taken, not allocated");            -- 2
        update(A, '1', x"00000100");
        expect(A, '1', x"00000100", "3. taken once (10)");                   -- 3
        update(A, '1', x"00000100");                                         -- 11
        update(A, '0', x"00000100");                                         -- 10
        expect(A, '1', x"00000100", "4. 11 then one not taken (10)");        -- 4
        update(A, '0', x"00000100");                                         -- 01
        expect(A, '0', ZERO_WORD, "4. two not taken (01)");
        update(A, '1', x"00000100");                                         -- 10
        expect(A, '1', x"00000100", "4. taken again (10)");

        update(J, '1', x"00000200", '1');                                    -- 5
        update(J, '0', x"00000200", '1');      -- (cannot happen for a jump; tests the 11 start)
        expect(J, '1', x"00000200", "5. jump allocated as 11");
        update(J, '1', x"00000300", '1');                                    -- 6
        expect(J, '1', x"00000300", "6. new target");

        expect(A2, '0', ZERO_WORD, "7. same index, other tag");              -- 7
        update(A2, '1', x"00000400");
        expect(A2, '1', x"00000400", "7. other tag allocated");
        expect(A, '0', ZERO_WORD, "7. old entry replaced");

        en <= '0';                                                           -- 8
        update(A, '1', x"00000500");
        expect(A, '0', ZERO_WORD, "8. update with en = 0");
        en <= '1';

        rst <= '1';                                                          -- 9
        wait until falling_edge(clk);
        rst <= '0';
        expect(J, '0', ZERO_WORD, "9. after reset (jump)");
        expect(A2, '0', ZERO_WORD, "9. after reset (branch)");

        done <= true;
        if errors = 0 then
            print("[tb_branch_predictor] PASS");
            finish;
        else
            print("[tb_branch_predictor] FAIL (" & integer'image(errors) & " errors)");
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
