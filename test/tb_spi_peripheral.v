// Standalone, self-checking SPI mode-0 testbench.
`timescale 1ns/1ps
module tb_spi_peripheral;
    reg clk = 0;
    always #5 clk = ~clk;
    reg rst = 0, sclk = 0, cs = 1, mosi = 0;
    wire miso, miso_oe, rx_done;
    wire [7:0] rx_data;
    // Model the top-level output-enable connection.
    tri miso_bus;
    assign miso_bus = miso_oe ? miso : 1'bz;
    spi_slave dut (
        .clk(clk), .rst(rst), .sclk(sclk), .cs(cs), .mosi(mosi),
        .miso(miso), .miso_oe(miso_oe),
        .rx_data(rx_data), .rx_done(rx_done)
    );

    integer pulses = 0, cases = 0;
    integer half_period = 500;
    reg last_done = 0;
    reg [7:0] captured_command = 0;
    reg held_miso;
    reg [7:0] got;
    reg sampled;
    integer command, phase, n, before_count;

    task check;
        input condition;
        input [511:0] message;
        begin
            if (condition !== 1'b1)
                $fatal(1, "%0t: %0s", $time, message);
        end
    endtask

    // Observe after sequential nonblocking assignments have settled.
    always @(posedge clk) begin
        #1;
        if (rst) begin
            check(rx_done === 0, "rx_done asserted during reset");
            last_done = 0;
        end else begin
            check(!(rx_done && last_done), "rx_done longer than one clk");
            if (rx_done) begin
                pulses = pulses + 1;
                captured_command = rx_data;
            end
            last_done = rx_done;
        end
        // Settle same-time testbench pin changes and continuous assignments.
        #0;
        if (rst || cs)
            check(miso_oe === 0, "MISO driven during reset/deselection");
    end

    task select_device;
        begin
            sclk = 0;
            cs = 0;
            #120;
            check(miso_oe === 1, "MISO not enabled after selection");
        end
    endtask

    task deselect_device;
        begin
            cs = 1;
            #1;
            check(miso_oe === 0, "MISO not released immediately");
            check(miso_bus === 1'bz, "MISO pin not high impedance");
            sclk = 0;
            mosi = 0;
            #119;
        end
    endtask

    task reset_device;
        begin
            rst = 1;
            #1;
            check(miso_oe === 0, "reset did not release MISO");
            #36;
            check(rx_data === 0, "reset did not clear rx_data");
            check(rx_done === 0, "reset did not clear rx_done");
            rst = 0;
            #123;
        end
    endtask

    task transfer_bit;
        input outgoing;
        output incoming;
        begin
            mosi = outgoing;
            #(half_period);
            // Sample at the controller edge, before the DUT detects it.
            check(miso_oe === 1, "MISO disabled during transfer");
            incoming = miso_bus;
            held_miso = miso_bus;
            sclk = 1;
            #(half_period / 2);
            check(miso_bus === held_miso, "MISO changed during SCLK high");
            #(half_period - half_period / 2);
            check(miso_bus === held_miso, "MISO changed before falling edge");
            sclk = 0;
        end
    endtask

    task transfer_byte;
        input [7:0] outgoing;
        output [7:0] incoming;
        integer bit_index;
        begin
            for (bit_index = 7; bit_index >= 0; bit_index = bit_index - 1)
                transfer_bit(outgoing[bit_index], incoming[bit_index]);
        end
    endtask

    task transaction;
        input [7:0] cmd;
        integer start_count;
        reg [7:0] value;
        begin
            start_count = pulses;
            select_device;
            transfer_byte(cmd, value);
            check(value === 8'h00, "nonzero MISO during command");
            check(pulses == start_count + 1, "command completion count");
            check(captured_command === cmd, "received command mismatch");
            check(rx_data === cmd, "rx_data mismatch");
            transfer_byte(8'h96, value);
            if (cmd == 8'h01)
                check(value === 8'hA5, "expected A5 response");
            else
                check(value === 8'h00, "unsupported command response");
            // A second command under the same CS must be ignored.
            transfer_byte(8'h01, value);
            check(value === 0, "extra byte not zero");
            transfer_byte(8'h00, value);
            check(value === 0, "extra command incorrectly accepted");
            check(pulses == start_count + 1, "unexpected rx_done pulse");
            check(rx_data === cmd, "rx_data changed after command");
            deselect_device;
            cases = cases + 1;
        end
    endtask

    initial begin
        if ($test$plusargs("waves")) begin
            $dumpfile("spi.vcd");
            $dumpvars(0, tb_spi_peripheral);
        end
        #2;
        reset_device;
        check(miso_bus === 1'bz, "idle MISO not released");

        // Sweep all command bytes at three asynchronous clock alignments.
        // SPI periods: 1000, 1014, 1034 ns; system period: 10 ns.
        for (phase = 0; phase < 3; phase = phase + 1) begin
            case (phase)
                0: half_period = 500;
                1: half_period = 507;
                2: half_period = 517;
            endcase
            #3;
            for (command = 0; command < 256; command = command + 1)
                transaction(command);
        end

        half_period = 500;
        // Abort after each possible partial command length.
        for (n = 1; n < 8; n = n + 1) begin
            before_count = pulses;
            select_device;
            repeat (n) transfer_bit(1'b1, sampled);
            // Also exercise deselection while SCLK is high.
            #100;
            sclk = 1;
            #1;
            deselect_device;
            check(pulses == before_count, "aborted command completed");
            transaction(8'h01);
        end

        // Abort after 0..7 response bits, then verify a fresh command.
        for (n = 0; n < 8; n = n + 1) begin
            select_device;
            transfer_byte(8'h01, got);
            repeat (n) transfer_bit(1'b0, sampled);
            deselect_device;
            transaction(8'h01);
        end

        // Reset mid-command and mid-response; CS remains low during reset.
        select_device;
        repeat (3) transfer_bit(1'b1, sampled);
        reset_device;
        deselect_device;
        transaction(8'h01);

        select_device;
        transfer_byte(8'h01, got);
        repeat (3) transfer_bit(1'b0, sampled);
        reset_device;
        deselect_device;
        transaction(8'h01);

        // Clocks while deselected must not generate receive events.
        before_count = pulses;
        repeat (16) begin
            mosi = ~mosi;
            #500 sclk = 1;
            #500 sclk = 0;
        end
        #120;
        check(pulses == before_count, "received while deselected");
        transaction(8'h01);
        $display("PASS: %0d complete transactions; abort/reset/idle checks passed", cases);
        $finish;
    end

    initial begin
        #100000000;
        $fatal(1, "testbench timeout");
    end
endmodule
