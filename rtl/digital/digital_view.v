module digital_view (clk, resetn, grant, sample, ready, x, y, font_bits, colour, plot, req, rd_addr, start_capture, text_idx, text_row,
                     font_char, log_char, lbl_hit, lbl_char, lbl_gx, zoom);

    input wire clk;
    input wire resetn;
    input wire grant;
    input wire sample;    // stored 0/1 for column rd_addr, from gpio_capture (1 clock late)
    input wire ready;    // gpio_capture is full: a complete recording is ready to draw. we can only start when we have everything
    output reg [8:0] x;
    output reg [7:0] y;
    output wire [8:0] colour;
    output wire plot;
    output wire req;
    output wire [8:0] rd_addr;      // which column's sample to read from gpio_capture
    output wire start_capture;      // pulse: tell gpio_capture to record again

    output [5:0] text_idx;   // which byte_log slot (x/8)
    output [2:0] text_row;   // which row of the character
    output [6:0] font_char;  // which character to look up in font_rom
    input  [7:0] font_bits;  // 8 pixels of that row, from font_rom
    input  [7:0] log_char;   // byte_log slot text_idx
    input  lbl_hit;          // label_buf: a letter label covers this column
    input  [7:0] lbl_char;   // that letter
    input  [2:0] lbl_gx;     // column inside that letter
    input  [1:0] zoom;       // 0, 1, 2 = 1x, 2x, 4x, for the time/div text

    // screen layout of the digital half (rows 120-239)
    parameter HDR_TOP = 121; // header: "CH0" on the left, time per grid division on the right
    parameter LBL_TOP = 130; // letter labels, each above its own bits
    parameter HI_TOP  = 141; // "HI" just above the logic-1 row
    parameter LO_TOP  = 201; // "LO" just above the logic-0 row
    parameter LOG_TOP = 226; // byte log: last 40 bytes received
    parameter GRID_TOP = 140, GRID_BOT = 220;

    // colours (RRRGGGBBB)
    parameter C_BG    = 9'b000_000_000; // black background, same as the analog half
    parameter C_GRID  = 9'b001_001_011; // dim grid dots
    parameter C_EDGE  = 9'b010_010_100; // line between the analog and digital halves
    parameter C_TRACE = 9'b111_111_000; // yellow trace
    parameter C_LABEL = 9'b111_111_111; // white letters above the bits
    parameter C_LOG   = 9'b011_111_011; // light green byte log
    parameter C_AXIS  = 9'b101_101_110; // light grey: header and HI/LO

    // text regions (each 8 rows tall, never on the same rows, so one font_rom lookup per pixel is enough)
    wire on_hdr = (y >= HDR_TOP) && (y < HDR_TOP + 8);
    wire on_lbl = (y >= LBL_TOP) && (y < LBL_TOP + 8);
    wire on_hi  = (y >= HI_TOP)  && (y < HI_TOP + 8)  && (x < 16);
    wire on_lo  = (y >= LO_TOP)  && (y < LO_TOP + 8)  && (x < 16);
    wire on_log = (y >= LOG_TOP) && (y < LOG_TOP + 8);

    wire [7:0] top = on_hdr ? HDR_TOP : on_lbl ? LBL_TOP : on_hi ? HI_TOP : on_lo ? LO_TOP : LOG_TOP;
    wire [7:0] ty = y - top;
    assign text_idx = x[8:3];
    assign text_row = ty[2:0];

    // header text, 40 slots across: "CH0" left, time/div right-aligned in the last 10 slots
    // (one division = 32 columns x 13 us = 416 us at 1x, doubled per zoom step)
    wire [79:0] scale = (zoom == 2'd0) ? " 416us/div" :
                        (zoom == 2'd1) ? " 832us/div" :
                                         "1.66ms/div";
    wire [5:0] slot = x[8:3];
    wire [3:0] k = slot - 6'd30; // position inside the scale text
    wire [7:0] hdr_char =   (slot == 0) ? "D" : 
                            (slot == 1) ? "I" : 
                            (slot == 2) ? "G" :
                            (slot == 3) ? "I" :
                            (slot == 4) ? "T" :
                            (slot == 5) ? "A" :
                            (slot == 6) ? "L" :
                            (slot >= 30) ? scale[8*(9 - k) +: 8] : " ";

    wire [7:0] hilo_char = on_hi ? (x[3] ? "I" : "H") : (x[3] ? "O" : "L");

    assign font_char = on_hdr ? hdr_char[6:0] :
                       on_lbl ? lbl_char[6:0] :
                       (on_hi || on_lo) ? hilo_char[6:0] :
                       log_char[6:0];
    wire [2:0] gx = on_lbl ? lbl_gx : x[2:0]; // column inside the letter
    wire text_pixel = font_bits[7 - gx];

    // grid: dotted vertical lines every 32 columns (10 divisions), dotted horizontal lines top/middle/bottom
    wire on_grid = (y >= GRID_TOP) && (y <= GRID_BOT) &&
                   (((x[4:0] == 0) && (y[1:0] == 0)) ||
                    (((y == GRID_TOP) || (y == (GRID_TOP + GRID_BOT) / 2) || (y == GRID_BOT)) && (x[1:0] == 0)));
    wire on_sep = (y == 120);

    parameter DELAY = 1666666;   // 50 MHz / 30 ≈ 1.67M clks → redraw ~30 times/sec (board). DESim overrides to 1000, ModelSim to 5.
    reg [20:0] delay_cnt;

    wire[3:0] y_Q; //present state
    wire [3:0] Y; // next state

    wire delay_done = (delay_cnt == DELAY);

    // after reset, draw one frame right away with no trace, so KEY0 wipes the old picture
    // (labels and byte_log are already empty after reset, so that frame is just the grid)
    reg fresh;
    always @(posedge clk)
        if (!resetn) fresh <= 1'b1;
        else if (y_Q[3]) fresh <= 1'b0;
    wire go = ready || fresh;
    wire last_pixel = (x == 319) && (y == 239);

    // each state: (enter from previous state) || (stay because not finished)
    // WAIT leaves only when the delay is over AND a full recording is ready
    assign Y[0] = ~resetn || y_Q[3] || (y_Q[0] && !(delay_done && go));        //wait, delay counter counts up
    assign Y[1] = resetn && ((y_Q[0] && delay_done && go) || (y_Q[1] && !grant)); //req, wait for grant
    assign Y[2] = resetn && ((y_Q[1] && grant) || (y_Q[2] && !(last_pixel && grant))); //sweep, run x/y counters
    assign Y[3] = resetn && y_Q[2] && last_pixel && grant;                            //done, 1 clock

    assign req = y_Q[1] | y_Q[2];
    assign start_capture = y_Q[3];  // DONE (1 clock): frame drawn, record a fresh one

    //reading samples from gpio_capture
    // The RAM answers 1 clock late, so we ask for the column x will be
    // on next clock. Then when x gets there, its sample has just arrived.
    wire advance = y_Q[2] && grant; // x moves this clock, used to be x <= x + 1
    assign rd_addr = !advance ? x : ((x == 319) ? 9'd0 : x + 9'd1);

    //what to draw at (x, y)
    parameter HIGH = 150;   // row for logic 1
    parameter LOW  = 210;   // row for logic 0

    wire s = sample; // the recorded 0/1 for column x
    reg  s_last; // the sample of the column we just drew
    always @(posedge clk)
        if (advance) s_last <= s;
    wire s_prev = (x == 0) ? s : s_last;   // column 0 has no column before it: no edge

    wire on_level = (y == (s ? HIGH : LOW));               // horizontal part of the trace
    wire on_edge  = (s != s_prev) && (y >= HIGH) && (y <= LOW); // vertical line where it switches
    wire on_trace = (on_level || on_edge) && !fresh; // nothing recorded yet after reset

    // front to back: text, trace, grid, separator, background (every pixel is drawn, so this also erases the last frame)
    assign colour = (on_lbl && lbl_hit && text_pixel) ? C_LABEL :
                    (on_log && text_pixel)            ? C_LOG   :
                    (on_hdr && text_pixel)            ? C_AXIS  :
                    on_trace                          ? C_TRACE :
                    ((on_hi || on_lo) && text_pixel)  ? C_AXIS  :
                    on_grid                           ? C_GRID  :
                    on_sep                            ? C_EDGE  :
                                                        C_BG;
    assign plot = y_Q[2] && grant;

    always @(posedge clk)
        if (!resetn) x <= 0;
        else if (y_Q[2] && x == 319 && grant) x <= 0;
        else if (y_Q[2] && grant) x <= x + 1;
    always @(posedge clk)
        if (!resetn) y <= 120;
        else if (y_Q[2] && x == 319 && y == 239 && grant) y <= 120;
        else if (y_Q[2] && x == 319 && grant) y <= y + 1; 
    always @(posedge clk)
        if (!resetn) delay_cnt <= 0;
        else if (y_Q[0] && delay_cnt == DELAY) delay_cnt <= 0;
        else if (y_Q[0]) delay_cnt <= delay_cnt + 1;

    //State flip flops
    my_dff F0 (Y[0], clk, y_Q[0]);
    my_dff F1 (Y[1], clk, y_Q[1]);
    my_dff F2 (Y[2], clk, y_Q[2]);
    my_dff F3 (Y[3], clk, y_Q[3]);

endmodule

module my_dff(D, clk, Q);
    input D, clk;
    output reg Q;

    always @(posedge clk)
        Q <= D;
endmodule