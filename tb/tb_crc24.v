// ===========================================================================
// tb_crc24.v — CRC-24 unit test against golden vectors
// Timing discipline: change inputs AFTER #1 past the clock edge (avoids the
// classic active-region race between TB continuations and DUT sampling).
// ===========================================================================
module tb_crc24;
`include "ble_golden.vh"
    reg clk = 0, rst_n = 0;
    reg en, load, bit_in;
    wire [23:0] crc;
    integer errors = 0, total = 0;

    ble_crc24 dut (.clk(clk), .rst_n(rst_n), .en(en), .load(load),
                   .bit_in(bit_in), .crc(crc));

    always #5 clk = ~clk;

    reg [7:0] case_data [0:4][0:31];
    integer case_len [0:4];
    initial begin
        case_len[0] = 0;
        case_data[1][0] = 8'h00; case_len[1] = 1;
        case_data[2][0] = 8'h0E; case_data[2][1] = 8'h00; case_len[2] = 2;
        // real captured Nordic UART ADV_IND PDU
        case_data[3][0] = 8'h60; case_data[3][1] = 8'h16; case_data[3][2] = 8'hA7;
        case_data[3][3] = 8'hAC; case_data[3][4] = 8'hF3; case_data[3][5] = 8'hDD;
        case_data[3][6] = 8'h67; case_data[3][7] = 8'hF3; case_data[3][8] = 8'h02;
        case_data[3][9] = 8'h01; case_data[3][10] = 8'h05; case_data[3][11] = 8'h0C;
        case_data[3][12] = 8'h09; case_data[3][13] = 8'h4E; case_data[3][14] = 8'h6F;
        case_data[3][15] = 8'h72; case_data[3][16] = 8'h64; case_data[3][17] = 8'h69;
        case_data[3][18] = 8'h63; case_data[3][19] = 8'h5F; case_data[3][20] = 8'h55;
        case_data[3][21] = 8'h41; case_data[3][22] = 8'h52; case_data[3][23] = 8'h54;
        case_len[3] = 24;
        for (integer i = 0; i < 16; i = i + 1) case_data[4][i] = i[7:0];
        case_len[4] = 16;
    end

    integer cs, i, j;
    initial begin
        #20 rst_n = 1;
        #1;
        for (cs = 0; cs < CRC_NCASES; cs = cs + 1) begin
            load = 1; en = 0; bit_in = 0;
            #1;
            @(posedge clk);      // load edge: DUT samples load=1
            #1;
            load = 0;
            for (i = 0; i < case_len[cs]; i = i + 1) begin
                for (j = 0; j < 8; j = j + 1) begin
                    bit_in = case_data[cs][i][j];
                    en = 1;
                    #1;
                    @(posedge clk);   // shift edge: DUT samples en=1, bit_in
                    #1;
                    en = 0;
                end
            end
            total = total + 1;
            if (crc !== CRC_GOLDEN[cs]) begin
                errors = errors + 1;
                $display("FAIL crc case %0d: got %06h expect %06h", cs, crc, CRC_GOLDEN[cs]);
            end
        end
        if (errors == 0)
            $display("PASS tb_crc24: %0d vectors (incl. real-packet CRC 0xA3B99D)", total);
        else
            $display("FAIL tb_crc24: %0d/%0d errors", errors, total);
        $finish;
    end

    initial begin
        #500000;
        $display("TIMEOUT tb_crc24");
        $finish;
    end
endmodule
