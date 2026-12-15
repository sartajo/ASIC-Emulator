// SPDX-License-Identifier: Apache-2.0
`timescale 1ns/1ps
`default_nettype none
module tb_v2 #(parameter CLK_HALF_NS = 5);
    reg clk = 0, rst_n = 1, ena = 1;
    always #(CLK_HALF_NS) clk = !clk;
    reg [7:0] host = 0;
    reg cs = 1, sclk = 0, mosi = 0, p7 = 0;
    wire [7:0] pins_in = {p7, 4'b0, mosi, sclk, cs};
    wire [7:0] pins_out, oe, report_data;
    wire miso = oe[3] ? pins_out[3] : 1'bz;
    wire report_done = dut.report_done;
    tt_um_sartajo_emulator dut (
        .clk(clk), .rst_n(rst_n), .ena(ena), .ui_in(host),
        .uio_in(pins_in), .uio_out(pins_out), .uio_oe(oe), .uo_out(report_data)
    );

    reg [516:0] sensor, pulse, frame;
    reg [7:0] expected_reply = 8'hA5;
    integer reports = 0, reads = 0, half_period = 500;
    integer fd, cmd, phase, n, initial_reports;
    reg [7:0] delay_before_start;
    reg previous_done = 0;
    reg [7:0] last_report, value;
    reg sample, monitor_spi = 0;

    task check(input ok, input [639:0] msg);
        if (ok !== 1'b1)
            $fatal(1, "%0t: %0s (pc=%0d, reports=%0d, reads=%0d)", $time,
                   msg, dut.pc, reports, reads);
    endtask

    // Observe registered results away from the active edge.
    always @(negedge clk) begin
        #1;
        // Allow a simultaneous CS transition to propagate through the pad mask.
        #0;
        if (rst_n && ena) begin
            check(report_done === 0 || report_done === 1, "unknown report strobe");
            if (report_done) begin
                check(!previous_done, "stretched SPI report");
                reports = reports + 1;
                last_report = report_data;
            end
            if (monitor_spi) begin
                check((oe & 8'hF7) === 0, "unexpected pin driven");
                if (cs) check(oe === 0, "drive while deselected");
            end
        end
        previous_done = report_done;
    end

    task reset_chip;
        begin
            rst_n = 0;
            #1;
            check(oe === 0 && report_data === 0, "reset did not clear outputs");
            #39;
            rst_n = 1;
            #120;
            check(!dut.running && !dut.image_valid, "reset retained execution");
        end
    endtask

    task start_engine;
        begin
            host[3] = 1;
            #100;
            host[3] = 0;
            #100;
        end
    endtask

    task send_frame(input [516:0] bits, input integer length);
        integer i;
        begin
            host = 8'h04;
            #100;
            check(oe === 0 && !dut.running && !dut.image_valid, "LOAD did not stop");
            for (i=0; i<length; i=i+1) begin
                host[0] = i < 517 ? bits[516-i] : 1'b0;
                #100;
                host[1] = 1;
                #100;
                host[1] = 0;
            end
            #100;
            host = 0;
            #100;
            check(dut.image_valid === (length == 517), "frame length validation");
            check(!dut.running && oe === 0, "automatic execution after LOAD");
        end
    endtask

    task boot_sensor;
        begin
            send_frame(sensor, 517);
            start_engine;
            check(dut.running && oe === 0, "sensor not armed");
        end
    endtask

    task select_device;
        begin
            cs = 0;
            #120;
            check(oe === 8'h08 && miso === 0, "bad command-phase drive");
        end
    endtask

    task deselect_device;
        begin
            cs = 1;
            #1;
            check(oe === 0 && miso === 1'bz, "MISO release");
            sclk = 0;
            mosi = 0;
            #119;
            check(dut.pc === 0 && dut.running, "guard did not restart");
        end
    endtask

    task transfer_bit(input outgoing, output incoming);
        begin
            mosi = outgoing;
            #(half_period);
            incoming = miso;
            check(oe === 8'h08, "missing MISO enable");
            sclk = 1;
            #(half_period);
            check(miso === incoming, "MISO changed during high phase");
            sclk = 0;
        end
    endtask
    // Catch even a transient change during the sampling phase.
    always @(miso) if (monitor_spi && sclk && !cs && rst_n && ena)
        $fatal(1, "MISO transition while SCLK high at %0t", $time);

    task transfer_byte(input [7:0] tx, output [7:0] rx);
        integer i;
        begin
            for (i=7; i>=0; i=i-1) transfer_bit(tx[i], rx[i]);
        end
    endtask

    task transaction(input [7:0] command);
        integer old;
        reg [7:0] rx;
        begin
            old = reports;
            select_device;
            transfer_byte(command, rx);
            check(rx === 0 && reports == old+1, "command framing");
            check(last_report === command && report_data === command, "command data");
            transfer_byte(8'h96, rx);
            check(rx === (command == 1 ? expected_reply : 8'h00), "wrong response");
            transfer_byte(8'h01, rx);
            check(rx === 0, "nonzero extra byte");
            transfer_byte(8'h00, rx);
            check(rx === 0 && reports == old+1 && report_data === command,
                  "extra command accepted");
            deselect_device;
            reads = reads + 1;
        end
    endtask

    task check_halt(input [15:0] bad);
        begin
            frame = 0;
            frame[511 -: 16] = 16'h401A; // Drive P2 high before the fault.
            frame[495 -: 16] = bad;
            frame[479 -: 16] = 16'hA002; // A missed fault leaves the pin driven.
            send_frame(frame, 517);
            start_engine;
            check(!dut.running && oe === 0 && dut.pc === 0, "unsafe HALT");
        end
    endtask

    initial begin
        fd = $fopen("spi_sensor.bits", "r");
        check(fd != 0 && $fscanf(fd, "%b", sensor) == 1, "missing sensor frame");
        $fclose(fd);
        fd = $fopen("pulse.bits", "r");
        check(fd != 0 && $fscanf(fd, "%b", pulse) == 1, "missing pulse frame");
        $fclose(fd);
        check(sensor[516:512] === 5'b10000, "wrong sensor guard");
        #3;
        reset_chip;
        start_engine;
        check(!dut.running && oe === 0, "START without image");
        boot_sensor;
        monitor_spi = 1;

        if ($test$plusargs("demo")) begin
            // Keep only one exchange in the viewer, excluding the loader.
            $dumpfile("v2.vcd");
            $dumpvars(0, tb_v2);
            #200;
            select_device;
            transfer_byte(8'h01, value);
            check(value === 0 && last_report === 1 && reports == 1, "demo command");
            transfer_byte(8'h96, value);
            check(value === 8'hA5, "demo reply");
            #100;
            deselect_device;
            #100;
            $display("PASS  waveform demo 01 -> A5");
            $finish;
        end

        for (phase=0; phase<3; phase=phase+1) begin
            case (phase)
                0: half_period = 500;
                1: half_period = 507;
                2: half_period = 517;
            endcase
            #3;
            for (cmd=0; cmd<256; cmd=cmd+1) transaction(cmd);
        end
        $display("PASS  %0d SPI transactions across three clock timings", reads);
        half_period = 500;

        for (n=0; n<8; n=n+1) begin
            initial_reports = reports;
            select_device;
            repeat(n) transfer_bit(1, sample);
            deselect_device;
            check(reports == initial_reports, "partial command reported");
            transaction(1);

            initial_reports = reports;
            select_device;
            transfer_byte(1, value);
            repeat(n) transfer_bit(0, sample);
            deselect_device;
            check(reports == initial_reports+1, "response abort report count");
            transaction(1);
        end
        // Abort during a high phase, well away from the sampling edge.
        select_device;
        sclk = 1;
        #200;
        deselect_device;
        transaction(1);
        initial_reports = reports;
        repeat (16) begin
            #500 sclk = 1;
            #500 sclk = 0;
        end
        check(reports == initial_reports, "activity while deselected");
        transaction(1);
        for (n=0; n<2; n=n+1) begin
            select_device;
            if (n == 1) transfer_byte(1, value);
            repeat (3) transfer_bit(0, sample);
            reset_chip;
            cs = 1;
            start_engine;
            check(!dut.running && oe === 0, "stale image after reset");
            boot_sensor;
            transaction(1);
        end
        $display("PASS  command/response aborts, idle clocks, reset and reload");

        // Patch only the immediate at word 9, without resetting the chip.
        frame = sensor;
        frame[511-9*16 -: 16] = 16'h503C;
        send_frame(frame, 517);
        start_engine;
        expected_reply = 8'h3C;
        transaction(1);
        transaction(8'h80);
        $display("PASS  same RTL, new firmware reply 3C (%0d total reads)", reads);
        monitor_spi = 0;

        send_frame(sensor, 516);
        start_engine;
        check(!dut.running && oe === 0, "short frame ran");
        send_frame(sensor, 518);
        start_engine;
        check(!dut.running && oe === 0, "overlong frame ran");
        send_frame(pulse, 517);
        // Check execution exactly at clock boundaries, including restart.
        repeat (2) begin
            host[3] = 1;
            wait (dut.running === 1);
            @(negedge clk);
            host[3] = 0;
            repeat (4) begin
                @(negedge clk);
                check(oe === 8'h40 && pins_out[6] === 1, "short pulse");
            end
            @(negedge clk);
            check(oe === 0 && dut.running, "release timing");
            @(negedge clk);
            check(!dut.running && oe === 0, "HALT after pulse");
            #100;
        end
        $display("PASS  invalid frames, unguarded 4-cycle pulse and HALT restart");

        // A high guard on P7 must cancel a long delay and restart from PC 0.
        frame = 0;
        frame[516:512] = 5'b11111;
        frame[511 -: 16] = 16'h4019;
        frame[495 -: 16] = 16'hB0FF;
        frame[479 -: 16] = 16'hA002;
        send_frame(frame, 517);
        start_engine;
        check(oe === 0 && dut.running, "active-high guard idle");
        p7 = 1;
        #120;
        check(oe === 2 && dut.pc == 1, "guarded delay");
        delay_before_start = dut.core.delay_left;
        start_engine;
        check(dut.core.delay_left == delay_before_start - (100 / CLK_HALF_NS),
              "START disrupted running engine");
        p7 = 0;
        #1;
        check(oe === 0, "raw high guard release");
        #119;
        check(dut.pc == 0 && dut.core.delay_left == 0, "delay abort");
        p7 = 1;
        #120;
        check(oe === 2 && dut.core.delay_left > 240, "delay did not restart");
        host[4] = 1;
        #120;
        check(!dut.running && dut.image_valid && oe === 0, "STOP failed");
        host[4] = 0;
        #120;
        start_engine;
        check(oe === 2, "restart after STOP");
        ena = 0;
        #1;
        check(oe === 0, "disable release");
        #119;
        ena = 1;
        #120;
        check(!dut.image_valid && !dut.running, "disable retained program");
        $display("PASS  high guard, delay abort, START/STOP and disable");

        check_halt(16'h0000);
        check_halt(16'h6000);
        check_halt(16'h7001);
        check_halt(16'hB000);
        check_halt(16'hD000);
        check_halt(16'hE000);
        check_halt(16'hF000);
        $display("PASS  safe halt on invalid operations");
        $display("PASS  V2 RTL regression");
        $finish;
    end
    initial #100000000 $fatal(1, "timeout");
endmodule
`default_nettype wire
