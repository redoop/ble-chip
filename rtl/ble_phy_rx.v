// ===========================================================================
// ble_phy_rx.v — BLE LE 1M PHY receiver (AA correlation + de-whitening + CRC)
// Core Spec v5.3, Vol 6 Part B Sec 3.1/3.2
//
//   Input: demodulated serial bit stream (rx_bit, one per rx_bit_valid strobe).
//   Frame reception:
//     1) SEARCH: 32-bit access-address correlation. Bits shift into a register
//        ({rx_bit, shreg[31:1]} — newest at MSB) so that after the 32 AA bits
//        arrive the register equals access_addr exactly (AA is transmitted
//        LSB-first, i.e. bit 0 first).
//     2) PDU: de-whitens PDU bits (whitening LFSR pre-loaded at AA match,
//        running CONTINUOUSLY through PDU+CRC), reassembles bytes LSB-first,
//        latches payload length L from header byte 1, feeds de-whitened PDU
//        bits into the CRC-24 checker, and emits rx_byte/rx_byte_valid.
//     3) CRC: collects the 24 de-whitened CRC bits; on completion compares
//        them with the checker state and reports rx_done + rx_crc_ok.
// ===========================================================================
module ble_phy_rx (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [6:0]  channel,
    input  wire [31:0] access_addr,
    input  wire        rx_bit,        // demodulated bit
    input  wire        rx_bit_valid,  // symbol strobe from demodulator
    output reg  [7:0]  rx_byte,
    output reg         rx_byte_valid,
    output reg         rx_done,       // pulse at frame end
    output reg         rx_crc_ok,
    output reg         rx_busy
);

    localparam SEARCH = 2'd0, PDU = 2'd1, CRC = 2'd2;

    // ---- FSM state (declared before the enable-strobe wires below) ----
    reg [1:0] state;

    // ---- de-whitening / CRC checker ----
    wire wh_out;
    reg  wh_load;
    wire [23:0] crc_val;
    reg  crc_load;

    // enable strokes must be SINGLE-CYCLE pulses that fire ONE CYCLE AFTER
    // the rx_bit_valid edge (same LFSR sampling/shift pairing as the TX):
    // rv_d is the 1-cycle-delayed rx_bit_valid
    reg rv_d;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) rv_d <= 1'b0;
        else        rv_d <= rx_bit_valid;
    end
    wire wh_en  = rv_d && (state == PDU || state == CRC);
    wire crc_en = rv_d && (state == PDU);

    ble_whitening wh (
        .clk(clk), .rst_n(rst_n), .en(wh_en), .load(wh_load),
        .channel(channel), .bit_in(rx_bit), .bit_out(wh_out)
    );
    ble_crc24 crc (
        .clk(clk), .rst_n(rst_n), .en(crc_en), .load(crc_load),
        .bit_in(wh_out), .crc(crc_val)
    );

    wire dewh = wh_out;                // de-whitened received bit

    // ---- FSM registers ----
    reg [31:0] shreg;
    reg [2:0]  bit_cnt;
    reg [7:0]  byte_cnt;
    reg [7:0]  pdu_len;
    reg [7:0]  byte_a;                 // byte assembler
    reg [4:0]  crc_cnt;
    reg [23:0] crc_rx;                 // received (de-whitened) CRC bits

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state         <= SEARCH;
            shreg         <= 32'd0;
            rx_busy       <= 1'b0;
            rx_done       <= 1'b0;
            rx_crc_ok     <= 1'b0;
            rx_byte       <= 8'd0;
            rx_byte_valid <= 1'b0;
            bit_cnt       <= 3'd0;
            byte_cnt      <= 8'd0;
            pdu_len       <= 8'd0;
            byte_a        <= 8'd0;
            crc_cnt       <= 5'd0;
            crc_rx        <= 24'd0;
            wh_load       <= 1'b0;
            crc_load      <= 1'b0;
        end else begin
            wh_load  <= 1'b0;
            crc_load <= 1'b0;
            rx_done  <= 1'b0;
            rx_byte_valid <= 1'b0;
            if (rx_bit_valid) begin
                case (state)
                    SEARCH: begin
                        if ({rx_bit, shreg[31:1]} == access_addr) begin
                            state    <= PDU;
                            rx_busy  <= 1'b1;
                            bit_cnt  <= 3'd0;
                            byte_cnt <= 8'd0;
                            wh_load  <= 1'b1;   // de-whitener init before PDU bit 0
                            crc_load <= 1'b1;   // CRC checker reset before PDU bit 0
                        end
                        shreg <= {rx_bit, shreg[31:1]};
                    end
                    PDU: begin
                        byte_a <= {byte_a[6:0], dewh};
                        if (byte_cnt == 8'd1 && bit_cnt == 3'd7)
                            pdu_len <= {byte_a[6:0], dewh};
                        if (bit_cnt == 3'd7) begin
                            rx_byte <= {byte_a[6:0], dewh};
                            rx_byte_valid <= 1'b1;
                            if (byte_cnt == pdu_len + 8'd1) begin
                                state   <= CRC;
                                crc_cnt <= 5'd0;
                            end else begin
                                byte_cnt <= byte_cnt + 1'b1;
                                bit_cnt  <= 3'd0;
                            end
                        end else
                            bit_cnt <= bit_cnt + 1'b1;
                    end
                    CRC: begin
                        if (crc_cnt == 5'd23) begin
                            state     <= SEARCH;
                            rx_busy   <= 1'b0;
                            rx_done   <= 1'b1;
                            rx_crc_ok <= ({crc_rx[22:0], dewh} == crc_val);
                            crc_rx    <= {crc_rx[22:0], dewh};
                        end else begin
                            crc_cnt <= crc_cnt + 1'b1;
                            crc_rx  <= {crc_rx[22:0], dewh};
                        end
                    end
                endcase
            end
        end
    end

endmodule