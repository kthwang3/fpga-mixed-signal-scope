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