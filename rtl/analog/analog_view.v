module analog_view (clk, resetn, grant, xpixel, ypixel, colour, plot, req, adc_convst, adc_sck, adc_sdo, adc_sdi, sw_up, sw_lvl, sw_pos, sw_offset, mode, slope, font_bits, font_char, text_row, key_tzoom, key_vzoom);

    input wire clk;
    input wire resetn;

    // arbiter
    input wire grant;
    output wire req;

    // vga
    output wire [8:0] xpixel;
    output wire [7:0] ypixel;
    output wire [8:0] colour;
    output wire plot;

	// trigger
	input wire sw_up;
	input wire sw_lvl;
	input wire sw_pos;
	input wire mode;
	input wire slope;

	// zoom
	input wire sw_offset;
	input wire key_tzoom;
	input wire key_vzoom;
    
    wire busy, data_valid, start, captured, startcapture;

    wire [11:0] adc_data, read_data;
    wire [8:0] read_addr;

    output wire adc_convst;
    output wire adc_sck;
    output wire adc_sdi;
    input wire adc_sdo;

	output [2:0] text_row;
	output [6:0] font_char;
	input [7:0] font_bits;

	wire [11:0] lvl, pos, offset;
	wire [2:0] tzoom, vzoom;

	wire lvl_up, lvl_down;
	wire pos_up, pos_down;
	wire off_up, off_down;
	wire tzoom_up, tzoom_down;
	wire vzoom_up, vzoom_down;

    wire [31:0] selected_sample_period =
        (tzoom == 3'd0) ? 32'd18750 :
        (tzoom == 3'd1) ? 32'd9375  :
        (tzoom == 3'd2) ? 32'd1875  :
        (tzoom == 3'd3) ? 32'd938   : 32'd188;

	assign lvl_up = sw_lvl & sw_up;
	assign lvl_down = sw_lvl & ~sw_up;

	assign pos_up = sw_pos & sw_up;
	assign pos_down = sw_pos & ~sw_up;

	assign off_up = sw_offset & sw_up;
	assign off_down = sw_offset & ~sw_up;

	assign tzoom_up = key_tzoom & sw_up;
	assign tzoom_down = key_tzoom & ~sw_up;

	assign vzoom_up = key_vzoom & sw_up;
	assign vzoom_down = key_vzoom & ~sw_up;

    sampler SAMPLER (
        .CLOCK_50 (clk),
        .resetn (resetn),
        .busy (busy),
        .start (start),
		.sample_period (selected_sample_period)
    );

    adc_controller #(.HALF_PERIOD(1)) ADC (
        .CLOCK_50 (clk),
        .resetn (resetn),
        .start (start),
        .adc_convst (adc_convst),
        .adc_sck (adc_sck),
        .adc_sdo (adc_sdo),
        .adc_sdi (adc_sdi),
        .adc_data (adc_data),
        .data_valid (data_valid),
        .busy (busy)
    );

	sw_decoder LVL (
		.CLOCK_50 (clk),
		.resetn (resetn),
		.sw_up (lvl_up),
		.sw_down (lvl_down),
		.value (lvl),
		.stop_crit (12'd4095),
		.wait_period (24'd50000)
	);

	sw_decoder POS (
		.CLOCK_50 (clk),
		.resetn (resetn),
		.sw_up (pos_up),
		.sw_down (pos_down),
		.value (pos),
		.stop_crit (12'd319),
		.wait_period (24'd150000)
	);

    sw_decoder #(.START_VALUE(12'd2048)) OFFSET (
        .CLOCK_50 (clk),
        .resetn (resetn),
        .sw_up (off_up),
        .sw_down (off_down),
        .value (offset),
        .stop_crit (12'd4095),
        .wait_period (24'd150000)
    );

	zoom_step TZOOM (
		.clk (clk),
		.resetn (resetn),
		.up (tzoom_up),
		.down (tzoom_down),
		.max (3'd4),
		.min (3'd0),
		.start (3'd2),
		.value (tzoom)
	);

	zoom_step VZOOM (
		.clk (clk),
		.resetn (resetn),
		.up (vzoom_up),
		.down (vzoom_down),
		.max (3'd4),
		.min (3'd0),
		.start (3'd0),
		.value (vzoom)
	);

    trigger_memory MEMORY (
        .CLOCK_50 (clk),
        .resetn (resetn),
        .adc_data (adc_data),
        .data_valid (data_valid),
        .read_addr (read_addr),
        .read_data (read_data),
        .captured (captured),
        .startcapture (startcapture),
		.lvl (lvl),
		.pos (pos),
		.mode (mode),
		.slope (slope)
    );

    waveform_renderer RENDERER (
        .CLOCK_50 (clk),
        .resetn (resetn),
        .captured (captured),
        .startcapture (startcapture),
        .read_addr (read_addr),
        .read_data (read_data),
        .x (xpixel),
        .y (ypixel),
        .colour (colour),
        .plot (plot),
		.grant (grant),
		.req (req),
		.lvl (lvl),
		.pos (pos),
		.offset (offset),
		.tzoom (tzoom),
		.vzoom (vzoom),
		.text_row (text_row),
		.font_char (font_char),
		.font_bits (font_bits)
    );

endmodule

module sampler (
	input CLOCK_50,
    input [31:0] sample_period,
	input resetn,
	input busy,
	
	output reg start );

	reg [31:0] sample_count;
	
	always @(posedge CLOCK_50) begin
	
		if (!resetn) begin
			sample_count <= 32'b0;
			start <= 1'b0;
		end
		
		else begin
		
			start <= 1'b0;
			
			if (sample_count >= sample_period - 1'b1) begin // essentially a counter for sampling freq
			
				if (!busy) begin
					sample_count <= 32'd0;
					start <= 1'b1;
				end
				
			end
			
			else sample_count <= sample_count + 1'b1;
			
		end
	
	end

endmodule

// LTC2308
// 500 Ksps
// 12 bit ADC
// ext CLK up to 40M

module adc_controller #(
	// HALF_PERIOD=1 gives a 25MHz clock from CLOCK_50
	parameter HALF_PERIOD = 1, 
	// conv time min 1.3us from dataseet
	parameter CONV_WAIT = 100,
	// select channel 0 of 8
	parameter [5:0] CFG = 6'b100010 )
	(
	input CLOCK_50,
	input resetn,
	input start,

	output reg adc_convst, // CONVST up -> t_conv -> t_wlconvst low durin SDO
	output reg adc_sck, // serial clock
	output reg adc_sdi, // C select
	input adc_sdo, // serial data

	output reg [11:0] adc_data, // dout 12 bits
	output reg data_valid,
	output reg busy );
	
	// FSM states
	
	localparam IDLE = 2'b00;
	localparam CONV = 2'b01;
	localparam TRANSFER = 2'b10;
	
	reg [1:0] state; // state register represented by 2 bits for 4 states
	
	reg [15:0] clk_div;
	reg [3:0] clk_count; // counts # of sck cycles
	reg [6:0] conv_cnt; // conv wait count
	reg [11:0] sr;
	
	// clock divider
	
	wire adc_clk;
	assign adc_clk = (clk_div == HALF_PERIOD - 1);
	
	always @(posedge CLOCK_50) begin
		if (!resetn)
			clk_div <= 16'd0;
		else if (adc_clk)
			clk_div <= 16'd0; // reset count when ADC clock occurs (24 count)
		else
			clk_div <= clk_div + 1'b1; // keep on adding until half period
	end
	
	// FSM
	
	always @(posedge CLOCK_50) begin
	
		// active low reset
		if (!resetn) begin
			state <= IDLE; // idle at start
			adc_convst <= 1'b0; // no convst time passed at start
			adc_sdi <= 1'b0; // no cannel select yer
			adc_sck <= 1'b0; // idles LOW on LTC2308
			adc_data <= 12'd0; // no data yet
			data_valid <= 1'b0; // data not yet validated
			busy <= 1'b0; // not busy
			clk_count <= 4'd0;
			conv_cnt <= 7'd0;
			sr <= 12'd0; // need to shift 12 bits later
		end
		
		// not reset
		else begin
		
			data_valid <= 1'b0;
			
			case (state)
						
				
				// IDLE
					
				IDLE: begin
					adc_convst <= 1'b0;
					adc_sck <= 1'b0;
					adc_sdi <= 1'b0;
					busy <= 1'b0;
					
					if (start) begin
						adc_convst <= 1'b1; // activate ADC
						conv_cnt <= 7'd0;
						clk_count <= 4'd0;
						sr <= 12'd0;
						busy <= 1'b1;
						state <= CONV; // once sampling starts, setup begins
					end
				end

				// CONV

				CONV: begin
					conv_cnt <= conv_cnt + 1'b1;
					if (conv_cnt == 7'd3) adc_convst <= 1'b0;
					if (conv_cnt == CONV_WAIT) begin
						adc_sdi <= CFG[5]; // load config before next CLK edge
						state <= TRANSFER;
					end
				end
				
				// TRANSFER
				
				TRANSFER: begin
					// genereate serial clock
					if (adc_clk) begin
						if (!adc_sck) begin
							adc_sck <= 1'b1; // create rising edge
							sr <= {sr[10:0], adc_sdo}; // load SR w/ data
						end
									
						else begin
							adc_sck <= 1'b0; // else create falling edge

							if (clk_count == 4'd11) begin
								adc_data <= sr;
								data_valid <= 1'b1;
								adc_sdi <= 1'b0;
								busy <= 1'b0;
								state <= IDLE;
							end
							
							else begin
								clk_count <= clk_count + 1'b1;
								adc_sdi <= (clk_count < 4'd5) ? CFG[4 - clk_count] : 1'b0;
							end
						end
					end
				end
			endcase
		end
	end
endmodule

module trigger_memory #(parameter AUTO_TIMEOUT = 1000) // timeout is 1000 sampler cycles (20 ms)
	(
	// from adc
    input CLOCK_50, 
	input resetn,
    input [11:0] adc_data, 
	input data_valid, 
	input startcapture,

	// from trigger control
    input [11:0] lvl,
	input [11:0] pos,
	input mode,
	input slope,

	// from and to waveform renderer
    input [8:0] read_addr, 
	output reg [11:0] read_data, 
	output reg captured);
	
	// trigger modes
    localparam 	M_AUTO   = 2'd0,
				M_NORMAL = 2'd1;

	// trigger states
    localparam 	S_ARMED = 3'd0, 
				S_POST = 3'd1, 
				S_HOLD = 3'd2;
	
    reg [11:0] memory [0:639]; // array stores up to 640 to accomodate for pre and post trigger; 6.4 ms
    reg [8:0] wp, base; // wp is location in memory where adc will write, base is copy
    reg [9:0] fill, post_cnt, post_n, start_l;
    reg [2:0] state;
    reg [11:0] prev;
    reg [15:0] auto_cnt;
    wire rising = (prev < lvl) && (adc_data >= lvl);
    wire falling = (prev >= lvl) && (adc_data < lvl);
    wire hit = slope ? rising : falling;
    wire pre_ready = (fill >= pos) && (fill != 10'd0); // pretrigger ready
    wire forced = (mode == M_AUTO) && (auto_cnt >= AUTO_TIMEOUT); // forced only occurs in auto
    wire [8:0] wp_next = (wp == 9'd319) ? 9'd0 : wp + 1'b1;

    reg we; reg [9:0] waddr; // write enable, write address

    always @(*) begin
        we = 1'b0; waddr = 10'd0; // 1 bit stores enable on/off states; 10 bits stores > 640 addresses
        if (data_valid) begin // adc value stored ok

            if (state == S_ARMED) begin // triggered
                we = 1'b1; // enable write
                waddr = (pre_ready && (hit || forced)) ? 10'd320 : {1'b0, wp}; // either auto or edge is seen + pretriggered
            end 

			else if (state == S_POST && post_cnt < post_n) begin // if it is post trigger and more samples needed
                we = 1'b1; // enable write
                waddr = 10'd320 + post_cnt;
            end

        end
    end

    always @(posedge CLOCK_50) if (we) memory[waddr] <= adc_data; // write into memory

    always @(posedge CLOCK_50) begin

        if (!resetn) begin
            state <= S_ARMED; 
			wp <= 0; 
			base <= 0; 
			fill <= 0;
            post_cnt <= 0; 
			post_n <= 0; 
			start_l <= 0;
            prev <= 0; 
			auto_cnt <= 0; 
			captured <= 0;
        end 
		else begin

			case (state)

				S_ARMED: if (data_valid) begin
					prev <= adc_data;
					if (auto_cnt != 16'hFFFF) auto_cnt <= auto_cnt + 1'b1; // no timeout
					if (pre_ready && (hit || forced)) begin // ready to be triggered
						post_cnt <= 10'd1; // # of samples captured post
						post_n <= 10'd320 - pos; // # of samples remainin to reac 320
						start_l <= 10'd320 - pos;
						base <= wp;
						state <= S_POST;
					end 
					else begin // not ready to be triggered
						wp <= wp_next;
						if (fill < 10'd320) fill <= fill + 1'b1; // continue counting # of samples in pre state
					end
				end

				S_POST: if (data_valid) begin
					if (post_cnt >= post_n) begin // enough post samples
						captured <= 1'b1; // declare sample done
						state <= S_HOLD;
					end 
					else begin
						post_cnt <= post_cnt + 1'b1; // not enough post samples
						if (post_cnt + 1'b1 >= post_n) begin
							captured <= 1'b1;
							state <= S_HOLD;
						end
					end
				end

				S_HOLD: begin
					if (startcapture) begin // re-arm
						captured <= 1'b0; 
						fill <= 0; 
						auto_cnt <= 0;
						state <= S_ARMED;
					end
				end

    		endcase
		end
    end

	// waveform renderer
    wire [9:0] logical = start_l + read_addr;
    wire [9:0] p = base + logical;
    wire [9:0] phys = (logical >= 10'd320) ? logical : (p >= 10'd320) ? p - 10'd320 : p;
    always @(posedge CLOCK_50) read_data <= memory[phys];

endmodule

module waveform_renderer (

	input grant,
	output req,

    input CLOCK_50,
    input resetn,

    input captured,
    output startcapture,

    output [8:0] read_addr,
    input  [11:0] read_data,

	input [11:0] lvl, // need this to track lvl
	input [11:0] pos, // same as above
	input [11:0] offset,
	input [2:0] tzoom,
	input [2:0] vzoom,

    output [8:0] x,
    output [7:0] y,
    output [8:0] colour,
    output plot,

	output [2:0] text_row,
	output [6:0] font_char,
	input [7:0] font_bits
	
	);

    localparam S_IDLE  = 3'd0, // waiting for capture
               S_CLEAR = 3'd1, // black out screen
               S_ADDR  = 3'd2, // idle for 1 clk
               S_LATCH = 3'd3, // fill in vertical gap between levels
               S_DRAW  = 3'd4, // draw horizontal lines
               S_DONE  = 3'd5; // done drawing

	localparam [10:0] SCALE = 11'd1573;   // 119/4095 * 2^16 *(4.096/5)
	localparam [10:0] TRIGGER_SCALE = 11'd1573;
	localparam [7:0] ZERO_ROW = 8'd108; // 0V

    localparam [8:0] C_BLACK = 9'b000_000_000,
                     C_TRACE = 9'b000_000_111, // blue
                     C_GRID = 9'b001_001_011, // dim blue
                     C_LVL = 9'b011_111_011, // reen
                     C_POS = 9'b111_111_000, // yellow
					 C_TEXT = 9'b101_101_110; // lit rey

    wire [17:0] WAVEFORM_SCALE =
        (vzoom == 3'd0) ? 18'd1573   : // 500mV/div
        (vzoom == 3'd1) ? 18'd7865   : // 100mV/div
        (vzoom == 3'd2) ? 18'd15730  : // 50mV/div
        (vzoom == 3'd3) ? 18'd78650  : // 10mV/div
                           18'd157300;  // 5mV/div

	reg [8:0] col;
    reg [7:0] row;
    reg [2:0] state;
    reg [7:0] prev_y, cur_y, hi;

	wire drawing = (state == S_CLEAR) || (state == S_DRAW); // any time pixels are being written
    assign req  = (state == S_CLEAR) || (state == S_ADDR) || (state == S_LATCH) || (state == S_DRAW); // in any state during write, req high
    assign plot = drawing && grant; // plot when allowed by grant and when drawing

    // text regions (each 8 rows tall, never on the same rows, so one font_rom lookup per pixel is enough)
    wire on_hdr = (row >= 8'd1) && (row < 8'd9);
    wire on_ftr = (row >= 8'd111) && (row < 8'd119);
    wire [7:0] text_y = on_hdr ? (row - 8'd1) : (row - 8'd111);
    assign text_row = text_y[2:0];

    // header text, 40 slots across: "CH0" left, time/div right-aligned in the last 10 slots
    wire [79:0] tlabel =
        (tzoom == 3'd0) ? "  10ms/div" :
        (tzoom == 3'd1) ? "   5ms/div" :
        (tzoom == 3'd2) ? "   1ms/div" :
        (tzoom == 3'd3) ? " 500us/div" : " 100us/div";

    wire [79:0] vlabel =
        (vzoom == 3'd0) ? " 500mV/div" :
        (vzoom == 3'd1) ? " 100mV/div" :
        (vzoom == 3'd2) ? "  50mV/div" :
        (vzoom == 3'd3) ? "  10mV/div" : "   5mV/div";

    wire [5:0] slot = x[8:3]; // slot is 8 px wide, 39 slots total
    wire [3:0] k = slot - 6'd30; // position inside the scale text

    wire [7:0] hdr_char = 	(slot == 0) ? "A" : 
							(slot == 1) ? "N" : 
							(slot == 2) ? "A" :
							(slot == 3) ? "L" :
							(slot == 4) ? "O" :
							(slot == 5) ? "G" :
							((slot >= 12) && slot < 26) ? vlabel[8*(9 - k) +: 8] : // R to L
							((slot >= 26) && slot < 40) ? tlabel[8*(9 - k) +: 8] : " "; // R to L

	// convert offset value to strin for text writeout

	wire [31:0] ascii_dec;

	bin12_to_ascii_dec ASCIIMAKER (
		.bin (offset),
		.ascii_dec (ascii_dec)
	);

    wire [7:0] footer_char =
        (slot == 6'd0)  ? "O" :
        (slot == 6'd1)  ? "F" :
        (slot == 6'd2)  ? "F" :
        (slot == 6'd3)  ? "S" :
        (slot == 6'd4)  ? "E" :
        (slot == 6'd5)  ? "T" :
        (slot == 6'd6)  ? ":" :
        (slot == 6'd7)  ? " " :
        (slot == 6'd8) ? ascii_dec[31:24] :
		(slot == 6'd9) ? "." :
        (slot == 6'd10) ? ascii_dec[23:16] :
        (slot == 6'd11) ? ascii_dec[15:8] : 
		(slot == 6'd12) ? "V" : " ";		
	
    wire [7:0] selected_char = on_ftr ? footer_char : hdr_char;
    assign font_char = selected_char[6:0];
    wire [2:0] gx = col[2:0]; // column inside the letter
    wire text_pixel = font_bits[7 - gx];

	wire text_on = (on_hdr || on_ftr) && text_pixel;

    wire v_line = (row == 8'd12) || (row == 8'd24) || (row == 8'd36) || (row == 8'd48) || (row == 8'd60) || (row == 8'd72) || (row == 8'd84) || (row == 8'd96) || (row == 8'd108);
	wire t_line = (col == 9'd0) || (col == 9'd25) || (col == 9'd50) || (col == 9'd75) || (col == 9'd100) || (col == 9'd125) || (col == 9'd150) || (col == 9'd175) || (col == 9'd200) || (col == 9'd225) || (col == 9'd250) || (col == 9'd275) || (col == 9'd300);

	wire is_line = (v_line && (col[1:0] == 2'b00)) || (t_line && (row[1:0] == 2'b00) && (row > 8'd10) && (row < 8'd109));

	wire signed [12:0] lvl_delta = $signed({1'b0, lvl}) - $signed({1'b0, offset});
    wire signed [30:0] lvl_product = lvl_delta * $signed({1'b0, WAVEFORM_SCALE}) + 31'sd32768;
    wire signed [30:0] lvl_pixel_delta = lvl_product >>> 16;
    wire signed [31:0] lvl_row_unclipped = $signed({1'b0, ZERO_ROW}) - lvl_pixel_delta;

    wire [7:0] lvl_row =
        (lvl_row_unclipped < 32'sd12)  ? 8'd12  :
        (lvl_row_unclipped > 32'sd108) ? 8'd108 :
                                         lvl_row_unclipped[7:0];

    wire lvl_mark = (row == lvl_row);

    wire pos_mark = (col == pos[8:0]) && (row > 8'd11) && (row < ZERO_ROW);

    assign read_addr = col;

    wire signed [12:0] adc_delta = $signed({1'b0, read_data}) - $signed({1'b0, offset});
    wire signed [30:0] waveform_product = adc_delta * $signed({1'b0, WAVEFORM_SCALE}) + 31'sd32768;
    wire signed [30:0] pixel_delta = waveform_product >>> 16;
    wire signed [31:0] trace_y_unclipped = $signed({1'b0, ZERO_ROW}) - pixel_delta;

    wire [7:0] trace_y = 	(trace_y_unclipped < 32'sd12)  ? 8'd12  :
        					(trace_y_unclipped > 32'sd108) ? 8'd108 :
                            trace_y_unclipped[7:0];

    wire [7:0] lo_next = (col == 9'd0) ? trace_y : (prev_y < trace_y ? prev_y : trace_y);
    wire [7:0] hi_next = (col == 9'd0) ? trace_y : (prev_y < trace_y ? trace_y : prev_y);

    wire offset_mark = (row == ZERO_ROW) && (col[0] == 1'b0);

	wire [8:0] bg_colour = 	lvl_mark ? C_LVL : 
							pos_mark ? C_POS : 
							(offset_mark || is_line) ? C_GRID : 
							text_on ? C_TEXT :
							C_BLACK;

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

module sw_decoder #(
	parameter START_VALUE = 12'd0
	) (

	input CLOCK_50,
	input resetn,
	
	input sw_up,
	input sw_down,

	input [23:0] wait_period,
	input [11:0] stop_crit,
	
	output reg [11:0] value
	);

	reg [23:0] count;
	reg count_clk;
	reg [1:0] u_s, d_s;

	// internal tick generator, clocked by CLOCK_50
	always @(posedge CLOCK_50) begin

		if (!resetn) begin
			count <= 24'd0;
			count_clk <= 1'b0;
		end

		else begin
			count_clk <= 1'b0;
			if (count == wait_period - 1'b1) begin
				count <= 24'd0;
				count_clk <= 1'b1;
			end
			else count <= count + 1'b1;
		end
	end

	// step once per tick for as long as a switch is held
	always @(posedge CLOCK_50) begin

		if (!resetn) begin
			value <= START_VALUE;
			u_s <= 2'b00;
			d_s <= 2'b00;
		end

		else begin
			u_s <= {u_s[0], sw_up};
			d_s <= {d_s[0], sw_down};

			if (count_clk) begin
				if (u_s[1] && value < stop_crit) value <= value + 1'b1;
				else if (d_s[1] && value != 12'd0) value <= value - 1'b1;
			end
		end
	end

endmodule

module zoom_step (
	input clk,
	input resetn,
	input up,
	input down,
	input [2:0] max,
	input [2:0] min,
	input [2:0] start,
	output reg [2:0] value
	);

	reg [1:0] u_s, d_s;
	reg u_p, d_p;

	always @(posedge clk) begin
		if (!resetn) begin
			value <= start;
			u_s <= 2'b00; d_s <= 2'b00;
			u_p <= 1'b0;  d_p <= 1'b0;
		end
		else begin
			u_s <= {u_s[0], up};
			d_s <= {d_s[0], down};
			u_p <= u_s[1];
			d_p <= d_s[1];

			if (u_s[1] && !u_p) begin
				if (value != max) value <= value + 1'b1;
			end
			else if (d_s[1] && !d_p) begin
				if (value != min) value <= value - 1'b1;
			end
		end
	end
endmodule

module bin12_to_ascii_dec (
    input  wire [11:0] bin,
    output reg  [31:0] ascii_dec
);
    reg [3:0] thousands, hundreds, tens, ones;
    integer i;

    always @(*) begin
        thousands = 4'd0;
        hundreds  = 4'd0;
        tens      = 4'd0;
        ones      = 4'd0;

        // Double Dabble shift-and-add-3 loop across all 12 input bits
        for (i = 11; i >= 0; i = i - 1) begin
            if (thousands >= 4'd5) thousands = thousands + 4'd3;
            if (hundreds  >= 4'd5) hundreds  = hundreds  + 4'd3;
            if (tens      >= 4'd5) tens      = tens      + 4'd3;
            if (ones      >= 4'd5) ones      = ones      + 4'd3;

            thousands = {thousands[2:0], hundreds[3]};
            hundreds  = {hundreds[2:0],  tens[3]};
            tens      = {tens[2:0],      ones[3]};
            ones      = {ones[2:0],      bin[i]};
        end

        // Convert each BCD nibble (0..9) to an 8-bit ASCII character ("0".."9")
        ascii_dec = {
            8'h30 + {4'b0000, thousands},
            8'h30 + {4'b0000, hundreds},
            8'h30 + {4'b0000, tens},
            8'h30 + {4'b0000, ones}
        };
    end
endmodule