-------------------------------------------------------------------------------
-- tb_decoder.vhd -- Self-checking unit test for decoder.vhd
--
-- One instruction of every kind (lui, auipc, jal, jalr, branches, loads,
-- stores, OP-IMM, OP, CSR, mret, fence, ecall) and several illegal encodings.
-- For each one the test checks the control signals that leave ID:
--   op_class (O S L B J), rd_write_en, ALU operation, ALU input selects,
--   immediate format, uses_rs1 / uses_rs2 (used by the hazard unit),
--   CSR operation, mret and illegal.
-- An illegal instruction must have no class and no write enable, so it
-- cannot change the architectural state.
-------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use std.textio.all;
use std.env.all;
use work.riscv_pkg.all;

entity tb_decoder is
end entity tb_decoder;

architecture sim of tb_decoder is
    signal instr : word_t := ZERO_WORD;
    signal ctrl  : ctrl_t;

    procedure print(s : string) is
        variable l : line;
    begin
        write(l, s); writeline(output, l);
    end procedure;
begin
    dut : entity work.decoder port map (instr => instr, ctrl => ctrl);

    process
        variable errors : natural := 0;
        variable n      : natural := 0;
        -- cls = "OSLBJ" bits, we = rd_write_en, r1/r2 = uses_rs1/uses_rs2
        procedure t(txt : string; w : word_t; cls : op_class_t; we : std_logic;
                    alu : alu_op_t; a : alu_a_sel_t; b : alu_b_sel_t; im : imm_type_t;
                    r1, r2 : std_logic; csr : csr_op_t; mr, ill : std_logic) is
            procedure chk(ok : boolean; field : string) is
            begin
                if not ok then
                    errors := errors + 1;
                    print("[tb_decoder] ERROR: " & txt & ": wrong " & field);
                end if;
            end procedure;
        begin
            instr <= w;
            wait for 1 ns;
            n := n + 1;
            chk(ctrl.op_class = cls, "op_class (" & to_string(ctrl.op_class) & ")");
            chk(ctrl.rd_write_en = we, "rd_write_en");
            chk(ctrl.illegal = ill, "illegal");
            chk(ctrl.mret = mr, "mret");
            chk(ctrl.csr_op = csr, "csr_op");
            if ill = '0' and cls /= OC_NONE then      -- the rest only matters for real work
                chk(ctrl.alu_opcode = alu, "ALU operation (" & alu_op_t'image(ctrl.alu_opcode) & ")");
                chk(ctrl.a_sel = a, "a_sel");
                chk(ctrl.b_sel = b, "b_sel");
                chk(ctrl.imm_type = im, "imm_type");
                chk(ctrl.uses_rs1 = r1, "uses_rs1");
                chk(ctrl.uses_rs2 = r2, "uses_rs2");
            end if;
        end procedure;
    begin
        --  instruction            word         OSLBJ    we   ALU       a       b      imm       r1   r2   csr      mret ill
        t("lui x1,0x12345",       x"123450B7", "10000", '1', ALU_ADD,  A_ZERO, B_IMM, IMM_U,    '0', '0', CSR_NONE, '0', '0');
        t("auipc x1,1",           x"00001097", "10000", '1', ALU_ADD,  A_PC,   B_IMM, IMM_U,    '0', '0', CSR_NONE, '0', '0');
        t("jal x1,8",             x"008000EF", "00001", '1', ALU_ADD,  A_PC,   B_IMM, IMM_J,    '0', '0', CSR_NONE, '0', '0');
        t("jalr x1,4(x2)",        x"004100E7", "00001", '1', ALU_ADD,  A_RS1,  B_IMM, IMM_I,    '1', '0', CSR_NONE, '0', '0');
        t("beq x1,x2,8",          x"00208463", "00010", '0', ALU_ADD,  A_PC,   B_IMM, IMM_B,    '1', '1', CSR_NONE, '0', '0');
        t("bltu x1,x2,8",         x"0020E463", "00010", '0', ALU_ADD,  A_PC,   B_IMM, IMM_B,    '1', '1', CSR_NONE, '0', '0');
        t("lw x3,0(x4)",          x"00022183", "00100", '1', ALU_ADD,  A_RS1,  B_IMM, IMM_I,    '1', '0', CSR_NONE, '0', '0');
        t("lbu x3,0(x4)",         x"00024183", "00100", '1', ALU_ADD,  A_RS1,  B_IMM, IMM_I,    '1', '0', CSR_NONE, '0', '0');
        t("sw x5,4(x6)",          x"00532223", "01000", '0', ALU_ADD,  A_RS1,  B_IMM, IMM_S,    '1', '1', CSR_NONE, '0', '0');
        t("addi x1,x2,3",         x"00310093", "10000", '1', ALU_ADD,  A_RS1,  B_IMM, IMM_I,    '1', '0', CSR_NONE, '0', '0');
        t("srai x1,x2,3",         x"40315093", "10000", '1', ALU_SRA,  A_RS1,  B_IMM, IMM_I,    '1', '0', CSR_NONE, '0', '0');
        t("sub x1,x2,x3",         x"403100B3", "10000", '1', ALU_SUB,  A_RS1,  B_RS2, IMM_NONE, '1', '1', CSR_NONE, '0', '0');
        t("sra x1,x2,x3",         x"403150B3", "10000", '1', ALU_SRA,  A_RS1,  B_RS2, IMM_NONE, '1', '1', CSR_NONE, '0', '0');
        t("sltu x1,x2,x3",        x"003130B3", "10000", '1', ALU_SLTU, A_RS1,  B_RS2, IMM_NONE, '1', '1', CSR_NONE, '0', '0');
        t("csrrw x1,mtvec,x2",    x"305110F3", "10000", '1', ALU_ADD,  A_RS1,  B_IMM, IMM_I,    '1', '0', CSR_RW,   '0', '0');
        t("csrrsi x0,mstatus,8",  x"30046073", "10000", '1', ALU_ADD,  A_RS1,  B_IMM, IMM_I,    '0', '0', CSR_RS,   '0', '0');
        t("mret",                 x"30200073", "00000", '0', ALU_ADD,  A_RS1,  B_IMM, IMM_I,    '0', '0', CSR_NONE, '1', '0');
        t("fence",                x"0FF0000F", "00000", '0', ALU_ADD,  A_RS1,  B_IMM, IMM_I,    '0', '0', CSR_NONE, '0', '0');
        t("ecall (no effect)",    x"00000073", "00000", '0', ALU_ADD,  A_RS1,  B_IMM, IMM_I,    '0', '0', CSR_NONE, '0', '0');
        t("illegal opcode",       x"0000007F", "00000", '0', ALU_ADD,  A_RS1,  B_IMM, IMM_I,    '0', '0', CSR_NONE, '0', '1');
        t("sub with funct3 = 1",  x"403110B3", "00000", '0', ALU_ADD,  A_RS1,  B_IMM, IMM_I,    '0', '0', CSR_NONE, '0', '1');
        t("store with funct3 = 3",x"0020B023", "00000", '0', ALU_ADD,  A_RS1,  B_IMM, IMM_I,    '0', '0', CSR_NONE, '0', '1');
        t("jalr with funct3 = 1", x"000110E7", "00000", '0', ALU_ADD,  A_RS1,  B_IMM, IMM_I,    '0', '0', CSR_NONE, '0', '1');
        t("all zeros",            x"00000000", "00000", '0', ALU_ADD,  A_RS1,  B_IMM, IMM_I,    '0', '0', CSR_NONE, '0', '1');

        if errors = 0 then
            print("[tb_decoder] PASS (" & integer'image(n) & " instructions)");
            finish;
        else
            print("[tb_decoder] FAIL (" & integer'image(errors) & " errors)");
            assert false report "FAIL" severity failure;
        end if;
        wait;
    end process;
end architecture sim;
