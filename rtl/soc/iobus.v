
module iobus
(
	input             clk,
	input             reset,
	input      [27:0] clock_rate,

	input             cpu_read_do,
	input      [15:0] cpu_read_address,
	input      [2:0]  cpu_read_length,
	output reg [31:0] cpu_read_data,
	output reg        cpu_read_done,
	input             cpu_write_do,
	input      [15:0] cpu_write_address,
	input      [2:0]  cpu_write_length,
	input      [31:0] cpu_write_data,
	output reg        cpu_write_done,

	output reg [15:0] bus_address,
	output reg        bus_write,
	output reg        bus_read,
	input             bus_io32,
	output reg  [2:0] bus_datasize,
	output reg [31:0] bus_writedata,
	input      [31:0] bus_readdata,
	input             bus_wait
);

localparam S_IDLE      = 0;
localparam S_WRITE     = 1;
localparam S_WRITE_W   = 2;
localparam S_WRITE_CHK = 3;
localparam S_READ      = 4;
localparam S_READ_W    = 5;
localparam S_READ_CHK  = 6;

// Pace OPL accesses like an 8 MHz ISA bus: 12 BCLKs (1.5 us),
// including command recovery. The normal byte cycle already takes 3 clocks.
// clk_sys is dynamically reconfigured; use the rates from ao486.sv.
reg [7:0] opl_extra_clks;
always @* begin
	case(clock_rate)
		28'd15000000:  opl_extra_clks = 8'd23  - 8'd3;
		28'd30000000:  opl_extra_clks = 8'd45  - 8'd3;
		28'd56250000:  opl_extra_clks = 8'd85  - 8'd3;
		28'd90000000:  opl_extra_clks = 8'd135 - 8'd3;
		28'd100000000: opl_extra_clks = 8'd150 - 8'd3;
		default:       opl_extra_clks = 8'd150 - 8'd3;
	endcase
end

// All FM aliases in sound.v, including the shared CMS ports.
wire opl_port = (bus_address[15:2] == (16'h0388 >> 2)) ||
                (bus_address[15:2] == (16'h0220 >> 2)) ||
                (bus_address[15:1] == (16'h0228 >> 1));
reg [7:0] opl_wait;

always @(posedge clk) begin
	reg [2:0] state;
	reg [1:0] cnt;

	cpu_read_done <= 0;
	cpu_write_done <= 0;
	bus_read <= 0;
	bus_write <= 0;

	case(state)
		S_IDLE:
			begin
				bus_address   <= cpu_write_do ? cpu_write_address : cpu_read_address;
				bus_datasize  <= cpu_write_do ? cpu_write_length  : cpu_read_length;
				bus_writedata <= cpu_write_data;
				cnt <= 0;

				if(cpu_read_do)  state <= S_READ;
				if(cpu_write_do) state <= S_WRITE;
			end

		S_WRITE:
			begin
				bus_write <= 1;
				opl_wait <= opl_port ? opl_extra_clks : 8'd0;
				state <= S_WRITE_W;
			end
			
		S_WRITE_W:
			begin
				if(opl_wait != 0) opl_wait <= opl_wait - 1'b1;
				else state <= S_WRITE_CHK;
			end
		
		S_WRITE_CHK:
			if(~bus_wait) begin
				bus_address   <= bus_address + 1'd1;
				bus_writedata <= bus_writedata >> 8;
				bus_datasize  <= bus_datasize - 1'd1;
				state <= S_WRITE;
				if(bus_datasize == 1 || bus_io32) begin
					cpu_write_done <= 1;
					state <= S_IDLE;
				end
			end

		S_READ:
			begin
				bus_read <= 1;
				opl_wait <= opl_port ? opl_extra_clks : 8'd0;
				state <= S_READ_W;
			end

		S_READ_W:
			if(opl_wait != 0) opl_wait <= opl_wait - 1'b1;
			else state <= S_READ_CHK;

		S_READ_CHK:
			if(~bus_wait) begin
				bus_address <= bus_address + 1'd1;
				cnt <= cnt + 1'd1;
				bus_datasize <= bus_datasize - 1'd1;
				cpu_read_data[{cnt, 3'b000} +:8] <= bus_readdata[7:0];
				state <= S_READ;

				if(bus_io32) cpu_read_data <= bus_readdata;

				if(bus_datasize == 1 || bus_io32) begin
					cpu_read_done <= 1;
					state <= S_IDLE;
				end
			end
	endcase
	
	if(reset) begin
		state <= S_IDLE;
		opl_wait <= 0;
	end
end

endmodule
