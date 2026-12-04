// remembers which decoded byte started at which column of the current capture,
// so digital_view can draw each letter right above its own bits

module label_buf(clk, resetn, clear, recording, col, rx_start, rx_busy, rx_valid, rx_byte,
                 x, offset, hit, char, gx, settled);
    input clk, resetn;
    input clear; // gpio_capture trigger: a new capture starts at column 0, forget old labels
    input recording; // gpio_capture is between the trigger and full
    input [8:0] col; // column gpio_capture is recording right now
    input rx_start; // uart_rx: a start bit just began
    input rx_busy; // uart_rx: a byte is being received
    input rx_valid; // uart_rx: byte finished, rx_byte is good
    input [7:0] rx_byte;
    input [8:0] x; // pixel column digital_view is drawing
    input [6:0] offset; // columns from a byte's start bit to where its letter is drawn
    output reg hit; // x is inside some letter
    output reg [7:0] char; // that letter
    output reg [2:0] gx; // column inside the 8-pixel-wide letter
    output settled; // no byte from this capture is still being received

    parameter MAX = 16; // letters per capture (zoom 4x shows about 16)

    reg [8:0] lcol [0:MAX-1];
    reg [7:0] lchr [0:MAX-1];
    reg [4:0] count;
    reg pend; // a byte started inside the capture and hasn't finished yet
    reg [8:0] pend_col;
    integer i;

    assign settled = !pend;

    // a byte's column is where its start bit was; it is stored once the whole byte is decoded
    always @(posedge clk)
        if (!resetn) begin
            count <= 0;
            pend <= 0;
            pend_col <= 0;
        end
        else begin
            if (clear) count <= 0;
            if (rx_start && (recording || clear)) begin
                pend <= 1'b1;
                pend_col <= clear ? 9'd0 : col;
            end
            else if (rx_valid) begin
                if (pend && count < MAX) begin
                    lcol[count] <= pend_col;
                    lchr[count] <= rx_byte;
                    count <= count + 1'b1;
                end
                pend <= 1'b0;
            end
            else if (!rx_busy) pend <= 1'b0; // false start or bad stop bit: nothing to store
        end

    // which stored letter (if any) covers pixel column x
    reg [9:0] gx0;
    always @(*) begin
        hit = 1'b0;
        char = 8'h20;
        gx = 3'd0;
        for (i = 0; i < MAX; i = i + 1) begin
            gx0 = lcol[i] + offset;
            if (i < count && x >= gx0 && x < gx0 + 10'd8) begin
                hit = 1'b1;
                char = lchr[i];
                gx = x - gx0;
            end
        end
    end
endmodule
