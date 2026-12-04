module gpio_capture (clk, resetn, start, gpio_in, zoom, idle_req, rd_addr, rd_data, full, wr_col, recording, trig);
    //rd_addr = read addresss that digital_view asks for
    //rd_data = the answer that is stored in the RAM address

    parameter N = 650; // number of clocks betweens samples at zoom 0, ie. 650 x 20 ns per clock = 13 micro secs

    input wire clk;
    input wire resetn;
    input wire start;   // 1-clock pulse: re-arm, record a fresh 320 samples from slot 0
    input wire gpio_in;
    input wire [1:0] zoom; // 0, 1, 2 -> sample every N, 2N, 4N clocks (screen shows 1x, 2x, 4x more time)
    input wire idle_req; // 1: only trigger on a falling edge after the line was idle (high) for IDLE_MIN clocks
    parameter IDLE_MIN = 60000; // longer than one UART byte (10 bits x 5208 clocks), so only a message start qualifies
    input wire [8:0] rd_addr;
    output reg rd_data;
    output reg full; // once we have caputred all 320 samples (columns = timestamp)
    output wire [8:0] wr_col; // column being recorded right now
    output wire recording; // 1 between the trigger and full
    output wire trig; // 1 clock: the trigger fired, recording starts at column 0

    //this is because outside signal can change at any moment, causing sync1 to get stuck between 0 and 1
    reg sync1;
    reg sync2;

    reg mem [0:319];
    reg [17:0] dec_cnt;
    wire [17:0] n = N << zoom; // clocks per sample at this zoom, shift left
    wire tick = (dec_cnt == n - 1); // means take a sample now
    reg [8:0] wr_addr; //keep track of which address we are writing to
    always @(posedge clk) begin
        sync1 <= gpio_in;
        sync2 <= sync1;
    end

    reg prev; // hold prev sync2
    always @(posedge clk)
        prev <= sync2;

    wire fall = prev & ~sync2; // 1 for one clock when ch0 goes 1 -> 0

    reg armed; // 1 = waiting for trigger
    always @(posedge clk)
        if (!resetn || start) armed <= 1'b1;
        else if (trig) armed <= 1'b0;
    
    // how long the line has been high, stops counting at IDLE_MIN
    reg [16:0] high_cnt;
    always @(posedge clk)
        if (!resetn || !sync2) high_cnt <= 0;
        else if (high_cnt != IDLE_MIN) high_cnt <= high_cnt + 1;
    wire idle_ok = !idle_req || (high_cnt == IDLE_MIN);

    assign trig = armed && fall && idle_ok;
    assign recording = !armed && !full;
    assign wr_col = wr_addr;
    always @(posedge clk) rd_data <= mem[rd_addr];

    always @(posedge clk)
        if (!resetn || trig) dec_cnt <= 0;
        else if (tick) dec_cnt <= 0;
        else dec_cnt <= dec_cnt + 1;
    
    always @(posedge clk)
        if (!resetn || start) wr_addr <= 0;
        else if (tick && !full && !armed) begin // you can only write when its take a sample now, and its not full and its not armed
            mem[wr_addr] <= sync2;
            wr_addr <= wr_addr + 1;
        end
        
    always @(posedge clk)
        if (!resetn || start) full <= 0;
        else if (tick && wr_addr == 319) full <= 1; // just wrote the last slot

endmodule