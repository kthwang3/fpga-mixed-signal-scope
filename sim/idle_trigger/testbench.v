`timescale 1ns / 1ps
`default_nettype none

// Waveform demo of the idle-time trigger in gpio_capture (no pass/fail checks).
// msg_seq + uart_tx send "HELLO", then an idle gap, over and over
// (16 clocks per bit instead of 5208 so it fits on screen).
// Two copies of gpio_capture watch the same line:
//   PLAIN: idle_req = 0, any falling edge triggers, so it can start in the middle of a message
//   IDLE : idle_req = 1, a falling edge only counts after IDLE_MIN clocks of idle line,
//          so every capture starts at the "H"
// Each copy is re-armed a while after it fills up, like digital_view does after drawing.

module testbench ( );

    parameter CLOCK_PERIOD = 20;
    parameter BIT_CLKS = 16;          // UART bit time
    parameter IDLE_MIN = 200;         // longer than one byte (10 x 16 = 160 clocks)
    parameter DRAW_CLKS = 300;        // pretend drawing time before re-arming

    reg  clk, resetn;
    wire [7:0] data;
    wire send, busy, line;

    initial clk = 1'b0;
    always #(CLOCK_PERIOD/2) clk = ~clk;

    msg_seq #(.GAP_CLKS(400)) MSG (.clk(clk), .resetn(resetn), .busy(busy), .data(data), .send(send));
    uart_tx #(.CLKS_PER_BIT(BIT_CLKS)) TX (.clk(clk), .resetn(resetn), .data(data), .send(send), .tx(line), .busy(busy));

    // which letter is on the line right now (for the waveform and the log)
    reg [7:0] on_line;
    always @(posedge clk)
        if (send) on_line <= data;

    wire plain_full, plain_rec, plain_trig, idle_full, idle_rec, idle_trig;
    reg  plain_start, idle_start;

    gpio_capture #(.N(4), .IDLE_MIN(IDLE_MIN)) PLAIN (
        .clk(clk), .resetn(resetn), .start(plain_start), .gpio_in(line), .zoom(2'b00), .idle_req(1'b0),
        .rd_addr(9'd0), .rd_data(), .full(plain_full), .wr_col(), .recording(plain_rec), .trig(plain_trig));

    gpio_capture #(.N(4), .IDLE_MIN(IDLE_MIN)) IDLE (
        .clk(clk), .resetn(resetn), .start(idle_start), .gpio_in(line), .zoom(2'b00), .idle_req(1'b1),
        .rd_addr(9'd0), .rd_data(), .full(idle_full), .wr_col(), .recording(idle_rec), .trig(idle_trig));

    // re-arm each copy DRAW_CLKS after it becomes full
    integer plain_wait, idle_wait;
    always @(posedge clk)
        if (!resetn) begin
            plain_wait <= 0; plain_start <= 1'b0;
            idle_wait  <= 0; idle_start  <= 1'b0;
        end
        else begin
            plain_start <= (plain_wait == DRAW_CLKS);
            idle_start  <= (idle_wait  == DRAW_CLKS);
            plain_wait  <= plain_full ? plain_wait + 1 : 0;
            idle_wait   <= idle_full  ? idle_wait + 1  : 0;
        end

    // log where each trigger landed
    always @(posedge clk) begin
        if (plain_trig) $display("t=%0t  PLAIN triggered during '%s' (bit %0d of the byte)", $time, on_line, TX.bit_cnt);
        if (idle_trig)  $display("t=%0t  IDLE  triggered during '%s' (bit %0d of the byte)", $time, on_line, TX.bit_cnt);
    end

    initial begin
        resetn = 1'b0;
        repeat (3) @(negedge clk);
        resetn = 1'b1;
        #(400000);
        $stop;
    end

endmodule

`default_nettype wire
