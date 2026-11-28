# =============================================================================
# test_i2c.s -- I2C master + ADT7420 temperature sensor (testbench model)
#
#   1  ID register 0x0B reads 0xCB  (write pointer, repeated START, read)
#   2  temperature MSB/LSB = 0x0C 0x48 (the model's default TEMP_RAW), read
#      with ACK after the first byte and NACK after the last
#   3  an address nobody answers (0x50) sets the NACK bit
# Result in TOHOST: 1 = pass, (gp << 1) | 1 = that part failed.
# =============================================================================

        .equ IO_BASE,  0x80000000
        .equ TOHOST,   0x1C
        .equ I2C_DATA, 0x44
        .equ I2C_CMD,  0x48
        .equ I2C_STAT, 0x4C
        # commands
        .equ C_START_WR, 0x03              # START + write byte
        .equ C_WR,       0x02              # write byte
        .equ C_RD_ACK,   0x04              # read byte, answer ACK
        .equ C_RD_LAST,  0x1C              # read byte, answer NACK, STOP
        .equ C_STOP,     0x08
        .equ SENSOR_WR,  0x96              # 0x4B << 1 | 0
        .equ SENSOR_RD,  0x97              # 0x4B << 1 | 1

        .text
        .globl _start
_start:
        li   s0, IO_BASE

        # ---- 1. ID register -------------------------------------------------
        li   gp, 1
        li   a0, SENSOR_WR
        li   a1, C_START_WR
        jal  ra, i2c
        li   a0, 0x0B                       # pointer = ID register
        li   a1, C_WR
        jal  ra, i2c
        li   a0, SENSOR_RD                  # repeated START, read
        li   a1, C_START_WR
        jal  ra, i2c
        li   a1, C_RD_LAST
        jal  ra, i2c
        li   t1, 0xCB                       # ID of the ADT7420
        bne  a0, t1, fail

        # ---- 2. temperature -----------------------------------------------------
        li   gp, 2
        li   a0, SENSOR_WR
        li   a1, C_START_WR
        jal  ra, i2c
        li   a0, 0x00                       # pointer = temperature MSB
        li   a1, C_WR
        jal  ra, i2c
        li   a0, SENSOR_RD
        li   a1, C_START_WR
        jal  ra, i2c
        li   a1, C_RD_ACK
        jal  ra, i2c
        li   t1, 0x0C
        bne  a0, t1, fail
        li   a1, C_RD_LAST
        jal  ra, i2c
        li   t1, 0x48
        bne  a0, t1, fail

        # ---- 3. nobody at address 0x50 ----------------------------------------
        li   gp, 3
        li   a0, 0xA0                       # 0x50 << 1
        li   a1, C_START_WR
        jal  ra, i2c
        lw   t0, I2C_STAT(s0)
        andi t0, t0, 2
        li   t1, 2                          # NACK
        bne  t0, t1, fail
        li   a1, C_STOP
        jal  ra, i2c

pass:
        li   t1, 1
        sw   t1, TOHOST(s0)
pass_loop:
        j    pass_loop

fail:
        slli t1, gp, 1
        ori  t1, t1, 1
        sw   t1, TOHOST(s0)
fail_loop:
        j    fail_loop

# ---------------------------------------------------------------------------
# i2c: run one command. a0 = byte to send, a1 = command.
# Returns a0 = byte received (I2C_DATA). Uses t0.
# ---------------------------------------------------------------------------
i2c:    sw   a0, I2C_DATA(s0)
        sw   a1, I2C_CMD(s0)
i2c_w:  lw   t0, I2C_STAT(s0)               # wait while busy
        andi t0, t0, 1
        bnez t0, i2c_w
        lw   a0, I2C_DATA(s0)
        ret
