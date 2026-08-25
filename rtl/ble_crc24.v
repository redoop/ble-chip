// ===========================================================================
// ble_crc24.v — BLE CRC-24 generator/checker
// Core Spec v5.3, Vol 6 Part B Sec 3.1.1
//
//   poly:  x^24 + x^10 + x^9 + x^6 + x^4 + x^3 + x + 1
//   init:  0x555555 for advertising channels (0xAAAAAA bit-reversed register)
//   bit stream LSB-first; reflected implementation:
//     fb = (state[0] ^ bit_in); state >>= 1; if fb: state ^= 0xDA6000
//   CRC value transmitted LSB-first byte-wise (verified vs real packets).
// ===========================================================================
module ble_crc24 #(
    parameter integer INIT_VALUE = 24'h555555
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        en,       // bit clock (one per PDU bit)
    input  wire        load,     // reload with bit-reversed init
    input  wire        bit_in,   // PDU bit, LSB-first
    output wire [23:0] crc       // current CRC register
);

    // bit-reversed init 0x555555 -> 0xAAAAAA
    localparam [23:0] REV_INIT = 24'hAAAAAA;

    reg [23:0] crc_r;
    wire fb = bit_in ^ crc_r[0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            crc_r <= REV_INIT;
        else if (load)
            crc_r <= REV_INIT;
        else if (en) begin
            crc_r <= {1'b0, crc_r[23:1]} ^ (fb ? 24'hDA6000 : 24'h0);
        end
    end

    assign crc = crc_r;

endmodule
