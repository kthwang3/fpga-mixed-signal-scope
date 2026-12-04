module analog_view (clk, resetn, grant, xpixel, ypixel, colour, plot, req, adc_convst, adc_sck, adc_sdo, adc_sdi, lvl_up, lvl_down, pos_up, pos_down, vzoom_in, vzoom_out, tzoom_in, tzoom_out, mode, slope);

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
	input wire lvl_up;
	input wire lvl_down;
	input wire pos_up;
	input wire pos_down;
	input wire mode;
	input slope;

	// viewer
	input wire vzoom_in;
	input wire vzoom_out;
	input wire tzoom_in;
	input wire tzoom_out;
    
    wire busy, data_valid, start, captured, startcapture;

    wire [11:0] adc_data, read_data;
    wire [8:0] read_addr;

    output wire adc_convst;
    output wire adc_sck;
    output wire adc_sdi;
    input wire adc_sdo;

	wire [3:0] lvl;
	wire [3:0] pos;
	wire [3:0] vzoom;
	wire [3:0] tzoom;

    sampler SAMPLER (
        .CLOCK_50 (clk),
        .resetn (resetn),
        .busy (busy),
        .start (start)
    );

    adc_controller ADC (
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
		.clk (clk),
		.resetn (resetn),
		.sw_up (lvl_up),
		.sw_down (lvl_down),
		.value (lvl),
		.stop_crit (4'd7),
		.start_value (4'd0)
	);

	sw_decoder POS (
		.clk (clk),
		.resetn (resetn),
		.sw_up (pos_up),
		.sw_down (pos_down),
		.value (pos),
		.stop_crit (4'd9),
		.start_value (4'd0)
	);

	sw_decoder VZOOM (
		.clk (clk),
		.resetn (resetn),
		.sw_up (vzoom_in),
		.sw_down (vzoom_out),
		.value (vzoom),
		.stop_crit (4'd3),
		.start_value (4'd0)
	);

	sw_decoder TZOOM (
		.clk (clk),
		.resetn (resetn),
		.sw_up (tzoom_in),
		.sw_down (tzoom_out),
		.value (tzoom),
		.stop_crit (4'd3),
		.start_value (4'd0)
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
		.mode_clk (mode),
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
		.vzoom (vzoom),
		.tzoom (tzoom)
    );

endmodule

module sampler #(
	// samples at 50 khz
	parameter SAMPLE_PERIOD = 1000)
	(
	input CLOCK_50,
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
			
			if (sample_count == SAMPLE_PERIOD - 1) begin // essentially a counter for sampling freq
			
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
	// 1/2 period = 20ns x  25 = 0.5us (of CLOCK_50)
	parameter HALF_PERIOD = 25, 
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
    input [3:0] lvl, // lvl/10
	input [3:0] pos, // pos/10
	input mode_clk, 
	input slope, 

	// from and to waveform renderer
    input [8:0] read_addr, 
	output reg [11:0] read_data, 
	output reg captured);
	
	// trigger modes
    localparam 	M_NORMAL = 2'd1,
				M_AUTO = 2'd0;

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
	reg mode, prevmode;
    wire [11:0] level = ({1'b0, lvl} + 5'd1) * 12'd500; // lvl read from 0.5 to 4V at 0.5V intervals
    wire [9:0] pre = pos * 10'd32; // pos read from 0 to 240 at 24px intervals
    wire rising = (prev < level) && (adc_data >= level);
    wire falling = (prev >= level) && (adc_data < level);
    wire hit = slope ? rising : falling;
    wire pre_ready = (fill >= pre) && (fill != 10'd0); // pretrigger ready
    wire forced = (mode != M_NORMAL) && (auto_cnt >= AUTO_TIMEOUT); // forced only occurs in auto
    wire [8:0] wp_next = (wp == 9'd319) ? 9'd0 : wp + 1'b1;

    reg we; reg [9:0] waddr; // write enable, write address

	// mode select using ~KEY
	always @(posedge CLOCK_50) begin

		if (!resetn) begin
			mode <= 1'b0;
			prevmode <= 1'b0;
		end

		else begin
			prevmode <= mode_clk;
			if (mode_clk && !prevmode) mode <= ~mode;
		end
	end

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
						post_n <= 10'd320 - pre; // # of samples remainin to reac 320
						start_l <= 10'd320 - pre;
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

				S_HOLD: if (startcapture) begin // reset memory counts
					captured <= 1'b0; 
					fill <= 0; 
					auto_cnt <= 0;
					state <= S_ARMED;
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

module sw_decoder (

	input clk,
	input resetn,

	input sw_up,
	input sw_down,
	
	input [3:0] stop_crit,
	input [3:0] start_value,
	
	output reg [3:0] value );

	reg [1:0] u_s, d_s;
	reg u_p, d_p; // previous state

	always @(posedge clk) begin

		if (!resetn) begin

			value <= start_value; 
			u_s <= 2'b00;
			d_s <= 2'b00;
			u_p <= 0;
			d_p <= 0;
		
		end

		else begin

			u_s <= {u_s[0], sw_up};
			d_s <= {d_s[0], sw_down};
			u_p <= u_s[1];
			d_p <= d_s[1];

			if (u_s[1] && !u_p && value < stop_crit) value <= value + 1'b1;
			else if (d_s[1] && !d_p && value != 0) value <= value - 1'b1;

		end
	end
endmodule