; Mode 0. P0 = active-low CS, P1 = SCLK, P2 = MOSI, P3 = MISO.
.guard P0, 0
        DRIVE P3, 0
        COUNT 8
rx:     WAIT P1, 0
        WAIT P1, 1
        IN P2
        LOOP rx
        REPORT
        CMP 0x01
        JNE unknown
        SET 0xA5
        JMP reply
unknown: SET 0
reply:  COUNT 8
tx:     WAIT P1, 0
        OUT P3
        WAIT P1, 1
        LOOP tx
        WAIT P1, 0
        DRIVE P3, 0
park:   JMP park
