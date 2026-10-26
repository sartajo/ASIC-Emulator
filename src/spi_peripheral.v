module spi_slave (
    input  wire       clk,
    input  wire       rst,       // Active-high reset
    input  wire       sclk,
    input  wire       cs,        // Active-low chip select
    input  wire       mosi,

    output reg        miso,
    output wire       miso_oe,   // 1 = drive MISO; 0 = release pin
    output reg [7:0]  rx_data,   // Received command
    output reg        rx_done   // One clk pulse when command completes
);

    localparam RECEIVE = 2'd0;
    localparam RESPOND = 2'd1;
    localparam WAIT_CS = 2'd2;

    reg [1:0] state;
    reg [2:0] bit_cnt;
    reg [7:0] rx_shift;
    reg [7:0] tx_shift;

    // Two-stage input synchronizers.
    reg sclk_meta, sclk_sync;
    reg cs_meta,   cs_sync;
    reg mosi_meta, mosi_sync;

    // Previous synchronized SCLK value for edge detection.
    reg sclk_prev;

    wire sclk_rising;
    wire sclk_falling;
    wire [7:0] received_byte;

    assign sclk_rising  =  sclk_sync && !sclk_prev;
    assign sclk_falling = !sclk_sync &&  sclk_prev;

    // Include the bit being sampled on this edge.
    assign received_byte = {rx_shift[6:0], mosi_sync};

    // Raw CS/reset disable the output immediately.
    // Synchronized CS delays enabling until selection is recognized.
    assign miso_oe = !rst && !cs && !cs_sync;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            sclk_meta <= 1'b0;
            sclk_sync <= 1'b0;
            sclk_prev <= 1'b0;

            cs_meta   <= 1'b1;
            cs_sync   <= 1'b1;

            mosi_meta <= 1'b0;
            mosi_sync <= 1'b0;
        end else begin
            sclk_meta <= sclk;
            sclk_sync <= sclk_meta;
            sclk_prev <= sclk_sync;

            cs_meta   <= cs;
            cs_sync   <= cs_meta;

            mosi_meta <= mosi;
            mosi_sync <= mosi_meta;
        end
    end

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state    <= RECEIVE;
            bit_cnt  <= 3'd0;
            rx_shift <= 8'h00;
            tx_shift <= 8'h00;
            rx_data  <= 8'h00;
            rx_done  <= 1'b0;
            miso     <= 1'b0;
        end else begin
            rx_done <= 1'b0;

            if (cs_sync) begin
                // Deselecting aborts any partial transaction.
                state    <= RECEIVE;
                bit_cnt  <= 3'd0;
                rx_shift <= 8'h00;
                tx_shift <= 8'h00;
                miso     <= 1'b0;
            end else begin
                case (state)
                    RECEIVE: begin
                        // MISO sends zeros during the command byte.
                        miso <= 1'b0;

                        if (sclk_rising) begin
                            rx_shift <= received_byte;

                            if (bit_cnt == 3'd7) begin
                                rx_data <= received_byte;
                                rx_done <= 1'b1;
                                bit_cnt <= 3'd0;
                                state   <= RESPOND;

                                if (received_byte == 8'h01)
                                    tx_shift <= 8'hA5;
                                else
                                    tx_shift <= 8'h00;
                            end else begin
                                bit_cnt <= bit_cnt + 3'd1;
                            end
                        end
                    end

                    RESPOND: begin
                        // The falling edge after the last command bit
                        // places response bit 7 on MISO.
                        if (sclk_falling) begin
                            miso     <= tx_shift[7];
                            tx_shift <= {tx_shift[6:0], 1'b0};
                        end

                        // The controller samples MISO on rising edges.
                        if (sclk_rising) begin
                            if (bit_cnt == 3'd7) begin
                                bit_cnt <= 3'd0;
                                state   <= WAIT_CS;
                            end else begin
                                bit_cnt <= bit_cnt + 3'd1;
                            end
                        end
                    end

                    WAIT_CS: begin
                        // Extra bytes return zero until deselection.
                        // Preserve the last response bit until falling edge.
                        if (sclk_falling)
                            miso <= 1'b0;
                    end

                    default: begin
                        state    <= RECEIVE;
                        bit_cnt  <= 3'd0;
                        rx_shift <= 8'h00;
                        tx_shift <= 8'h00;
                        miso     <= 1'b0;
                    end
                endcase
            end
        end
    end

endmodule