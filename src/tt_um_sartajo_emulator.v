// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none

// Tiny Tapeout interface. ui_in[4:0] = {STOP, START, LOAD, STROBE, DATA}.
module tt_um_sartajo_emulator (
    input wire [7:0] ui_in, uio_in,
    output wire [7:0] uo_out, uio_out, uio_oe,
    input wire ena, clk, rst_n
);
    wire reset_request = !rst_n || !ena;
    reg [1:0] reset_pipe;
    always @(posedge clk or posedge reset_request)
        if (reset_request) reset_pipe <= 2'b11;
        else reset_pipe <= {reset_pipe[0], 1'b0};
    wire rst = reset_pipe[1];

    // All asynchronous input paths except immediate output inhibition
    // are sampled twice before being used by the state machines.
    reg [7:0] pin_meta, pin_sync;
    reg [4:0] host_meta, host_sync;
    reg [3:1] prev;
    reg [1:0] ready;
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            pin_meta <= 0;
            pin_sync <= 0;
            host_meta <= 0;
            host_sync <= 0;
            prev <= 0;
            ready <= 0;
        end else begin
            pin_meta <= uio_in;
            pin_sync <= pin_meta;
            host_meta <= ui_in[4:0];
            host_sync <= host_meta;
            prev <= host_sync[3:1];
            ready <= {ready[0], 1'b1};
        end
    end

    wire load = host_sync[2];
    wire strobe = host_sync[1] && !prev[1];
    wire serial_bit = host_sync[0];
    reg [15:0] imem [0:31];
    reg [4:0] guard;
    reg [15:0] word_shift;
    reg [9:0] bits_seen;
    reg image_valid;
    wire [9:0] payload_index = bits_seen - 10'd5;
    wire word_complete = load && prev[2] && strobe &&
                         bits_seen >= 5 && bits_seen < 517 && &payload_index[3:0];
    // Intentionally no reset on the 512 memory bits. Execution requires
    // a complete, freshly loaded image after each reset.
    always @(posedge clk)
        if (word_complete)
            imem[payload_index[8:4]] <= {word_shift[14:0], serial_bit};

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            guard <= 0;
            word_shift <= 0;
            bits_seen <= 0;
            image_valid <= 0;
        end else if (load && !prev[2]) begin
            bits_seen <= 0;
            image_valid <= 0;
        end else if (load && strobe) begin
            if (bits_seen < 5)
                guard <= {guard[3:0], serial_bit};
            else if (bits_seen < 517)
                word_shift <= {word_shift[14:0], serial_bit};
            // Saturate at "too long" so a long stream cannot wrap to valid.
            if (bits_seen < 518) bits_seen <= bits_seen + 10'd1;
        end else if (!load && prev[2]) begin
            image_valid <= bits_seen == 517;
        end
    end

    wire [4:0] pc;
    wire running, report_done;
    wire [7:0] drive;
    wire selected = !guard[4] || pin_sync[guard[2:0]] == guard[3];
    wire raw_selected = !guard[4] || uio_in[guard[2:0]] == guard[3];
    wire start = host_sync[3] && !prev[3] && image_valid && !prev[2];
    wire stop = host_sync[4] || load;
    io_engine core (
        .clk(clk), .rst(rst), .start(start), .stop(stop),
        .selected(ready[1] && selected), .pins_in(pin_sync),
        .instr(imem[pc]), .pc(pc), .running(running),
        .pins_out(uio_out), .oe(drive), .report_data(uo_out),
        .report_done(report_done)
    );

    assign uio_oe = (!reset_request && !rst && running && image_valid &&
                     ready[1] && selected && raw_selected) ? drive : 8'b0;
    wire _unused = &{1'b0, ui_in[7:5], report_done, word_shift[15], payload_index[9]};
endmodule
`default_nettype wire
