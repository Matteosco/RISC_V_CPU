# =============================================================================
# test_irq.s -- self-checking test of the CSRs and of the interrupts
#
#   1  CSR access: write mscratch, read it back
#   2  BTNC pressed while mstatus.MIE = 0: the interrupt stays pending and
#      the handler does not run
#   3  MIE = 1: the pending interrupt is taken at once; the handler records
#      mcause and mepc, and after mret MIE is on again
#   4  a loop (sum 1..1000) runs while UART characters arrive: the result
#      must be the same as without interrupts (precise interrupts)
#
# Stimulus from the testbench: BTNC pressed at cycle 1000, UART characters
# from cycle 3000 with random pauses.
# Result in TOHOST: 1 = pass, (test number << 1) | 1 = that test failed.
# =============================================================================

        .equ IO_BASE,     0x80000000
        .equ TOHOST,      0x1C
        .equ UART_RX,     0x2C
        .equ IRQ_PENDING, 0x38
        .equ IRQ_ENABLE,  0x3C
        .equ EN_RX,       1                 # bit 0: UART
        .equ EN_BTNC,     4                 # bit 2: BTNC

        .text
_start:
        li   s0, IO_BASE
        la   t0, handler
        csrw mtvec, t0                      # interrupts go to 'handler'

# ---- 1. CSR access ----------------------------------------------------------
        li   gp, 1
        li   t0, 0x12345678
        csrw mscratch, t0
        csrr t1, mscratch
        bne  t0, t1, fail

# ---- 2. interrupt pending, but MIE = 0 --------------------------------------
        li   gp, 2
        li   t0, EN_BTNC
        sw   t0, IRQ_ENABLE(s0)             # controller: only BTNC for now
        li   t0, 0x800
        csrw mie, t0                        # MEIE = 1 (MIE in mstatus still 0)
wait_btn:
        lw   t0, IRQ_PENDING(s0)
        andi t0, t0, EN_BTNC
        beqz t0, wait_btn                   # wait for the BTNC press
        la   s1, vars
        lw   t0, 0(s1)                      # number of BTNC interrupts
        bnez t0, fail                       # must still be 0

# ---- 3. MIE = 1: the interrupt is taken -------------------------------------
        li   gp, 3
        csrsi mstatus, 8                    # MIE = 1
after_mie:
        addi t2, x0, 1                      # interrupted here, then executed
        lw   t0, 0(s1)
        li   t1, 1
        bne  t0, t1, fail                   # exactly one BTNC interrupt
        lw   t0, 4(s1)                      # mcause seen by the handler
        li   t1, 0x8000000B
        bne  t0, t1, fail
        lw   t0, 8(s1)                      # mepc seen by the handler
        la   t1, after_mie
        bne  t0, t1, fail
        csrr t0, mstatus
        andi t0, t0, 8
        beqz t0, fail                       # mret has turned MIE on again

# ---- 4. a loop interrupted by the UART --------------------------------------
        li   gp, 4
        li   t0, EN_RX | EN_BTNC
        sw   t0, IRQ_ENABLE(s0)             # now also the UART
        li   a0, 0                          # sum
        li   t1, 1                          # i = 1
        li   t2, 1001
loop:   add  a0, a0, t1                     # sum = sum + i
        addi t1, t1, 1                      # i = i + 1
        bne  t1, t2, loop                   # until i = 1001
        li   t0, 500500                     # 1 + 2 + ... + 1000
        bne  a0, t0, fail
        lw   t0, 12(s1)                     # UART interrupts received
        beqz t0, fail                       # the loop must have been interrupted

pass:   li   t0, 1
        sw   t0, TOHOST(s0)
pass_loop:
        j    pass_loop
fail:   slli t0, gp, 1
        ori  t0, t0, 1
        sw   t0, TOHOST(s0)
fail_loop:
        j    fail_loop

# ---- interrupt handler ------------------------------------------------------
# Saves the two registers it uses, finds the source in IRQ_PENDING:
#   BTNC: counts it, records mcause and mepc, clears it (write 1)
#   UART: reads the byte (this empties the FIFO) and counts it
handler:
        csrw mscratch, t6                   # free t6
        la   t6, save
        sw   t3, 0(t6)
        sw   t4, 4(t6)
        li   t3, IO_BASE
        lw   t4, IRQ_PENDING(t3)
        andi t4, t4, EN_BTNC
        beqz t4, h_uart
        li   t4, EN_BTNC
        sw   t4, IRQ_PENDING(t3)            # clear BTNC
        la   t3, vars
        lw   t4, 0(t3)
        addi t4, t4, 1
        sw   t4, 0(t3)                      # BTNC count
        csrr t4, mcause
        sw   t4, 4(t3)
        csrr t4, mepc
        sw   t4, 8(t3)
        li   t3, IO_BASE
h_uart: lw   t4, UART_RX(t3)                # bit 8 = 1: a byte was there
        andi t4, t4, 0x100
        beqz t4, h_end
        la   t3, vars
        lw   t4, 12(t3)
        addi t4, t4, 1
        sw   t4, 12(t3)                     # UART count
h_end:  lw   t3, 0(t6)
        lw   t4, 4(t6)
        csrr t6, mscratch
        mret

        .data
vars:   .word 0, 0, 0, 0                    # BTNC count, mcause, mepc, UART count
save:   .space 8
