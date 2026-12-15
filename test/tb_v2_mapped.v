// Pin-only smoke test for a flattened netlist, with no RTL hierarchy assumptions.
`timescale 1ns/1ps
module tb_v2_mapped;
    reg clk = 0, rst_n = 1, cs = 1, sclk = 0, mosi = 0;
    reg [7:0] host = 0;
    wire [7:0] data, out, oe;
    reg [516:0] bits;
    reg [15:0] tx = 16'h0196, rx;
    integer i, fd;
    always #5 clk = ~clk;
    tt_um_sartajo_emulator dut (
        .clk(clk), .rst_n(rst_n), .ena(1'b1), .ui_in(host),
        .uio_in({5'b0, mosi, sclk, cs}), .uio_oe(oe),
        .uio_out(out), .uo_out(data)
    );
    initial begin
        fd = $fopen("spi_sensor.bits", "r");
        if (!fd || $fscanf(fd, "%b", bits) != 1) $fatal(1, "missing firmware");
        $fclose(fd);
        #3 rst_n = 0;
        #100 rst_n = 1;
        #120 host[2] = 1;
        #100;
        for (i=516; i>=0; i=i-1) begin
            host[0] = bits[i];
            #100 host[1] = 1;
            #100 host[1] = 0;
        end
        #100 host = 0;
        #100 host[3] = 1;
        #100 host[3] = 0;
        #100;
        if (oe !== 0) $fatal(1, "drive before CS");
        cs = 0;
        #120;
        for (i=15; i>=0; i=i-1) begin
            mosi = tx[i];
            #500;
            if (oe !== 8'h08) $fatal(1, "wrong output mask %h", oe);
            rx[i] = out[3];
            sclk = 1;
            #500 sclk = 0;
        end
        cs = 1;
        #120;
        if (oe !== 0 || data !== 1 || rx !== 16'h00A5)
            $fatal(1, "oe=%h data=%h rx=%h", oe, data, rx);
        $display("PASS  mapped CMOS5L sensor, report 01 and response A5");
        $finish;
    end
endmodule
