module scope_core (clk, resetn, SW, KEY, gpio_in, LEDR, HEX0, HEX1, HEX2, HEX3, HEX4, HEX5, x, y, colour, write, test_wave, adc_convst, adc_sdi, adc_sdo, adc_sck);
    parameter DV_DELAY = 1666666;   // digital_view redraw delay; desim/top.v overrides to 1000
    parameter CAP_N    = 650;       // gpio_capture: clocks per sample (13 us); desim/top.v overrides
    parameter WAVE_BIT = 15;        // which counter bit is the test square wave; desim/top.v overrides
    parameter FONT_FILE = "font8x8.hex"; // path to the font, relative to where the tool runs; wrappers override

    input  wire        clk;   // 50 MHz clock
    input  wire        resetn;
    input  wire [9:0]  SW;         // switches
    input  wire [3:0]  KEY;        // pushbuttons (active-low)
    input  wire [3:0]  gpio_in;
    output wire [6:0]  HEX0, HEX1, HEX2, HEX3, HEX4, HEX5;
    output wire [9:0]  LEDR;
    output wire [8:0]  x;
    output wire [7:0]  y;
    output wire [8:0]  colour;
    output wire        write;
    output wire        test_wave;  // built-in square wave, sent out a GPIO pin by scope_top

    output wire adc_convst, adc_sdi, adc_sck;
    input wire adc_sdo;

    // zoom (time/div): each KEY[3] press steps 1x -> 2x -> 4x -> 1x, shown on HEX0
    // KEY is active-low, so a press is 1 -> 0; synchronize it first like any outside signal
    reg k3_a, k3_b, k3_c;
    always @(posedge clk) begin
        k3_a <= KEY[3];
        k3_b <= k3_a;
        k3_c <= k3_b;
    end
    wire k3_press = k3_c & ~k3_b;

    reg [1:0] zoom;
    always @(posedge clk)
        if (!resetn) zoom <= 2'd0;
        else if (k3_press) zoom <= (zoom == 2'd2) ? 2'd0 : zoom + 2'd1;

    assign HEX0 = (zoom == 2'd0) ? 7'b1111001 :   // 1
                  (zoom == 2'd1) ? 7'b0100100 :   // 2
                                   7'b0011001;    // 4
    assign HEX1 = 7'b1111111;
    assign HEX2 = 7'b1111111;
    assign HEX3 = 7'b1111111;
    assign HEX4 = 7'b1111111;
    assign HEX5 = 7'b1111111;

    // test signal: square wave from a free-running counter
    // board: bit 15 flips every 2^15 clocks = 0.66 ms -> period 1.3 ms, ~3 periods on screen
    reg [15:0] wave_cnt;
    always @(posedge clk)
        if (!resetn) wave_cnt <= 0;
        else wave_cnt <= wave_cnt + 1;
    assign test_wave = wave_cnt[WAVE_BIT];

    wire [7:0] tx_data;
    wire tx_send, tx_busy, uart_line;

    msg_seq MSG(
        .clk (clk),
        .resetn (resetn),
        .busy (tx_busy),
        .data (tx_data),
        .send (tx_send)
    );

    uart_tx UTX(
        .clk(clk),
        .resetn (resetn),
        .data(tx_data),
        .send(tx_send),
        .tx (uart_line),
        .busy(tx_busy)
    );


    //CH0 source: the switch selects which source. SW[1]=1 = UART from FPGA, SW[0]=1 -> internal test wave, SW[0]=0 -> real GPIO pin
    // 2 to 1 mux as a ternary operator
    wire ch0 = SW[1] ? uart_line : (SW[0] ? test_wave : gpio_in[0]);

    wire [7:0] rx_byte;
    wire rx_valid_raw, rx_start, rx_busy;
    uart_rx URX (
        .clk (clk),
        .resetn (resetn),
        .rx (ch0),
        .data (rx_byte),
        .valid (rx_valid_raw),
        .start_seen (rx_start),
        .busy (rx_busy)
    );

    // the test square wave isn't UART, so don't decode it into the text
    wire uart_source = SW[1] | ~SW[0];
    wire rx_valid = rx_valid_raw & uart_source;

    wire [5:0] text_idx;
    wire [7:0] log_char, font_bits;

    // alternate wic module commands font_rom
    wire [2:0] dv_text_row, av_text_row;
    wire [6:0] dv_font_char, av_font_char;

    // the font ROM serves whichever view currently owns the screen (assigned below, after av_grant is declared)
    wire [2:0] text_row;
    wire [6:0] font_char;

    byte_log LOG (
        .clk(clk),
        .resetn(resetn),
        .in_byte(rx_byte),
        .in_valid(rx_valid),
        .rd_idx(text_idx),
        .rd_char(log_char)
    );
    font_rom #(.FONT_FILE(FONT_FILE)) FONT (
        .char(font_char),
        .row(text_row),
        .bits(font_bits)
    );

    assign LEDR[0]   = ch0;            // shows what CH0 is seeing (blinks fast = signal present)
    assign LEDR[9:1] = 9'b0;

    // digital channel 0: capture RAM + drawing
    wire [8:0] rd_addr;
    wire       rd_data;
    wire       cap_full;
    wire       cap_start;

    wire dv_req, av_req; //requests
    wire dv_grant, av_grant; //grants
    assign text_row  = av_grant ? av_text_row  : dv_text_row;
    assign font_char = av_grant ? av_font_char : dv_font_char;
    //digital view and analog has its own set of wires
    wire [8:0] dv_x, av_x;
    wire [7:0] dv_y, av_y;
    wire [8:0] dv_colour, av_colour;
    wire dv_plot, av_plot;

    wire [8:0] cap_col;
    wire       cap_rec, cap_trig;

    gpio_capture #(.N(CAP_N)) cap0 (
        .clk       (clk),
        .resetn    (resetn),
        .start     (cap_start),
        .gpio_in   (ch0),
        .zoom      (zoom),
        .idle_req  (uart_source), // UART: trigger only at the start of a message; square wave: any falling edge
        .rd_addr   (rd_addr),
        .rd_data   (rd_data),
        .full      (cap_full),
        .wr_col    (cap_col),
        .recording (cap_rec),
        .trig      (cap_trig)
    );

    // letter labels lined up with their bits. One UART byte is 10 bits = 10 x 5208 clocks,
    // which is about 80 / 40 / 20 columns at zoom 1x / 2x / 4x; the letter is centred in it
    wire [6:0] lbl_offset = (zoom == 2'd0) ? 7'd36 : (zoom == 2'd1) ? 7'd16 : 7'd6;
    wire       lbl_hit, lbl_settled;
    wire [7:0] lbl_char;
    wire [2:0] lbl_gx;

    label_buf LBL (
        .clk       (clk),
        .resetn    (resetn),
        .clear     (cap_trig),
        .recording (cap_rec),
        .col       (cap_col),
        .rx_start  (rx_start & uart_source),
        .rx_busy   (rx_busy),
        .rx_valid  (rx_valid),
        .rx_byte   (rx_byte),
        .x         (dv_x),
        .offset    (lbl_offset),
        .hit       (lbl_hit),
        .char      (lbl_char),
        .gx        (lbl_gx),
        .settled   (lbl_settled)
    );


    digital_view #(.DELAY(DV_DELAY)) d1 (
        .clk           (clk),
        .resetn        (resetn),
        .grant         (dv_grant),
        .req           (dv_req),
        .sample        (rd_data),
        .ready         (cap_full & lbl_settled), // wait for a byte still arriving at the end of the capture
        .x             (dv_x),
        .y             (dv_y),
        .colour        (dv_colour),
        .plot          (dv_plot),
        .rd_addr       (rd_addr),
        .start_capture (cap_start),
        .text_idx      (text_idx),
        .text_row      (dv_text_row),
        .font_char     (dv_font_char),
        .font_bits     (font_bits),
        .log_char      (log_char),
        .lbl_hit       (lbl_hit),
        .lbl_char      (lbl_char),
        .lbl_gx        (lbl_gx),
        .zoom          (zoom)
    );

    analog_view d2 (
        .clk (clk),
        .resetn (resetn),
        .grant (av_grant),
        .xpixel (av_x),
        .ypixel (av_y),
        .colour (av_colour),
        .plot (av_plot),
        .req (av_req),
        .adc_convst (adc_convst),
        .adc_sdo (adc_sdo),
        .adc_sck (adc_sck),
        .adc_sdi (adc_sdi),
        .sw_up (SW[9]),
        .sw_lvl (SW[8]),
        .sw_pos (SW[7]),
        .sw_offset (SW[6]),
        .slope (SW[5]),
        .mode (SW[4]),
        .key_tzoom (~KEY[2]),
        .key_vzoom (~KEY[1]),
        .text_row (av_text_row),
        .font_char (av_font_char),
        .font_bits (font_bits)
    );
    arbiter ARB (
        .clk (clk),
        .resetn (resetn),
        .r ({av_req, dv_req}), // r[1] == analog, r[0] == digital
        .g ({av_grant, dv_grant})
    );

    wire use_analog = av_grant;   // SW[9] = temporary override, see below
    assign x      = use_analog ? av_x      : dv_x;
    assign y      = use_analog ? av_y      : dv_y;
    assign colour = use_analog ? av_colour : dv_colour;
    assign write  = use_analog ? av_plot   : dv_plot;

    /*
    //TEMPORARY: UNTIL WE HAVE ARBITER DOWN = DIGITAL HALF, UP = ANALOG
    assign x      = SW[9] ? av_x      : dv_x;
    assign y      = SW[9] ? av_y      : dv_y;
    assign colour = SW[9] ? av_colour : dv_colour;
    assign write  = SW[9] ? av_plot   : dv_plot;
    */
endmodule
