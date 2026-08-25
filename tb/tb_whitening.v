// ===========================================================================
// tb_whitening.v — whitening unit test against golden vectors
// Timing discipline: change inputs AFTER #1 past the clock edge; sample the
// combinational bit_out BEFORE the shift edge (pre-shift LFSR state).
// ===========================================================================
module tb_whitening;
`include "ble_golden.vh"
    reg clk = 0, rst_n = 0;
    reg en, load, bit_in;
    reg [6:0] channel;
    wire bit_out;
    integer errors = 0, total = 0;

    ble_whitening #(.TAPS_LEGACY(0)) dut (
        .clk(clk), .rst_n(rst_n), .en(en), .load(load),
        .channel(channel), .bit_in(bit_in), .bit_out(bit_out)
    );

    always #5 clk = ~clk;

    // test data cases (mirrors ble_ref.py)
    reg [7:0] case_data [0:4][0:15];
    integer case_len [0:4];
    initial begin
        case_data[0][0] = 8'h00; case_len[0] = 0;
        case_data[1][0] = 8'h00; case_len[1] = 1;
        case_data[2][0] = 8'hAA; case_data[2][1] = 8'h00; case_len[2] = 2;
        case_data[3][0] = 8'h2E; case_data[3][1] = 8'h08; case_data[3][2] = 8'h00;
        case_data[3][3] = 8'h00; case_data[3][4] = 8'h00; case_data[3][5] = 8'h00;
        case_data[3][6] = 8'h00; case_data[3][7] = 8'h00; case_data[3][8] = 8'h00;
        case_data[3][9] = 8'h00; case_len[3] = 10;
        for (integer i = 0; i < 16; i = i + 1) case_data[4][i] = i[7:0];
        case_len[4] = 16;
    end

    integer ch, cs, i, j;
    reg [7:0] got;
    initial begin
        #20 rst_n = 1;
        #1;
        for (ch = 0; ch < WHITEN_NCHAN; ch = ch + 1) begin
            for (cs = 0; cs < WHITEN_NCASE; cs = cs + 1) begin
                channel = WHITEN_CHANNELS[ch];
                load = 1; en = 0; bit_in = 0;
                #1;
                @(posedge clk);      // load edge
                #1;
                load = 0;
                for (i = 0; i < case_len[cs]; i = i + 1) begin
                    got = 0;
                    for (j = 0; j < 8; j = j + 1) begin
                        bit_in = case_data[cs][i][j];
                        en = 1;
                        #1;
                        got[j] = bit_out;      // sample pre-shift state
                        @(posedge clk);        // shift edge
                        #1;
                        en = 0;
                    end
                    total = total + 1;
                    if (got !== WHITEN_GOLDEN[ch][cs][i]) begin
                        errors = errors + 1;
                        $display("FAIL whiten ch=%0d case=%0d byte=%0d: got %02X expect %02X",
                                 WHITEN_CHANNELS[ch], cs, i, got, WHITEN_GOLDEN[ch][cs][i]);
                    end
                end
            end
        end
        if (errors == 0)
            $display("PASS tb_whitening: %0d vectors", total);
        else
            $display("FAIL tb_whitening: %0d/%0d errors", errors, total);
        $finish;
    end

    initial begin
        #500000;
        $display("TIMEOUT tb_whitening");
        $finish;
    end
endmodule
