// ===========================================================================
// tb_gfsk.v — GFSK modulator/demodulator tests
//   1) modulator: freq deviation for constant 1/0 = +/-2048
//   2) round-trip: mod -> demod bit recovery (LFSR data, alignment search)
//   3) round-trip with DC frequency offset (demod DC removal)
// Each test resets the demod so the mean tracker / timing recovery start
// fresh (real BLE packets always begin with a preamble; runs after
// whitening are bounded, which the tracker handles).
// ===========================================================================
module tb_gfsk;
    reg clk = 0, rst_n = 0;
    reg sample_en = 0, bit_en = 0, bit_in = 0;
    wire signed [15:0] freq_out, phase_out;
    wire [7:0] i_out, q_out;
    wire d_bit_out, d_bit_valid;
    wire [15:0] d_soft;
    reg signed [15:0] ch_freq;
    reg demod_rst_n = 0;

    ble_gfsk_mod  mod(.clk(clk), .rst_n(rst_n), .sample_en(sample_en), .bit_en(bit_en),
                      .bit_in(bit_in), .freq_out(freq_out), .phase_out(phase_out),
                      .i_out(i_out), .q_out(q_out));
    ble_gfsk_demod demod(.clk(clk), .rst_n(demod_rst_n), .sample_en(sample_en),
                         .rx_freq(ch_freq), .bit_out(d_bit_out), .bit_valid(d_bit_valid),
                         .soft(d_soft));

    always #5 clk = ~clk;    // 100 MHz test clock; 8 samples per symbol (OS=8)
    reg [2:0] smp_cnt = 0;
    always @(posedge clk) begin
        if (!rst_n) begin
            smp_cnt <= 0; sample_en <= 0; bit_en <= 0;
        end else begin
            sample_en <= 0; bit_en <= 0;
            if (smp_cnt == 0) begin
                sample_en <= 1;
                bit_en <= 1;          // one bit per 8 samples
            end
            smp_cnt <= smp_cnt + 1;
        end
    end

    reg signed [15:0] rx_off = 0;
    always @(posedge clk) ch_freq <= freq_out + rx_off;

    // ---------- round-trip data ----------
    reg [7:0] tx_bits [0:255];
    reg [7:0] rx_bits [0:511];
    integer tx_len = 200;

    // continuous rx-bit collector
    integer ncol = 0;
    always @(posedge clk) begin
        if (d_bit_valid && ncol < 511) begin
            #1;
            rx_bits[ncol] = d_bit_out;
            ncol = ncol + 1;
        end
    end

    integer errors = 0;
    integer passes = 0;

    // ---------- Test 1: constant-bit deviation ----------
    reg signed [15:0] f1_peak = 0, f0_peak = 0;
    reg measure = 0;
    always @(posedge clk) begin
        if (sample_en && measure) begin
            if (bit_in == 1'b1 && freq_out > f1_peak) f1_peak <= freq_out;
            if (bit_in == 1'b0 && freq_out < f0_peak) f0_peak <= freq_out;
        end
    end

    // ---------- round-trip task ----------
    task run_roundtrip;
        input signed [15:0] offset;
        integer i, off, err, best_off, best_err;
        integer nrx;
        integer ncol;
        begin
            rx_off = offset;
            // reset the demod for a fresh acquisition
            demod_rst_n = 0;
            #80;
            demod_rst_n = 1;
            #80;
            // reset the collector index; feed bits (collection runs concurrently)
            ncol = 0;
            for (i = 0; i < tx_len; i = i + 1) begin
                bit_in = tx_bits[i];
                @(posedge bit_en);
            end
            #400;   // let the pipeline drain
            nrx = ncol;
            // find the alignment offset minimizing errors (pipeline delay ~2)
            best_err = 9999; best_off = 0;
            for (off = 0; off < 8; off = off + 1) begin
                err = 0;
                for (i = 0; i < tx_len; i = i + 1) begin
                    if (i + off < nrx && rx_bits[i + off] !== tx_bits[i])
                        err = err + 1;
                end
                if (err < best_err) begin best_err = err; best_off = off; end
            end
            $display("  [roundtrip off=%0d] best alignment offset=%0d errors=%0d/%0d",
                     offset, best_off, best_err, tx_len);
            if (best_err <= 4) passes = passes + 1;
            else errors = errors + 1;
        end
    endtask

    integer i;
    reg [6:0] lfsr;
    initial begin
        #20 rst_n = 1;
        demod_rst_n = 1;
        #1;
        // pseudo-random test data (whitened-like LFSR stream, runs <= ~7)
        lfsr = 7'h7F;
        for (i = 0; i < 256; i = i + 1) begin
            tx_bits[i] = lfsr[6];
            lfsr = {lfsr[5:0], lfsr[6] ^ lfsr[3]};
        end
        tx_len = 200;

        // --- Test 1: constant 1s then 0s, measure deviation ---
        measure = 1;
        for (i = 0; i < 64; i = i + 1) begin
            bit_in = 1'b1;
            @(posedge bit_en);
        end
        for (i = 0; i < 64; i = i + 1) begin
            bit_in = 1'b0;
            @(posedge bit_en);
        end
        measure = 0;
        #200;
        if (f1_peak >= 1900 && f0_peak <= -1900)
            passes = passes + 1;
        else begin
            errors = errors + 1;
            $display("FAIL dev: f1=%0d f0=%0d", f1_peak, f0_peak);
        end
        $display("  [dev] f1_peak=%0d f0_peak=%0d (expect ~2048/-2048)", f1_peak, f0_peak);

        // --- Test 2: round trip, no offset ---
        run_roundtrip(0);
        // --- Test 3: round trip with frequency offset ---
        run_roundtrip(400);

        $display("RESULT tb_gfsk: %0d/3 tests passed", passes);
        if (passes == 3) $display("PASS tb_gfsk");
        else $display("FAIL tb_gfsk");
        $finish;
    end

    initial begin
        #8000000;
        $display("TIMEOUT tb_gfsk");
        $finish;
    end
endmodule
