// ===========================================================================
// ble_phy_tx.v — BLE LE 1M PHY transmitter (preamble + AA + PDU + CRC)
// Core Spec v5.3, Vol 6 Part B Sec 3.1/3.2
//
//   Byte-stream PDU input (2-byte BLE header, byte1 == payload length L):
//     pdu_wr / pdu_byte push into an internal 40-byte FIFO; tx_start begins
//     transmission of the queued PDU.
//   Frame on air (all bits LSB-first, 1 Msym/s, one symbol per bit_en):
//     1) preamble: 0xAA if AA LSB == 0 else 0x55 (not whitened)
//     2) access address (32 bits, not whitened)
//     3) PDU (2+L bytes): each bit feeds the CRC-24 generator (per spec the
//        CRC is computed over the whole PDU before whitening) and is whitened
//        OUT — the whitening LFSR runs CONTINUOUSLY over PDU+CRC (no reset at
//        the CRC boundary) per Vol 6 Part B Sec 3.2.
//     4) CRC-24 (3 bytes), transmitted LSB-first byte-wise, whitened.
//
//   Timing: whitening/CRC shift once per symbol at the bit_en strobe; the
//   whitened bit is sampled pre-shift (state k paired with PDU bit k).
// ===========================================================================
module ble_phy_tx (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        bit_en,        // 1 Msym/s strobe
    input  wire [6:0]  channel,       // LE channel index 0..39
    input  wire [31:0] access_addr,   // access address
    input  wire [7:0]  pdu_byte,      // PDU byte input
    input  wire        pdu_wr,        // push pulse (idle only)
    input  wire        tx_start,      // start transmitting queued PDU
    output reg         tx_busy,
    output reg         tx_bit         // serial output to GFSK modulator
);

    localparam DEPTH = 40;                 // max ADV PDU = 2 + 37 bytes
    localparam IDLE=3'd0, PRE=3'd1, AA=3'd2, PDU0=3'd3, PDU=3'd4, CRC=3'd5;

    // ---- FSM registers (declared before the continuous assigns below) ----
    reg [2:0] state;
    reg [2:0] pre_cnt, bit_cnt;
    reg [4:0] aa_cnt, crc_cnt;
    reg [7:0] byte_cnt;
    reg [7:0] pdu_len;         // payload length L from header byte 1
    reg [7:0] cur_byte;        // PDU byte currently serializing

    wire [7:0] prem = access_addr[0] ? 8'h55 : 8'hAA;   // preamble byte
    wire pdu_bit = cur_byte[bit_cnt];
    wire [23:0] crc_val;         // CRC register (declared early)

    // whitening input: PDU bit in PDU phase, CRC bit in CRC phase
    wire wh_in = (state == PDU) ? pdu_bit :
                 (state == CRC) ? crc_val[crc_cnt] : 1'b0;
    // CRC input: unwhitened PDU bit only
    wire crc_in = pdu_bit;

    // ---- whitening / CRC building blocks ----
    wire wh_out;
    reg  wh_load;
    reg  crc_load;

    // enable strokes must be SINGLE-CYCLE pulses that fire ONE CYCLE AFTER the
// bit_en tick: the whitening/CRC LFSRs must shift after the output bit has
// been sampled (a strobe active at the tick edge itself shifts the LFSR into
// the next state before bit k's whitened value is computed). bit_en_d is the
// 1-cycle-delayed bit_en.
    reg bit_en_d;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) bit_en_d <= 1'b0;
        else        bit_en_d <= bit_en;
    end
    wire wh_en = bit_en_d && (state == PDU0 || state == PDU || state == CRC);
    wire crc_en = bit_en_d && (state == PDU0 || state == PDU);

    ble_whitening wh (
        .clk(clk), .rst_n(rst_n), .en(wh_en), .load(wh_load),
        .channel(channel), .bit_in(wh_in), .bit_out(wh_out)
    );
    ble_crc24 crc (
        .clk(clk), .rst_n(rst_n), .en(crc_en), .load(crc_load),
        .bit_in(crc_in), .crc(crc_val)
    );

    // ---- PDU FIFO ----
    reg [7:0] fifo [0:DEPTH-1];
    reg [5:0] fifo_count;
    reg [5:0] rd_ptr;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            fifo_count <= 6'd0;
        else if (!tx_busy && pdu_wr && fifo_count < DEPTH) begin
            fifo[fifo_count] <= pdu_byte;
            fifo_count <= fifo_count + 1'b1;
        end
    end

    // ---- main FSM ----
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= IDLE;
            tx_busy    <= 1'b0;
            tx_bit     <= 1'b0;
            pre_cnt    <= 3'd0;
            aa_cnt     <= 5'd0;
            bit_cnt    <= 3'd0;
            byte_cnt   <= 8'd0;
            crc_cnt    <= 5'd0;
            pdu_len    <= 8'd0;
            cur_byte   <= 8'd0;
            rd_ptr     <= 6'd0;
            wh_load    <= 1'b0;
            crc_load   <= 1'b0;
        end else if (bit_en) begin
            wh_load <= 1'b0;     // load stays a pulse cleared each tick
            crc_load<= 1'b0;
            case (state)
                IDLE: begin
                    tx_busy <= 1'b0;
                    if (tx_start && fifo_count >= 6'd2) begin
                        tx_busy <= 1'b1;
                        state   <= PRE;
                        pre_cnt <= 3'd0;
                        rd_ptr  <= 6'd0;
                    end
                end
                PRE: begin
                    tx_bit <= prem[pre_cnt];
                    if (pre_cnt == 3'd7) begin
                        state  <= AA;
                        aa_cnt <= 5'd0;
                    end else
                        pre_cnt <= pre_cnt + 1'b1;
                end
                AA: begin
                    tx_bit <= access_addr[aa_cnt];
                    if (aa_cnt == 5'd31) begin
                        // one tick BEFORE the first PDU bit: pre-load whitening
                        // + CRC so their init states are stable at bit 0, and
                        // latch header byte 0 into the serializer
                        state    <= PDU0;
                        bit_cnt  <= 3'd0;
                        byte_cnt <= 8'd0;
                        cur_byte <= fifo[rd_ptr];
                        rd_ptr   <= rd_ptr + 1'b1;
                        wh_load  <= 1'b1;
                        crc_load <= 1'b1;
                    end else
                        aa_cnt <= aa_cnt + 1'b1;
                end
                PDU0: begin
                    // first PDU bit: whitener/CRC hold init (loaded last tick)
                    tx_bit <= wh_out;      // pdu_bit0 ^ init[6]
                    bit_cnt <= 3'd1;       // advance to PDU phase
                    state   <= PDU;
                end
                PDU: begin
                    // header byte 1 == payload length L
                    if (byte_cnt == 8'd1 && bit_cnt == 3'd0)
                        pdu_len <= cur_byte;
                    tx_bit <= wh_out;      // pdu_bit ^ lfsr[6], pre-shift state
                    if (bit_cnt == 3'd7) begin
                        if (byte_cnt == pdu_len + 8'd1) begin
                            state   <= CRC;
                            crc_cnt <= 5'd0;
                        end else begin
                            byte_cnt <= byte_cnt + 1'b1;
                            bit_cnt  <= 3'd0;
                            cur_byte <= fifo[rd_ptr];
                            rd_ptr   <= rd_ptr + 1'b1;
                        end
                    end else
                        bit_cnt <= bit_cnt + 1'b1;
                end
                CRC: begin
                    tx_bit <= wh_out;      // crc bit ^ lfsr[6]
                    if (crc_cnt == 5'd23) begin
                        state      <= IDLE;
                        tx_busy    <= 1'b0;
                        fifo_count <= 6'd0;   // packet done, drain FIFO
                        rd_ptr     <= 6'd0;
                    end else
                        crc_cnt <= crc_cnt + 1'b1;
                end
            endcase
        end
    end

endmodule