// ============================================================
// UART transmitter / receiver (8N1) with 16x oversampling
// File contains 4 modules: baud_gen, uart_tx, uart_rx, uart_top
// Plain Verilog-2001 so it works in Icarus, ModelSim/QuestaSim, Vivado
// ============================================================

// ---------- Baud-rate generator: one 'tick' pulse every DIV clocks (16x baud) ----------
module baud_gen #(
    parameter integer CLK_FREQ   = 7372800,
    parameter integer BAUD       = 115200,
    parameter integer OVERSAMPLE = 16
) (
    input  wire clk,
    input  wire rst_n,
    output reg  tick
);
    localparam integer DIV = CLK_FREQ / (BAUD * OVERSAMPLE);
    reg [15:0] cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt  <= 16'd0;
            tick <= 1'b0;
        end else if (cnt == DIV - 1) begin
            cnt  <= 16'd0;
            tick <= 1'b1;
        end else begin
            cnt  <= cnt + 16'd1;
            tick <= 1'b0;
        end
    end
endmodule

// ---------- Transmitter: FSM  IDLE -> SYNC -> START -> DATA -> STOP ----------
module uart_tx (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       tick,       // 16x baud tick
    input  wire       tx_start,   // 1-clock pulse (only accepted when tx_busy = 0)
    input  wire [7:0] tx_data,
    output reg        tx,         // serial line, idles high
    output reg        tx_busy
);
    localparam [2:0] IDLE = 3'd0, SYNC = 3'd1, START = 3'd2, DATA = 3'd3, STOP = 3'd4;

    reg [2:0] state;
    reg [3:0] os_cnt;   // counts 16 ticks per bit
    reg [2:0] bit_idx;  // which data bit is on the line
    reg [7:0] shreg;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state   <= IDLE;
            tx      <= 1'b1;
            tx_busy <= 1'b0;
            os_cnt  <= 4'd0;
            bit_idx <= 3'd0;
            shreg   <= 8'd0;
        end else begin
            case (state)
                IDLE: begin
                    tx <= 1'b1;
                    if (tx_start) begin
                        shreg   <= tx_data;
                        tx_busy <= 1'b1;
                        state   <= SYNC;
                    end
                end
                // wait for the next tick so every bit is exactly 16 ticks long
                SYNC: if (tick) begin
                    tx     <= 1'b0;          // start bit
                    os_cnt <= 4'd0;
                    state  <= START;
                end
                START: if (tick) begin
                    if (os_cnt == 4'd15) begin
                        os_cnt  <= 4'd0;
                        tx      <= shreg[0]; // data bit 0 (LSB first)
                        shreg   <= {1'b0, shreg[7:1]};
                        bit_idx <= 3'd0;
                        state   <= DATA;
                    end else
                        os_cnt <= os_cnt + 4'd1;
                end
                DATA: if (tick) begin
                    if (os_cnt == 4'd15) begin
                        os_cnt <= 4'd0;
                        if (bit_idx == 3'd7) begin
                            tx    <= 1'b1;   // stop bit
                            state <= STOP;
                        end else begin
                            tx      <= shreg[0];
                            shreg   <= {1'b0, shreg[7:1]};
                            bit_idx <= bit_idx + 3'd1;
                        end
                    end else
                        os_cnt <= os_cnt + 4'd1;
                end
                STOP: if (tick) begin
                    if (os_cnt == 4'd15) begin
                        os_cnt  <= 4'd0;
                        tx_busy <= 1'b0;
                        state   <= IDLE;
                    end else
                        os_cnt <= os_cnt + 4'd1;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule

// ---------- Receiver: 2-FF synchroniser + FSM, samples in the middle of each bit ----------
module uart_rx (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       tick,
    input  wire       rx,
    output reg  [7:0] rx_data,
    output reg        rx_valid,    // 1-clock pulse when a byte is received
    output reg        frame_err    // 1 if the stop bit was not high (valid with rx_valid)
);
    localparam [2:0] IDLE = 3'd0, START = 3'd1, DATA = 3'd2, STOP = 3'd3, WAIT_HIGH = 3'd4;

    reg [2:0] state;
    reg [3:0] os_cnt;
    reg [2:0] bit_idx;
    reg [7:0] shreg;
    reg       rx_s1, rx_s2;        // synchroniser (avoids metastability)

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_s1 <= 1'b1;
            rx_s2 <= 1'b1;
        end else begin
            rx_s1 <= rx;
            rx_s2 <= rx_s1;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= IDLE;
            os_cnt    <= 4'd0;
            bit_idx   <= 3'd0;
            shreg     <= 8'd0;
            rx_data   <= 8'd0;
            rx_valid  <= 1'b0;
            frame_err <= 1'b0;
        end else begin
            rx_valid <= 1'b0;      // default: pulse lasts one clock
            case (state)
                IDLE: if (rx_s2 == 1'b0) begin   // falling edge = start bit
                    os_cnt <= 4'd0;
                    state  <= START;
                end
                START: if (tick) begin
                    if (os_cnt == 4'd7) begin    // middle of start bit
                        if (rx_s2 == 1'b0) begin
                            os_cnt  <= 4'd0;
                            bit_idx <= 3'd0;
                            state   <= DATA;
                        end else
                            state <= IDLE;       // glitch, not a real start bit
                    end else
                        os_cnt <= os_cnt + 4'd1;
                end
                DATA: if (tick) begin
                    if (os_cnt == 4'd15) begin   // middle of data bit
                        os_cnt <= 4'd0;
                        shreg  <= {rx_s2, shreg[7:1]};   // LSB arrives first
                        if (bit_idx == 3'd7)
                            state <= STOP;
                        else
                            bit_idx <= bit_idx + 3'd1;
                    end else
                        os_cnt <= os_cnt + 4'd1;
                end
                STOP: if (tick) begin
                    if (os_cnt == 4'd15) begin   // middle of stop bit
                        os_cnt    <= 4'd0;
                        rx_data   <= shreg;
                        rx_valid  <= 1'b1;
                        frame_err <= (rx_s2 != 1'b1);
                        state     <= (rx_s2 == 1'b1) ? IDLE : WAIT_HIGH;
                    end else
                        os_cnt <= os_cnt + 4'd1;
                end
                WAIT_HIGH: if (rx_s2 == 1'b1) state <= IDLE;  // after framing error, wait for line idle
                default: state <= IDLE;
            endcase
        end
    end
endmodule

// ---------- Top level ----------
module uart_top #(
    parameter integer CLK_FREQ = 7372800,
    parameter integer BAUD     = 115200
) (
    input  wire       clk,
    input  wire       rst_n,
    // transmit side
    input  wire       tx_start,
    input  wire [7:0] tx_data,
    output wire       tx_busy,
    output wire       tx_serial,
    // receive side
    input  wire       rx_serial,
    output wire [7:0] rx_data,
    output wire       rx_valid,
    output wire       frame_err
);
    wire tick;

    baud_gen #(.CLK_FREQ(CLK_FREQ), .BAUD(BAUD), .OVERSAMPLE(16)) u_baud (
        .clk(clk), .rst_n(rst_n), .tick(tick)
    );

    uart_tx u_tx (
        .clk(clk), .rst_n(rst_n), .tick(tick),
        .tx_start(tx_start), .tx_data(tx_data),
        .tx(tx_serial), .tx_busy(tx_busy)
    );

    uart_rx u_rx (
        .clk(clk), .rst_n(rst_n), .tick(tick), .rx(rx_serial),
        .rx_data(rx_data), .rx_valid(rx_valid), .frame_err(frame_err)
    );
endmodule
