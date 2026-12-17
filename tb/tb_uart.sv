// ============================================================
// Self-checking testbench for uart_top
//  - loopback: tx_serial -> rx_serial
//  - directed + seeded-random stimulus
//  - scoreboard: every received byte is compared with what was sent
//  - framing-error test (stop bit forced low)
//  - simple functional-coverage counters
// Works with:  iverilog -g2012   |  ModelSim/QuestaSim  |  Vivado xsim
// ============================================================
`timescale 1ns/1ps

module tb_uart;
    localparam integer CLK_FREQ = 7372800;
    localparam integer BAUD     = 115200;
    localparam integer BIT_CLKS = (CLK_FREQ / (BAUD * 16)) * 16;  // clocks per serial bit
    localparam integer N_RANDOM = 50;

    // ---------------- DUT signals ----------------
    reg        clk = 1'b0;
    reg        rst_n = 1'b0;
    reg        tx_start = 1'b0;
    reg  [7:0] tx_data = 8'd0;
    wire       tx_busy;
    wire       tx_serial;
    wire [7:0] rx_data;
    wire       rx_valid;
    wire       frame_err;

    // loopback, with an override so we can inject a bad frame
    reg  force_en  = 1'b0;
    reg  force_val = 1'b1;
    wire rx_serial = force_en ? force_val : tx_serial;

    uart_top #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD)) dut (
        .clk(clk), .rst_n(rst_n),
        .tx_start(tx_start), .tx_data(tx_data), .tx_busy(tx_busy), .tx_serial(tx_serial),
        .rx_serial(rx_serial), .rx_data(rx_data), .rx_valid(rx_valid), .frame_err(frame_err)
    );

    // clock (period value is only for waveform display; design is clock-count based)
    always #67.817 clk = ~clk;

    // ---------------- scoreboard ----------------
    reg [7:0] exp_mem [0:1023];
    integer   wr_ptr    = 0;     // bytes sent
    integer   rd_ptr    = 0;     // bytes received & checked
    integer   pass_cnt  = 0;
    integer   errors    = 0;

    reg       expect_bad = 1'b0;
    reg [7:0] bad_data   = 8'd0;
    integer   bad_seen   = 0;

    // coverage counters
    reg [7:0] seen0 = 8'd0;      // bit i seen as 0 in a received byte
    reg [7:0] seen1 = 8'd0;      // bit i seen as 1 in a received byte
    integer   cov_all0 = 0, cov_all1 = 0, cov_55 = 0, cov_AA = 0, cov_frame_err = 0;

    always @(posedge clk) begin
        if (rx_valid) begin
            if (expect_bad) begin
                if (rx_data === bad_data && frame_err === 1'b1) begin
                    bad_seen      = bad_seen + 1;
                    cov_frame_err = cov_frame_err + 1;
                end else begin
                    errors = errors + 1;
                    $display("[%0t] ERROR: bad-frame test got data=%h frame_err=%b", $time, rx_data, frame_err);
                end
            end else if (rd_ptr >= wr_ptr) begin
                errors = errors + 1;
                $display("[%0t] ERROR: unexpected byte %h received", $time, rx_data);
            end else begin
                if (rx_data !== exp_mem[rd_ptr] || frame_err !== 1'b0) begin
                    errors = errors + 1;
                    $display("[%0t] ERROR: expected %h got %h (frame_err=%b)", $time, exp_mem[rd_ptr], rx_data, frame_err);
                end else begin
                    pass_cnt = pass_cnt + 1;
                    seen1 = seen1 | rx_data;
                    seen0 = seen0 | ~rx_data;
                    if (rx_data == 8'h00) cov_all0 = cov_all0 + 1;
                    if (rx_data == 8'hFF) cov_all1 = cov_all1 + 1;
                    if (rx_data == 8'h55) cov_55   = cov_55 + 1;
                    if (rx_data == 8'hAA) cov_AA   = cov_AA + 1;
                end
                rd_ptr = rd_ptr + 1;
            end
        end
    end

    // ---------------- tasks ----------------
    task send_byte(input [7:0] d);
        begin
            @(posedge clk);
            while (tx_busy) @(posedge clk);
            exp_mem[wr_ptr] = d;
            wr_ptr = wr_ptr + 1;
            tx_data  <= d;
            tx_start <= 1'b1;
            @(posedge clk);
            tx_start <= 1'b0;
            @(posedge clk);
            while (tx_busy) @(posedge clk);
        end
    endtask

    // drive a frame by hand on rx_serial with the STOP bit forced low
    task send_bad_frame(input [7:0] d);
        integer k;
        begin
            expect_bad = 1'b1;
            bad_data   = d;
            force_en  <= 1'b1;
            force_val <= 1'b1;
            repeat (BIT_CLKS) @(posedge clk);          // idle
            force_val <= 1'b0;
            repeat (BIT_CLKS) @(posedge clk);          // start bit
            for (k = 0; k < 8; k = k + 1) begin        // data, LSB first
                force_val <= d[k];
                repeat (BIT_CLKS) @(posedge clk);
            end
            force_val <= 1'b0;
            repeat (BIT_CLKS) @(posedge clk);          // BAD stop bit (low)
            force_val <= 1'b1;
            repeat (3 * BIT_CLKS) @(posedge clk);      // back to idle
            force_en  <= 1'b0;
            expect_bad = 1'b0;
        end
    endtask

    // ---------------- main test ----------------
    integer i;
    integer seed = 32'd12345;
    reg [7:0] rnd;

    initial begin
        $dumpfile("uart.vcd");
        $dumpvars(0, tb_uart);

        repeat (5) @(posedge clk);
        rst_n = 1'b1;
        repeat (5) @(posedge clk);

        $display("---- directed tests ----");
        send_byte(8'h00);
        send_byte(8'hFF);
        send_byte(8'h55);
        send_byte(8'hAA);
        send_byte(8'hA5);
        send_byte(8'h01);
        send_byte(8'h80);

        $display("---- framing-error test ----");
        send_bad_frame(8'h3C);
        send_byte(8'h12);                // receiver must recover
        send_byte(8'h34);

        $display("---- %0d random bytes ----", N_RANDOM);
        for (i = 0; i < N_RANDOM; i = i + 1) begin
            rnd = $random(seed);
            send_byte(rnd);
            repeat ($random(seed) & 7) @(posedge clk);   // random idle gap 0..7 clocks
        end

        repeat (10 * BIT_CLKS) @(posedge clk);           // let the last byte finish

        $display("=====================================");
        $display(" Bytes sent             : %0d", wr_ptr);
        $display(" Bytes received OK      : %0d", pass_cnt);
        $display(" Framing errors caught  : %0d (expected 1)", bad_seen);
        $display(" Errors                 : %0d", errors);
        $display(" Coverage: bits seen 0  : %b", seen0);
        $display(" Coverage: bits seen 1  : %b", seen1);
        $display(" Coverage: 00=%0d FF=%0d 55=%0d AA=%0d frame_err=%0d",
                 cov_all0, cov_all1, cov_55, cov_AA, cov_frame_err);
        if (errors == 0 && pass_cnt == wr_ptr && rd_ptr == wr_ptr && bad_seen == 1 &&
            seen0 == 8'hFF && seen1 == 8'hFF && cov_all0 > 0 && cov_all1 > 0 && cov_55 > 0 && cov_AA > 0)
            $display(" RESULT: PASS");
        else
            $display(" RESULT: FAIL");
        $display("=====================================");
        $finish;
    end

    // watchdog
    initial begin
        #200_000_000;
        $display("RESULT: FAIL (timeout)");
        $finish;
    end
endmodule
