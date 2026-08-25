// ===========================================================================
// ble_whitening.v — BLE data whitening / de-whitening
// Core Spec v5.3, Vol 6 Part B Sec 3.2
//
//   LFSR: 7-bit, polynomial x^7 + x^4 + 1
//   init: {1, channel[5:0]} with channel MSB at position 1
//         -> lfsr = (bitrev6(channel) << 1) | 1   [confirmed from spec text,
//            example channel 23 -> 0x75]
//   output: lfsr[6] BEFORE the shift; shift toward MSB; LSB-first bit stream.
//
//   TAP SELECTION (documented ambiguity):
//     - TAPS_LEGACY = 0 (default): feedback = lfsr[6] ^ lfsr[2]
//       Matches the empirically verified real-world whitening stream table
//       (ubertooth btle project, validated against on-air devices).
//     - TAPS_LEGACY = 1: feedback = lfsr[6] ^ lfsr[3]
//       Direct reading of the spec Figure 3.5 tap placement (x4 at stage 4).
//   TX and RX are symmetric under either selection.
//
// iverilog + yosys compatible, synthesizable.
// ===========================================================================
module ble_whitening #(
    parameter integer TAPS_LEGACY = 0
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       en,          // advance one bit (symbol clock)
    input  wire       load,        // reload LFSR from channel init (packet start)
    input  wire [6:0] channel,     // LE channel index 0..39
    input  wire       bit_in,      // data bit (LSB-first stream)
    output wire       bit_out      // whitened bit = bit_in ^ stream
);

    reg [6:0] lfsr;
    wire fb = TAPS_LEGACY ? (lfsr[6] ^ lfsr[3]) : (lfsr[6] ^ lfsr[2]);

    // per-channel init: reverse the 6 channel bits and append 1 at bit 0
    wire [5:0] chrev;
    genvar g;
    generate
        for (g = 0; g < 6; g = g + 1) begin : gen_chrev
            assign chrev[g] = channel[5 - g];
        end
    endgenerate

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            lfsr <= 7'h7F;
        else if (load)
            lfsr <= {chrev, 1'b1};
        else if (en) begin
            lfsr[0] <= fb;
            lfsr[6:1] <= lfsr[5:0];
        end
    end

    assign bit_out = bit_in ^ lfsr[6];

endmodule
