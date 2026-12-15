// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none

// Single-cycle execution. imem[pc] is read combinationally by the loader.
module io_engine (
    input  wire clk, rst, start, stop, selected,
    input  wire [7:0] pins_in,
    input  wire [15:0] instr,
    output reg [4:0] pc,
    output reg running,
    output reg [7:0] pins_out, oe, report_data,
    output reg report_done
);
    localparam HALT=4'h0, WAIT_PIN=4'h1, SHIFT_IN=4'h2, SHIFT_OUT=4'h3,
               DRIVE=4'h4, SET_S=4'h5, COUNT=4'h6, LOOP=4'h7,
               CMP=4'h8, JNE=4'h9, JMP=4'hA, DELAY=4'hB, REPORT=4'hC;
    // Bits 11:8 are reserved for future instruction formats.
    wire _unused = &{1'b0, instr[11:8]};
    wire [3:0] op = instr[15:12];
    wire [2:0] pin = instr[2:0];
    wire [7:0] imm = instr[7:0];
    reg [7:0] s, count, delay_left;
    reg equal;

    wire halt = op == HALT || op > REPORT ||
                ((op == COUNT || op == DELAY) && imm == 0) ||
                (op == LOOP && count == 0);
    wire [7:0] remaining = delay_left == 0 ? imm : delay_left;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            running <= 0;
            report_data <= 0;
            report_done <= 0;
            pc <= 0;
            s <= 0;
            count <= 0;
            delay_left <= 0;
            equal <= 0;
            pins_out <= 0;
            oe <= 0;
        end else begin
            report_done <= 0;
            if (stop || !running || !selected || halt) begin
                // Guard loss restarts the program without losing the last report.
                // A stale HALT at an inactive PC must not stop an armed engine.
                if (stop) running <= 0;
                else if (!running) running <= start;
                else if (selected) running <= 0;
                pc <= 0;
                s <= 0;
                count <= 0;
                delay_left <= 0;
                equal <= 0;
                pins_out <= 0;
                oe <= 0;
            end else begin
                pc <= pc + 5'd1;
                case (op)
                    WAIT_PIN: if (pins_in[pin] != instr[3]) pc <= pc;
                    SHIFT_IN: s <= {s[6:0], pins_in[pin]};
                    SHIFT_OUT: begin
                        pins_out[pin] <= s[7];
                        oe[pin] <= 1;
                        s <= {s[6:0], 1'b0};
                    end
                    DRIVE: begin
                        pins_out[pin] <= instr[3];
                        oe[pin] <= instr[4];
                    end
                    SET_S: s <= imm;
                    COUNT: count <= imm;
                    LOOP: begin
                        count <= count - 8'd1;
                        if (count != 1) pc <= instr[4:0];
                    end
                    CMP: equal <= s == imm;
                    JNE: if (!equal) pc <= instr[4:0];
                    JMP: pc <= instr[4:0];
                    DELAY: begin
                        delay_left <= remaining - 8'd1;
                        if (remaining != 1) pc <= pc;
                    end
                    REPORT: begin
                        report_data <= s;
                        report_done <= 1;
                    end
                    default: ; // Invalid instructions are handled by halt.
                endcase
            end
        end
    end
endmodule
`default_nettype wire
