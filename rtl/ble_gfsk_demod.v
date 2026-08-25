// ===========================================================================
// ble_gfsk_demod.v — BLE GFSK demodulator with early-late timing recovery
// (LE 1M PHY, OS=8)
//
//   Input:  rx_freq[15:0] signed frequency samples @ 8 MHz
//   1) DC/frequency-offset removal: leaky-mean tracker
//   2) Early-late gate symbol-timing recovery (decision-directed):
//      split each symbol window into early/late halves; if the early half
//      has more energy, the window is early -> advance the sampling phase;
//      if the late half dominates, delay it. Works with any data pattern.
//   3) Integrate-and-dump over 8 samples; bit = sign of accumulated deviation.
//   Output: bit_out + bit_valid (symbol rate), soft[15:0], sym_phase[2:0]
//
//   NOTE (fix): the early/late halves must be split ROTATED with the sampling
//   phase (sym_phase), not on the absolute sample index — otherwise a
//   wandering phase computes its own correction on the wrong halves and
//   marches monotonically instead of re-acquiring.
// ===========================================================================
module ble_gfsk_demod (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sample_en,        // 8 MHz sample strobe
    input  wire signed [15:0] rx_freq,   // signed frequency offset
    output reg         bit_out,
    output reg         bit_valid,
    output reg  [15:0] soft,
    output reg  [2:0]  sym_phase          // recovered symbol boundary phase
);

    integer k;

    // ---------- DC offset removal ----------
    reg signed [15:0] mean_r;
    reg signed [15:0] dc_freq;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mean_r <= 16'sd0;
            dc_freq <= 16'sd0;
        end else if (sample_en) begin
            mean_r <= mean_r + ((rx_freq - mean_r) >>> 7);
            dc_freq <= rx_freq - mean_r;
        end
    end

    // ---------- integrate-and-dump with early/late split ----------
    reg signed [15:0] acc;      // full-window accumulator
    reg signed [15:0] acc_e;    // early half
    reg signed [15:0] acc_l;    // late half
    reg [2:0] cnt;
    reg signed [15:0] last_acc_e, last_acc_l;

    // rotated phase within the CURRENT dump window: the early/late halves
    // must follow the sampling phase (sym_phase), not the absolute sample
    // index — otherwise a wandering phase computes its own correction on the
    // wrong halves and marches monotonically instead of re-acquiring
    wire [2:0] wrot = cnt - sym_phase;

    wire signed [15:0] e_l_diff =
        (last_acc_e >= 0 ? last_acc_e : -last_acc_e) -
        (last_acc_l >= 0 ? last_acc_l : -last_acc_l);

    // combinational next phase: correct by one sample per symbol when the
    // energy imbalance is significant
    wire [2:0] next_phase =
        (e_l_diff >  16'sd1600) ? sym_phase - 3'd1 :
        (e_l_diff < -16'sd1600) ? sym_phase + 3'd1 : sym_phase;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            acc <= 16'sd0;
            acc_e <= 16'sd0;
            acc_l <= 16'sd0;
            cnt <= 3'd0;
            bit_out <= 1'b0;
            bit_valid <= 1'b0;
            soft <= 16'sd0;
            sym_phase <= 3'd0;
            last_acc_e <= 16'sd0;
            last_acc_l <= 16'sd0;
        end else if (sample_en) begin
            acc  <= acc + dc_freq;
            if (wrot[2] == 1'b0) acc_e <= acc_e + dc_freq;  // window offsets 0..3
            else                 acc_l <= acc_l + dc_freq;  // window offsets 4..7
            if (cnt == sym_phase) begin
                // dump decision from the completed window
                bit_out   <= acc >= 0 ? 1'b1 : 1'b0;
                soft      <= acc >= 0 ? acc : -acc;
                bit_valid <= 1'b1;
                // early-late timing correction + keep the next window aligned
                sym_phase <= next_phase;
                cnt       <= next_phase + 1;
                last_acc_e <= acc_e;
                last_acc_l <= acc_l;
                acc       <= 16'sd0;
                acc_e     <= 16'sd0;
                acc_l     <= 16'sd0;
            end else begin
                bit_valid <= 1'b0;
                cnt       <= cnt + 1;
            end
        end else begin
            bit_valid <= 1'b0;
        end
    end

endmodule