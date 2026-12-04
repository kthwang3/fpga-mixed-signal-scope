module waveform_renderer (

	input grant,
	output req,

    input CLOCK_50,
    input resetn,

    input captured,
    output startcapture,

    output [8:0] read_addr,
    input  [11:0] read_data,

	input [3:0] lvl, // need this to track lvl
	input [3:0] pos, // same as above

	input [3:0] vzoom,
	input [3:0] tzoom,

    output [8:0] x,
    output [7:0] y,
    output [8:0] colour,
    output plot );

    localparam S_IDLE  = 3'd0, // waiting for capture
               S_CLEAR = 3'd1, // black out screen
               S_ADDR  = 3'd2, // idle for 1 clk
               S_LATCH = 3'd3, // fill in vertical gap between levels
               S_DRAW  = 3'd4, // draw horizontal lines
               S_DONE  = 3'd5; // done drawing

	localparam [10:0] SCALE = 11'd1560;   // 119/4095 * 2^16 *(4.096/5)
	localparam [6:0] REF_PX = 7'd47; // 2V

    localparam [8:0] C_BLACK = 9'b000_000_000,
                     C_TRACE = 9'h137, // blue
                     C_GRID = 9'b010_010_010, // grey
                     C_TICK = 9'b101_101_101, // grey
                     C_LVL = 9'b111_000_000, // red
                     C_POS = 9'b111_000_000; // red

	reg [8:0] col;
    reg [7:0] row;
    reg [2:0] state;
    reg [7:0] prev_y, cur_y, hi;

	wire drawing = (state == S_CLEAR) || (state == S_DRAW); // any time pixels are being written
    assign req  = (state == S_CLEAR) || (state == S_ADDR) || (state == S_LATCH) || (state == S_DRAW); // in any state during write, req high
    assign plot = drawing && grant; // plot when allowed by grant and when drawing


    wire v_line = (row == 8'd12) || (row == 8'd36) || (row == 8'd60) || (row == 8'd84) || (row == 8'd108);
    wire v_tick = (row == 8'd24) || (row == 8'd48) || (row == 8'd72) || (row == 8'd96);
	
	wire t_line = (col == 9'd0) || (col == 9'd64) || (col == 9'd128) || (col == 9'd192) || (col == 9'd256) || (col == 9'd319);
	wire t_tick = (col == 9'd32) || (col == 9'd96) || (col == 9'd160) || (col == 9'd224) || (col == 9'd288);

	wire is_line = v_line || t_line;
	wire is_tick = (v_tick && (col <= 9'd5)) || ((t_tick && row > 8'd115));

	wire [22:0] lvl_scaled = (({1'b0, lvl} + 5'd1) * 12'd500) * SCALE;
	wire [6:0] lvl_px = lvl_scaled[22:16]; // lvl at 1x zoom

    wire signed [11:0] d_lvl = $signed({5'b0, lvl_px}) - $signed({5'b0, REF_PX}); // signed keeps value wrapped (negative)
    wire signed [11:0] d_lvl_z = d_lvl <<< vzoom; // shift as distance from 2V based on zoom (since zoom is centered at 2V)
    wire signed [11:0] lvl_row_s = 12'sd60 - d_lvl_z; // shift since vga writes up to down

    wire lvl_on = (lvl_row_s >= 0) && (lvl_row_s <= 119); // only show when on-screen
    wire lvl_mark = lvl_on && (row == lvl_row_s[7:0]) && !col[2];

    wire [8:0] pre_px = pos * 9'd32; // # of pre-trig samples
    wire pos_mark = (col == pre_px) && !row[2];

	wire [8:0] zoom_start = pre_px - (pre_px >> tzoom);

    assign read_addr = zoom_start + (col >> tzoom);

    wire [22:0] prod = read_data * SCALE;
    wire [6:0] y_off = prod[22:16];

    wire signed [11:0] d_trace = $signed({5'b0, y_off}) - $signed({5'b0, REF_PX});
    wire signed [11:0] d_trace_z = d_trace <<< vzoom; // times 2^vzoom
    wire signed [11:0] row_t = 12'sd60 - d_trace_z; // 2V sits at row 60

    wire [7:0] trace_y = (row_t < 0)   ? 8'd0 : (row_t > 119) ? 8'd119 : row_t[7:0]; // prevent wraps

    wire [7:0] lo_next = (col == 9'd0) ? trace_y : (prev_y < trace_y ? prev_y : trace_y);
    wire [7:0] hi_next = (col == 9'd0) ? trace_y : (prev_y < trace_y ? trace_y : prev_y);

	wire [8:0] bg_colour = lvl_mark ? C_LVL : pos_mark ? C_POS : is_line ? C_GRID : is_tick ? C_TICK : C_BLACK;

    assign x = col;
    assign y = row;
    assign colour = (state == S_CLEAR) ? bg_colour : C_TRACE;
    assign startcapture = (state == S_DONE);

    always @(posedge CLOCK_50) begin
        if (!resetn) begin
            state  <= S_IDLE;
            col    <= 9'd0; // column
            row    <= 8'd0; // row
            prev_y <= 8'd0; // previous y value
            cur_y  <= 8'd0; // current y value
            hi     <= 8'd0;
        end
        else begin
            case (state)
                S_IDLE: begin
                    col <= 9'd0;
                    row <= 8'd0;
                    if (captured) state <= S_CLEAR;
                end

                S_CLEAR: begin
					if (grant) begin
						if (col == 9'd319) begin
							col <= 9'd0;
							if (row == 8'd119) begin
								row   <= 8'd0;
								state <= S_ADDR;
							end
							else row <= row + 1'b1;
						end
						else col <= col + 1'b1;
					end
                end

                S_ADDR: state <= S_LATCH;   // read_addr = col; read_data valid next clock

                S_LATCH: begin
                    cur_y <= trace_y;
                    row   <= lo_next;
                    hi    <= hi_next;
                    state <= S_DRAW;
                end

                S_DRAW: begin
					if (grant) begin
						if (row == hi) begin
							prev_y <= cur_y;
							if (col == 9'd319) state <= S_DONE; // after writing across entire screen
							else begin
								col   <= col + 1'b1;
								state <= S_ADDR;
							end
						end
						else row <= row + 1'b1;
					end
                end

                default: state <= S_IDLE;
            endcase
        end
    end
endmodule