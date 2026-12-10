/*
 * Copyright (c) 2014, Aleksander Osman
 * All rights reserved.
 * 
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions are met:
 * 
 * * Redistributions of source code must retain the above copyright notice, this
 *   list of conditions and the following disclaimer.
 * 
 * * Redistributions in binary form must reproduce the above copyright notice,
 *   this list of conditions and the following disclaimer in the documentation
 *   and/or other materials provided with the distribution.
 * 
 * THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
 * SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
 * CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
 * OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

module vga
(
	input               clk_sys,
	input               rst_n,

	//avalon slave vga io
	input       [3:0]   io_address,
	input               io_read,
	output reg  [7:0]   io_readdata,
	input               io_write,
	input       [7:0]   io_writedata,
	input               io_b_cs,
	input               io_c_cs,
	input               io_d_cs,

	//avalon slave vga memory
	input      [16:0]   mem_address,
	input               mem_read,
	output      [7:0]   mem_readdata,
	input               mem_write,
	input       [7:0]   mem_writedata,

	//interrupt (IRQ2)
	output              irq,

	input               clk_vga,
	input      [27:0]   clock_rate_vga,

	//vga
	output              vga_ce,
	input               vga_f60,
	output      [2:0]   vga_memmode,
	output reg          vga_blank_n,
	output reg          vga_off,
	output reg          vga_horiz_sync,
	output reg          vga_vert_sync,
	output reg  [7:0]   vga_r,
	output reg  [7:0]   vga_g,
	output reg  [7:0]   vga_b,

	output reg [17:0]   vga_pal_d,
	output reg  [7:0]   vga_pal_a,
	output reg          vga_pal_we,

	output reg [19:0]   vga_start_addr,
	output reg  [5:0]   vga_wr_seg,
	output reg  [5:0]   vga_rd_seg,
	output reg  [8:0]   vga_width,
	output reg  [8:0]   vga_stride,
	output reg [10:0]   vga_height,
	output reg  [3:0]   vga_flags,

	input               vga_lores,
	input               vga_border
);

//------------------------------------------------------------------------------ io

wire io_b_read  = io_read  & io_b_cs;
wire io_b_write = io_write & io_b_cs;
wire io_c_read  = io_read  & io_c_cs;
wire io_c_write = io_write & io_c_cs;
wire io_d_read  = io_read  & io_d_cs;
wire io_d_write = io_write & io_d_cs;

reg io_b_read_last;
always @(posedge clk_sys) if(~rst_n) io_b_read_last <= 1'b0; else if(io_b_read_last) io_b_read_last <= 1'b0; else io_b_read_last <= io_b_read;
wire io_b_read_valid = io_b_read && ~io_b_read_last;

reg io_c_read_last;
always @(posedge clk_sys) if(~rst_n) io_c_read_last <= 1'b0; else if(io_c_read_last) io_c_read_last <= 1'b0; else io_c_read_last <= io_c_read;
wire io_c_read_valid = io_c_read && ~io_c_read_last;

reg io_d_read_last;
always @(posedge clk_sys) if(~rst_n) io_d_read_last <= 1'b0; else if(io_d_read_last) io_d_read_last <= 1'b0; else io_d_read_last <= io_d_read;
wire io_d_read_valid = io_d_read && ~io_d_read_last;

reg mem_read_last;
always @(posedge clk_sys) if(~rst_n) mem_read_last <= 1'b0; else if(mem_read_last) mem_read_last <= 1'b0; else mem_read_last <= mem_read;
wire mem_read_valid = mem_read && ~mem_read_last;

//------------------------------------------------------------------------------ general io

wire general_io_write_misc = io_c_write && io_address == 4'h2;

//------------------------------------------------------------------------------ general data

reg general_vsync;
reg general_hsync;

reg general_odd_even_page;

reg [1:0] general_clock_select;

reg general_enable_ram;
reg general_io_space;

//------------------------------------------------------------------------------ general data write

always @(posedge clk_sys) if(general_io_write_misc) general_vsync <= io_writedata[7];
always @(posedge clk_sys) if(general_io_write_misc) general_hsync <= io_writedata[6];

always @(posedge clk_sys) if(general_io_write_misc) general_odd_even_page <= io_writedata[5];

always @(posedge clk_sys) if(general_io_write_misc) general_clock_select <= io_writedata[3:2];

always @(posedge clk_sys) if(general_io_write_misc) general_enable_ram <= io_writedata[1];
always @(posedge clk_sys) if(~rst_n) general_io_space <= 1'd0; else if(general_io_write_misc) general_io_space <= io_writedata[0];

//------------------------------------------------------------------------------ host_io_ignored

// Ignore 3Bx or 3Dx read/write depending on general_io_space
wire host_io_ignored = 
	(general_io_space    && (io_b_read_valid || io_b_write)) ||
	(~(general_io_space) && (io_d_read_valid || io_d_write));

//------------------------------------------------------------------------------ 6845 compatibility io

wire hercules_compatibility_io_write = io_b_write && io_address == 4'hF;

wire display_mode_control_io_write = (io_b_write || io_d_write) && ~host_io_ignored && io_address == 4'h8;

//------------------------------------------------------------------------------ 6845 compatibility data

// Hercules Compatibility
reg herc_window_enabled;   // enables setting the key
reg herc_2nd_page_enabled; // enables setting the key

wire et4k_window_enabled = herc_window_enabled & herc_2nd_page_enabled;

// Display Mode Control
reg dmc_bit_5_key;
reg dmc_bit_7_key;

//wire et4k_key = dmc_bit_5_key & dmc_bit_7_key;

// TODO: The "KEY" must be set in order to...
// - read Input Status Register Zero bits 5 and 6
// - read Feature Control Register bit 7
// - write to the Graphics Controller indices 0x08-0x0F registers
// - write CRTC indices above 0x18, except indices 0x33 and 0x35 (CRTC 0x35 is protected by CRTC 0x11 bit 7)

//------------------------------------------------------------------------------ 6845 compatibility data write

always @(posedge clk_sys) if(hercules_compatibility_io_write) herc_window_enabled   <= io_writedata[0];
always @(posedge clk_sys) if(hercules_compatibility_io_write) herc_2nd_page_enabled <= io_writedata[1];

always @(posedge clk_sys) if(display_mode_control_io_write && et4k_window_enabled) dmc_bit_5_key <= io_writedata[5];
always @(posedge clk_sys) if(display_mode_control_io_write && et4k_window_enabled) dmc_bit_7_key <= io_writedata[7];

//------------------------------------------------------------------------------ sequencer io

reg [2:0] seq_io_index;
always @(posedge clk_sys) if(~rst_n) seq_io_index <= 3'd0; else if(io_c_write && io_address == 4'h4) seq_io_index <= io_writedata[2:0];

wire seq_io_write = io_c_write && io_address == 4'h5;

//------------------------------------------------------------------------------ sequencer data

reg seq_async_reset_n;
reg seq_sync_reset_n;

reg seq_8dot_char;

reg seq_dotclock_divided;

reg seq_screen_disable; // Disables video output (blanks the screen) and turns off display data fetches, while CRTC synchronization pulses are maintained.

reg [3:0] seq_map_write_enable;

reg [2:0] seq_char_map_a; // depends on seq_access_256kb
reg [2:0] seq_char_map_b; // depends on seq_access_256kb

reg seq_access_256kb;
reg seq_access_odd_even_disabled;
reg seq_access_chain4;

// not implemented sequencer regs: 
reg seq_not_impl_shift_load_2;
reg seq_not_impl_shift_load_4;

//------------------------------------------------------------------------------ sequencer data write

always @(posedge clk_sys) if(seq_io_write && seq_io_index == 3'd0) seq_async_reset_n <= io_writedata[0];
always @(posedge clk_sys) if(seq_io_write && seq_io_index == 3'd0) seq_sync_reset_n  <= io_writedata[1];

always @(posedge clk_sys) if(seq_io_write && seq_io_index == 3'd1) seq_8dot_char        <= io_writedata[0];
always @(posedge clk_sys) if(seq_io_write && seq_io_index == 3'd1) seq_dotclock_divided <= io_writedata[3];
always @(posedge clk_sys) if(seq_io_write && seq_io_index == 3'd1) seq_screen_disable   <= io_writedata[5];

always @(posedge clk_sys) if(seq_io_write && seq_io_index == 3'd2) seq_map_write_enable <= io_writedata[3:0];

always @(posedge clk_sys) if(seq_io_write && seq_io_index == 3'd3) seq_char_map_a <= { io_writedata[4], io_writedata[1:0] };
always @(posedge clk_sys) if(seq_io_write && seq_io_index == 3'd3) seq_char_map_b <= { io_writedata[5], io_writedata[3:2] };

always @(posedge clk_sys) if(seq_io_write && seq_io_index == 3'd4) seq_access_256kb             <= io_writedata[1];
always @(posedge clk_sys) if(seq_io_write && seq_io_index == 3'd4) seq_access_odd_even_disabled <= io_writedata[2];
always @(posedge clk_sys) if(seq_io_write && seq_io_index == 3'd4) seq_access_chain4            <= io_writedata[3];

always @(posedge clk_sys) if(seq_io_write && seq_io_index == 3'd1) seq_not_impl_shift_load_2 <= io_writedata[2];
always @(posedge clk_sys) if(seq_io_write && seq_io_index == 3'd1) seq_not_impl_shift_load_4 <= io_writedata[4];

//------------------------------------------------------------------------------ sequencer data write (extended)

reg [7:0] seq_reg6, seq_reg7;
always @(posedge clk_sys) if(~rst_n) seq_reg6 <= 8'd0; else if(seq_io_write && seq_io_index == 3'd6) seq_reg6 <= io_writedata[7:0];
always @(posedge clk_sys) if(~rst_n) seq_reg7 <= 8'd0; else if(seq_io_write && seq_io_index == 3'd7) seq_reg7 <= io_writedata[7:0];

//------------------------------------------------------------------------------ sequencer data read

reg [7:0] host_io_read_seq;
always @(*) begin
	case(seq_io_index)
			0: host_io_read_seq = { 6'd0, seq_sync_reset_n, seq_async_reset_n };
			1: host_io_read_seq = { 2'd0, seq_screen_disable, seq_not_impl_shift_load_4, seq_dotclock_divided, seq_not_impl_shift_load_2, 1'b0, seq_8dot_char };
			2: host_io_read_seq = { 4'd0, seq_map_write_enable };
			3: host_io_read_seq = { 2'd0, seq_char_map_b[2], seq_char_map_a[2], seq_char_map_b[1:0], seq_char_map_a[1:0] };
			4: host_io_read_seq = { 4'd0, seq_access_chain4, seq_access_odd_even_disabled, seq_access_256kb, 1'b0 };
			6: host_io_read_seq = seq_reg6;
			7: host_io_read_seq = seq_reg7;
	default: host_io_read_seq = 0;
	endcase;
end

//------------------------------------------------------------------------------ crtc io

reg [5:0] crtc_io_index;
always @(posedge clk_sys) begin
	if(~rst_n)                                                                    crtc_io_index <= 6'd0;
	else if((io_b_write || io_d_write) && ~host_io_ignored && io_address == 4'h4) crtc_io_index <= io_writedata[5:0];
end

wire crtc_io_write = (io_b_write || io_d_write) && ~host_io_ignored && io_address == 4'd5;

// When crtc_protect is set, it prevents CRTC registers 0x0-0x7 and 0x35 from being written to, with the exception of
// - CRTC Register 0x07 bit 4
// - CRTC Register 0x35 bit 4, 7
reg crtc_protect;

//------------------------------------------------------------------------------ crtc data

reg [8:0]   crtc_horizontal_total;
reg [7:0]   crtc_horizontal_display_size;
reg [8:0]   crtc_horizontal_blanking_start;
reg [5:0]   crtc_horizontal_blanking_end;
reg [8:0]   crtc_horizontal_retrace_start;
reg [1:0]   crtc_horizontal_retrace_skew;
reg [4:0]   crtc_horizontal_retrace_end;

reg [10:0]  crtc_vertical_total;
reg [10:0]  crtc_vertical_retrace_start;
reg [3:0]   crtc_vertical_retrace_end;
reg [10:0]  crtc_vertical_display_size;
reg [10:0]  crtc_vertical_blanking_start;
reg [7:0]   crtc_vertical_blanking_end;

reg         crtc_vertical_doublescan;

reg [4:0]   crtc_row_preset;
reg [4:0]   crtc_row_max;
reg [4:0]   crtc_row_underline;

reg         crtc_cursor_off;
reg [4:0]   crtc_cursor_row_start;
reg [4:0]   crtc_cursor_row_end;
reg [1:0]   crtc_cursor_skew;

reg [19:0]  crtc_address_start;
reg [1:0]   crtc_address_byte_panning;
reg [8:0]   crtc_address_offset;
reg [19:0]  crtc_address_cursor;
reg         crtc_address_doubleword;
reg         crtc_address_byte;
reg         crtc_address_bit0;
reg         crtc_address_bit13;
reg         crtc_address_bit14;

reg         crtc_timing_enable; // 0 = Forces horizontal and vertical sync signals to be inactive. No other registers or outputs are affected.

reg [10:0]  crtc_line_compare;

reg         crtc_clear_vert_int;
reg         crtc_enable_vert_int;

//not implemented crtc regs:
reg [1:0]   crtc_not_impl_display_enable_skew;
reg         crtc_not_impl_5_refresh_cycles;
reg         crtc_not_impl_scan_line_clk_div_2;
reg         crtc_not_impl_address_clk_div_2;
reg         crtc_not_impl_address_clk_div_4;

//------------------------------------------------------------------------------ crtc data write

always @(posedge clk_sys) if(crtc_io_write && ~crtc_protect && crtc_io_index == 6'h00) crtc_horizontal_total[7:0]     <= io_writedata[7:0];
always @(posedge clk_sys) if(crtc_io_write && ~crtc_protect && crtc_io_index == 6'h01) crtc_horizontal_display_size   <= io_writedata[7:0];
always @(posedge clk_sys) if(crtc_io_write && ~crtc_protect && crtc_io_index == 6'h02) crtc_horizontal_blanking_start[7:0] <= io_writedata[7:0];

always @(posedge clk_sys) if(crtc_io_write && ~crtc_protect && crtc_io_index == 6'h03) crtc_not_impl_display_enable_skew <= io_writedata[6:5];

always @(posedge clk_sys) begin
	if     (crtc_io_write && ~crtc_protect && crtc_io_index == 6'h03) crtc_horizontal_blanking_end <= { crtc_horizontal_blanking_end[5], io_writedata[4:0] };
	else if(crtc_io_write && ~crtc_protect && crtc_io_index == 6'h05) crtc_horizontal_blanking_end <= { io_writedata[7], crtc_horizontal_blanking_end[4:0] };
end

always @(posedge clk_sys) if(crtc_io_write && ~crtc_protect && crtc_io_index == 6'h04) crtc_horizontal_retrace_start[7:0] <= io_writedata[7:0];
always @(posedge clk_sys) if(crtc_io_write && ~crtc_protect && crtc_io_index == 6'h05) crtc_horizontal_retrace_skew <= io_writedata[6:5];
always @(posedge clk_sys) if(crtc_io_write && ~crtc_protect && crtc_io_index == 6'h05) crtc_horizontal_retrace_end  <= io_writedata[4:0];

always @(posedge clk_sys) begin
	if     (crtc_io_write && ~crtc_protect && crtc_io_index == 6'h06) crtc_vertical_total[7:0] <= io_writedata[7:0];
	else if(crtc_io_write && ~crtc_protect && crtc_io_index == 6'h07) crtc_vertical_total[9:8] <= { io_writedata[5], io_writedata[0] };
end

always @(posedge clk_sys) begin
	if     (crtc_io_write                  && crtc_io_index == 6'h10) crtc_vertical_retrace_start[7:0] <= io_writedata[7:0];
	else if(crtc_io_write && ~crtc_protect && crtc_io_index == 6'h07) crtc_vertical_retrace_start[9:8] <= { io_writedata[7], io_writedata[2] };
end

always @(posedge clk_sys) begin
	if     (crtc_io_write                  && crtc_io_index == 6'h12) crtc_vertical_display_size[7:0] <= io_writedata[7:0];
	else if(crtc_io_write && ~crtc_protect && crtc_io_index == 6'h07) crtc_vertical_display_size[9:8] <= { io_writedata[6], io_writedata[1]};
end

always @(posedge clk_sys) begin
	if     (crtc_io_write && crtc_io_index == 6'h18) crtc_line_compare[7:0] <= io_writedata[7:0];
	else if(crtc_io_write && crtc_io_index == 6'h07) crtc_line_compare[8]   <= io_writedata[4];
	else if(crtc_io_write && crtc_io_index == 6'h09) crtc_line_compare[9]   <= io_writedata[6];
end

always @(posedge clk_sys) begin
	if     (crtc_io_write                  && crtc_io_index == 6'h15) crtc_vertical_blanking_start[7:0] <= io_writedata[7:0];
	else if(crtc_io_write && ~crtc_protect && crtc_io_index == 6'h07) crtc_vertical_blanking_start[8]   <= io_writedata[3];
	else if(crtc_io_write                  && crtc_io_index == 6'h09) crtc_vertical_blanking_start[9]   <= io_writedata[5];
end

always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h08) crtc_address_byte_panning <= io_writedata[6:5];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h08) crtc_row_preset           <= io_writedata[4:0];

always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h09) crtc_vertical_doublescan  <= io_writedata[7];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h09) crtc_row_max              <= io_writedata[4:0];

always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h0A) crtc_cursor_off           <= io_writedata[5];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h0A) crtc_cursor_row_start     <= io_writedata[4:0];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h0B) crtc_cursor_skew          <= io_writedata[6:5];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h0B) crtc_cursor_row_end       <= io_writedata[4:0];

always @(posedge clk_sys) begin
	if     (crtc_io_write && crtc_io_index == 6'h0C) crtc_address_start[15:8] <= io_writedata[7:0];
	else if(crtc_io_write && crtc_io_index == 6'h0D) crtc_address_start[7:0]  <= io_writedata[7:0];
end

always @(posedge clk_sys) begin
	if     (crtc_io_write && crtc_io_index == 6'h0E) crtc_address_cursor[15:8] <= io_writedata[7:0];
	else if(crtc_io_write && crtc_io_index == 6'h0F) crtc_address_cursor[7:0]  <= io_writedata[7:0];
end

always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h11) crtc_protect                   <= io_writedata[7];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h11) crtc_not_impl_5_refresh_cycles <= io_writedata[6];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h11) crtc_enable_vert_int           <= io_writedata[5];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h11) crtc_clear_vert_int            <= io_writedata[4];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h11) crtc_vertical_retrace_end      <= io_writedata[3:0];

always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h13) crtc_address_offset[7:0]       <= io_writedata[7:0];

always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h14) crtc_address_doubleword        <= io_writedata[6];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h14) crtc_not_impl_address_clk_div_4<= io_writedata[5];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h14) crtc_row_underline             <= io_writedata[4:0];

always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h16) crtc_vertical_blanking_end <= io_writedata[7:0];

always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h17) crtc_timing_enable                <= io_writedata[7];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h17) crtc_address_byte                 <= io_writedata[6];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h17) crtc_address_bit0                 <= io_writedata[5];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h17) crtc_not_impl_address_clk_div_2   <= io_writedata[3];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h17) crtc_not_impl_scan_line_clk_div_2 <= io_writedata[2];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h17) crtc_address_bit14                <= io_writedata[1];
always @(posedge clk_sys) if(crtc_io_write && crtc_io_index == 6'h17) crtc_address_bit13                <= io_writedata[0];

//------------------------------------------------------------------------------ crtc data write (extended)

reg [7:0] crtc_reg31, crtc_reg32, crtc_reg33, crtc_reg34, crtc_reg35, crtc_reg36, crtc_reg37, crtc_reg3f;

always @(posedge clk_sys) if(~rst_n) crtc_reg31 <= 0; else if(crtc_io_write && crtc_io_index == 6'h31) crtc_reg31 <= io_writedata;
always @(posedge clk_sys) if(~rst_n) crtc_reg32 <= 0; else if(crtc_io_write && crtc_io_index == 6'h32) crtc_reg32 <= io_writedata;
always @(posedge clk_sys) if(~rst_n) crtc_reg33 <= 0; else if(crtc_io_write && crtc_io_index == 6'h33) crtc_reg33 <= io_writedata;
always @(posedge clk_sys) if(~rst_n) crtc_reg34 <= 0; else if(crtc_io_write && crtc_io_index == 6'h34) crtc_reg34 <= io_writedata;
always @(posedge clk_sys) if(~rst_n) crtc_reg35 <= 0; else if(crtc_io_write && crtc_io_index == 6'h35) crtc_reg35 <= ~crtc_protect ? io_writedata : {io_writedata[7], crtc_reg35[6:5], io_writedata[4], crtc_reg35[3:0]};
always @(posedge clk_sys) if(~rst_n) crtc_reg36 <= 0; else if(crtc_io_write && crtc_io_index == 6'h36) crtc_reg36 <= io_writedata;
always @(posedge clk_sys) if(~rst_n) crtc_reg37 <= 0; else if(crtc_io_write && crtc_io_index == 6'h37) crtc_reg37 <= io_writedata;
always @(posedge clk_sys) if(~rst_n) crtc_reg3f <= 0; else if(crtc_io_write && crtc_io_index == 6'h3f) crtc_reg3f <= io_writedata;

always @(posedge clk_sys) begin
	if(~rst_n) begin
		crtc_address_start[19:16]  <= 0;
		crtc_address_cursor[19:16] <= 0;
	end
	else if(crtc_io_write && crtc_io_index == 6'h33) begin
		crtc_address_start[19:16]  <= io_writedata[3:0];
		crtc_address_cursor[19:16] <= io_writedata[7:4];
	end
end

always @(posedge clk_sys) begin
	if(~rst_n) begin
		crtc_vertical_blanking_start[10] <= 0;
		crtc_vertical_total[10]          <= 0;
		crtc_vertical_display_size[10]   <= 0;
		crtc_vertical_retrace_start[10]  <= 0;
		crtc_line_compare[10]            <= 0;
	end
	else if(crtc_io_write && crtc_io_index == 6'h35) begin
		if (~crtc_protect) begin
			crtc_vertical_blanking_start[10] <= io_writedata[0];
			crtc_vertical_total[10]          <= io_writedata[1];
			crtc_vertical_display_size[10]   <= io_writedata[2];
			crtc_vertical_retrace_start[10]  <= io_writedata[3];
		end
		crtc_line_compare[10]                <= io_writedata[4];
	end
end

always @(posedge clk_sys) begin
	if(~rst_n) begin
		crtc_horizontal_total[8]          <= 0;
		crtc_horizontal_blanking_start[8] <= 0;
		crtc_horizontal_retrace_start[8]  <= 0;
		crtc_address_offset[8]            <= 0;
	end
	else if(crtc_io_write && crtc_io_index == 6'h3f) begin
		crtc_horizontal_total[8]          <= io_writedata[0];
		crtc_horizontal_blanking_start[8] <= io_writedata[2];
		crtc_horizontal_retrace_start[8]  <= io_writedata[4];
		crtc_address_offset[8]            <= io_writedata[7];
	end
end

//------------------------------------------------------------------------------ crtc data read

reg  [7:0] host_io_read_crtc;
always @(*) begin
	case(crtc_io_index)
		6'h00: host_io_read_crtc = crtc_horizontal_total[7:0];
		6'h01: host_io_read_crtc = crtc_horizontal_display_size;
		6'h02: host_io_read_crtc = crtc_horizontal_blanking_start[7:0];
		6'h03: host_io_read_crtc = { 1'b1, crtc_not_impl_display_enable_skew, crtc_horizontal_blanking_end[4:0] };
		6'h04: host_io_read_crtc = crtc_horizontal_retrace_start[7:0];
		6'h05: host_io_read_crtc = { crtc_horizontal_blanking_end[5], crtc_horizontal_retrace_skew, crtc_horizontal_retrace_end };
		6'h06: host_io_read_crtc = crtc_vertical_total[7:0];
		6'h07: host_io_read_crtc = { crtc_vertical_retrace_start[9], crtc_vertical_display_size[9], crtc_vertical_total[9], crtc_line_compare[8], crtc_vertical_blanking_start[8],
		                             crtc_vertical_retrace_start[8], crtc_vertical_display_size[8], crtc_vertical_total[8] };
		6'h08: host_io_read_crtc = { 1'b0, crtc_address_byte_panning, crtc_row_preset };
		6'h09: host_io_read_crtc = { crtc_vertical_doublescan, crtc_line_compare[9], crtc_vertical_blanking_start[9], crtc_row_max };
		6'h0A: host_io_read_crtc = { 2'b0, crtc_cursor_off, crtc_cursor_row_start };
		6'h0B: host_io_read_crtc = { 1'b0, crtc_cursor_skew, crtc_cursor_row_end };
		6'h0C: host_io_read_crtc = crtc_address_start[15:8];
		6'h0D: host_io_read_crtc = crtc_address_start[7:0];
		6'h0E: host_io_read_crtc = crtc_address_cursor[15:8];
		6'h0F: host_io_read_crtc = crtc_address_cursor[7:0];
		6'h10: host_io_read_crtc = crtc_vertical_retrace_start[7:0];
		6'h11: host_io_read_crtc = { crtc_protect, crtc_not_impl_5_refresh_cycles, crtc_enable_vert_int, crtc_clear_vert_int, crtc_vertical_retrace_end };
		6'h12: host_io_read_crtc = crtc_vertical_display_size[7:0];
		6'h13: host_io_read_crtc = crtc_address_offset[7:0];
		6'h14: host_io_read_crtc = { 1'b0, crtc_address_doubleword, crtc_not_impl_address_clk_div_4, crtc_row_underline };
		6'h15: host_io_read_crtc = crtc_vertical_blanking_start[7:0];
		6'h16: host_io_read_crtc = crtc_vertical_blanking_end;
		6'h17: host_io_read_crtc = { crtc_timing_enable, crtc_address_byte, crtc_address_bit0, 1'b0, crtc_not_impl_address_clk_div_2, crtc_not_impl_scan_line_clk_div_2, crtc_address_bit14, crtc_address_bit13 };
		6'h18: host_io_read_crtc = crtc_line_compare[7:0];
		6'h31: host_io_read_crtc = crtc_reg31;
		6'h32: host_io_read_crtc = crtc_reg32;
		6'h33: host_io_read_crtc = crtc_reg33;
		6'h34: host_io_read_crtc = crtc_reg34;
		6'h35: host_io_read_crtc = crtc_reg35;
		6'h36: host_io_read_crtc = crtc_reg36;
		6'h37: host_io_read_crtc = crtc_reg37;
		6'h3f: host_io_read_crtc = crtc_reg3f;
		default: host_io_read_crtc = 0;
	endcase
end

//------------------------------------------------------------------------------ interrupt

wire dot_memory_load_vertical_blank_start;

reg interrupt = 0;
always @(posedge clk_sys) begin
	reg old_r1, old_r2;
	if(~rst_n) interrupt <=0;
	else begin
		old_r1 <= dot_memory_load_vertical_blank_start;
		old_r2 <= old_r1;
		if(~crtc_enable_vert_int) begin
			if(~old_r2 & old_r1) interrupt <=1;
			if(~crtc_clear_vert_int) interrupt <=0;
		end
		else begin
			interrupt <=0;
		end
	end
end

assign irq = interrupt;

//------------------------------------------------------------------------------ vga_rst_n

// Two flip-flop synchronizer: (clk_sys, rst_n) --(CDC)--> (clk_vga, vga_rst_n)
reg vga_rst_n_reg;
reg [1:0] rst_n_xfer_pipe;
always @(posedge clk_vga) { vga_rst_n_reg, rst_n_xfer_pipe } <= { rst_n_xfer_pipe, rst_n };
wire vga_rst_n = vga_rst_n_reg;

//------------------------------------------------------------------------------ clk

reg [27:0] clk_rate;
always @(posedge clk_vga) clk_rate <= clock_rate_vga;

reg ce_video;
reg [27:0] pixclk;
always @(posedge clk_vga) begin
	reg [27:0] sum = 28'd0;
	
	if(~vga_rst_n) sum = 28'd0;
	ce_video = 1'd0;
	sum = sum + pixclk;
	if(sum >= clk_rate) begin
		sum = sum - clk_rate;
		ce_video = 1'd1;
	end
end

wire [4:0] clock_select = {crtc_reg31[7:6],crtc_reg34[1],general_clock_select};
reg [27:0] pixclk_orig;
always @(posedge clk_vga) begin
	case(clock_select[3:0])
		0 : pixclk_orig <= 28'd25175000;
		1 : pixclk_orig <= 28'd28322000;
		2 : pixclk_orig <= 28'd32514000;
		default : pixclk_orig <= 28'd35900000;
	endcase
end

always @(posedge clk_vga) begin
	reg [31:0] pixcnt = 32'd0, pix60;
	reg old_sync = 1'd0;
	
	if(~vga_rst_n || ~vga_f60) pixclk <= (clk_rate<pixclk_orig) ? clk_rate : pixclk_orig;
	else if(ce_video) begin
		old_sync <= vga_vert_sync;
		pixcnt <= pixcnt + 32'd1;
		if(~old_sync & vga_vert_sync) begin
			pix60 <= {pixcnt[26:0],5'd0}+{pixcnt[27:0],4'd0}+{pixcnt[28:0],3'd0}+{pixcnt[29:0],2'd0};
			pixcnt <= 32'd0;
		end
		
		if(pix60<32'd15000000) pixclk <= 28'd15000000;
		else if(pix60>clk_rate) pixclk <= clk_rate;
		else pixclk <= pix60[27:0];
	end
end

//------------------------------------------------------------------------------ graphics controller (extended) segment select

reg [5:0] seg_rd, seg_wr;
always @(posedge clk_sys) begin
	if(~rst_n) {seg_rd, seg_wr} <= 0;
	else if(io_c_write && io_address == 'hD) {seg_rd[3:0], seg_wr[3:0]} <= io_writedata;
	else if(io_c_write && io_address == 'hB) {seg_rd[5:4], seg_wr[5:4]} <= {io_writedata[5:4],io_writedata[1:0]};
end

//------------------------------------------------------------------------------ graphics controller io

reg [3:0] graph_io_index;
always @(posedge clk_sys) if(~rst_n) graph_io_index <= 4'd0; else if(io_c_write && io_address == 4'hE) graph_io_index <= io_writedata[3:0];

wire graph_io_write = io_c_write && io_address == 4'hF;

//------------------------------------------------------------------------------ graphics controller data

reg [3:0] graph_color_compare_map;
reg [3:0] graph_color_compare_dont_care;

reg [3:0] graph_write_set_map;
reg [3:0] graph_write_enable_map;
reg [1:0] graph_write_function;
reg [2:0] graph_write_rotate;
reg [7:0] graph_write_mask;
reg [1:0] graph_write_mode;

reg [1:0] graph_read_map_select;
reg       graph_read_mode;

reg [1:0] graph_shift_mode;

reg [1:0] graph_system_memory; // selects which 128 KB region of the 0xA0000-0xBFFFF area the VGA graphics memory is mapped into

//not implemented graphic regs:
reg       graph_not_impl_chain_odd_even;
reg       graph_not_impl_host_odd_even;
reg       graph_not_impl_graphic_mode;

//------------------------------------------------------------------------------ graphics controller data write

always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd0) graph_write_set_map           <= io_writedata[3:0];
always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd1) graph_write_enable_map        <= io_writedata[3:0];
always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd2) graph_color_compare_map       <= io_writedata[3:0];

always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd3) graph_write_function          <= io_writedata[4:3];
always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd3) graph_write_rotate            <= io_writedata[2:0];

always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd4) graph_read_map_select         <= io_writedata[1:0];

always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd5) graph_shift_mode              <= io_writedata[6:5];
always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd5) graph_not_impl_host_odd_even  <= io_writedata[4];
always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd5) graph_read_mode               <= io_writedata[3];
always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd5) graph_write_mode              <= io_writedata[1:0];

always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd6) graph_system_memory           <= io_writedata[3:2];
always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd6) graph_not_impl_chain_odd_even <= io_writedata[1];
always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd6) graph_not_impl_graphic_mode   <= io_writedata[0];

always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd7) graph_color_compare_dont_care <= io_writedata[3:0];

always @(posedge clk_sys) if(graph_io_write && graph_io_index == 4'd8) graph_write_mask              <= io_writedata[7:0];

//------------------------------------------------------------------------------ graphics controller data read

reg [7:0] host_io_read_graph;

always @(*) begin
	case(graph_io_index)
		0: host_io_read_graph = { 4'b0, graph_write_set_map };
		1: host_io_read_graph = { 4'b0, graph_write_enable_map };
		2: host_io_read_graph = { 4'b0, graph_color_compare_map };
		3: host_io_read_graph = { 3'b0, graph_write_function, graph_write_rotate };
		4: host_io_read_graph = { 6'd0, graph_read_map_select };
		5: host_io_read_graph = { 1'b0, graph_shift_mode, graph_not_impl_host_odd_even, graph_read_mode, 1'b0, graph_write_mode };
		6: host_io_read_graph = { 4'd0, graph_system_memory, graph_not_impl_chain_odd_even, graph_not_impl_graphic_mode };
		7: host_io_read_graph = { 4'd0, graph_color_compare_dont_care };
		8: host_io_read_graph = graph_write_mask;
		default: host_io_read_graph = 0;
	endcase
end

//------------------------------------------------------------------------------ attribute controller io

reg attrib_flip_flop;
always @(posedge clk_sys) begin
	if(~rst_n)                                                                              attrib_flip_flop <= 1'b0;
	else if((io_b_read_valid || io_d_read_valid) && ~host_io_ignored && io_address == 4'hA) attrib_flip_flop <= 1'b0;
	else if(io_c_write && io_address == 4'h0)                                               attrib_flip_flop <= ~attrib_flip_flop;
end

// Attribute Controller Palette Address Source (PAS) changes internal palette RAM access.
// 0 = enables CPU write access to palette RAM (Attribute Controller cannot access palette RAM)
// 1 = disables CPU write access to palette RAM (Attribute Controller can access to palette RAM)
// Note: Some video cards always allow Attribute Controller access to palette RAM?
reg attrib_pas;
always @(posedge clk_sys) if(~rst_n) attrib_pas <= 1'd0; else if(io_c_write && io_address == 4'h0 && ~(attrib_flip_flop)) attrib_pas <= io_writedata[5];
reg [4:0] attrib_io_index;
always @(posedge clk_sys) if(~rst_n) attrib_io_index <= 5'd0; else if(io_c_write && io_address == 4'h0 && ~(attrib_flip_flop)) attrib_io_index <= io_writedata[4:0];

wire attrib_io_write = io_c_write && io_address == 4'h0 && attrib_flip_flop;

//------------------------------------------------------------------------------ attribute controller data

reg       attrib_pelclock_div2;

reg       attrib_color_bit5_4_enable;
reg [1:0] attrib_color_bit7_6_value;
reg [1:0] attrib_color_bit5_4_value;

reg       attrib_panning_after_compare_match;

reg [3:0] attrib_panning_value;

reg       attrib_blinking;

reg       attrib_9bit_same_as_8bit;

// Sets the txt attribute byte interpretation used in text modes:
// 0 = txt color attribute (e.g. CGA, EGA, VGA)
// 1 = txt monochrome attribute (e.g. MDA/Hercules Emulation)
reg       attrib_mono_emulation;

reg       attrib_graphic_mode;

reg [7:0] attrib_color_overscan;

reg [3:0] attrib_mask;

//------------------------------------------------------------------------------ attribute controller data write

always @(posedge clk_sys) if(attrib_io_write && attrib_io_index == 5'h10) attrib_color_bit5_4_enable         <= io_writedata[7];
always @(posedge clk_sys) if(attrib_io_write && attrib_io_index == 5'h10) attrib_pelclock_div2               <= io_writedata[6];
always @(posedge clk_sys) if(attrib_io_write && attrib_io_index == 5'h10) attrib_panning_after_compare_match <= io_writedata[5];
always @(posedge clk_sys) if(attrib_io_write && attrib_io_index == 5'h10) attrib_blinking                    <= io_writedata[3];
always @(posedge clk_sys) if(attrib_io_write && attrib_io_index == 5'h10) attrib_9bit_same_as_8bit           <= io_writedata[2];
always @(posedge clk_sys) if(attrib_io_write && attrib_io_index == 5'h10) attrib_mono_emulation              <= io_writedata[1];
always @(posedge clk_sys) if(attrib_io_write && attrib_io_index == 5'h10) attrib_graphic_mode                <= io_writedata[0];

always @(posedge clk_sys) if(~rst_n) attrib_color_overscan <= 8'd0; else if(attrib_io_write && attrib_io_index == 5'h11) attrib_color_overscan <= io_writedata[7:0];

always @(posedge clk_sys) if(attrib_io_write && attrib_io_index == 5'h12) attrib_mask <= io_writedata[3:0];

always @(posedge clk_sys) if(attrib_io_write && attrib_io_index == 5'h13) attrib_panning_value <= io_writedata[3:0];

always @(posedge clk_sys) if(attrib_io_write && attrib_io_index == 5'h14) attrib_color_bit7_6_value <= io_writedata[3:2];
always @(posedge clk_sys) if(attrib_io_write && attrib_io_index == 5'h14) attrib_color_bit5_4_value <= io_writedata[1:0];

// ------------------------------------------------------------------------------ attribute controller data write (extended)

reg [7:0] attrib_reg16, attrib_reg17;

always @(posedge clk_sys) if(~rst_n) attrib_reg16 <= 8'd0; else if(attrib_io_write && attrib_io_index == 5'h16) attrib_reg16 <= io_writedata[7:0]; // Miscellaneous
always @(posedge clk_sys) if(~rst_n) attrib_reg17 <= 8'd0; else if(attrib_io_write && attrib_io_index == 5'h17) attrib_reg17 <= io_writedata[7:0]; // Miscellaneous 1

//------------------------------------------------------------------------------ attribute controller data read

wire [7:0] host_io_read_attrib =
	(attrib_io_index == 5'h10)?     { attrib_color_bit5_4_enable, attrib_pelclock_div2, attrib_panning_after_compare_match, 1'b0,
	                                  attrib_blinking, attrib_9bit_same_as_8bit, attrib_mono_emulation, attrib_graphic_mode } :
	(attrib_io_index == 5'h11)?     attrib_color_overscan :
	(attrib_io_index == 5'h12)?     { 4'd0, attrib_mask } :
	(attrib_io_index == 5'h13)?     { 4'd0, attrib_panning_value } :
	(attrib_io_index == 5'h14)?     { 4'd0, attrib_color_bit7_6_value, attrib_color_bit5_4_value } :
	(attrib_io_index == 5'h16)?     attrib_reg16 :
	(attrib_io_index == 5'h17)?     attrib_reg17 :
	                                8'h00;

//------------------------------------------------------------------------------ dac

reg [7:0] dac_mask;
always @(posedge clk_sys) if(~rst_n) dac_mask <= 8'hFF; else if(io_c_write && io_address == 4'h6) dac_mask <= io_writedata[7:0];

reg       dac_is_read;
always @(posedge clk_sys) begin
	if(~rst_n)                                dac_is_read <= 1'd0;
	else if(io_c_write && io_address == 4'h7) dac_is_read <= 1'b1;
	else if(io_c_write && io_address == 4'h8) dac_is_read <= 1'b0;
end

reg [1:0] dac_cnt;
always @(posedge clk_sys) begin
	if(~rst_n)                                                                        dac_cnt <= 2'd0;
	else if(io_c_write && io_address == 4'h7)                                         dac_cnt <= 2'd0;
	else if(io_c_write && io_address == 4'h8)                                         dac_cnt <= 2'd0;
	else if((io_c_read_valid || io_c_write) && io_address == 4'h9 && dac_cnt == 2'd2) dac_cnt <= 2'd0;
	else if((io_c_read_valid || io_c_write) && io_address == 4'h9)                    dac_cnt <= dac_cnt + 2'd1;
end

reg [7:0] dac_read_index;
always @(posedge clk_sys) begin
	if(~rst_n)                                                            dac_read_index <= 8'd0;
	else if(io_c_write && io_address == 4'h7)                             dac_read_index <= io_writedata[7:0];
	else if(io_c_read_valid  && io_address == 4'h9 && dac_cnt == 2'd2)    dac_read_index <= dac_read_index + 8'd1;
end

reg [7:0] dac_write_index;
always @(posedge clk_sys) begin
	if(~rst_n)                                                    dac_write_index <= 8'd0;
	else if(io_c_write && io_address == 4'h8)                     dac_write_index <= io_writedata[7:0];
	else if(io_c_write && io_address == 4'h9 && dac_cnt == 2'd2)  dac_write_index <= dac_write_index + 8'd1;
end

reg [11:0] dac_write_buffer;
always @(posedge clk_sys) begin
	if(~rst_n)                                dac_write_buffer <= 12'd0;
	else if(io_c_write && io_address == 4'h9) dac_write_buffer <= { dac_write_buffer[5:0], io_writedata[5:0] };
end

reg [7:0] dac_reg9;
always @(posedge clk_sys) begin
	if(~rst_n)                                 dac_reg9 <= 8'd0;
	else if(io_c_write && io_address == 4'h9)  dac_reg9 <= io_writedata;
end

//------------------------------------------------------------------------------ host io read

wire host_io_vertical_retrace;
wire host_io_not_displaying;

wire [7:0] host_io_read_wire = 
	(host_io_ignored)                                            ? 8'hFF :
	(io_c_read_valid && io_address == 4'hC)                      ? { general_vsync, general_hsync, general_odd_even_page, 1'b0, general_clock_select, general_enable_ram, general_io_space } : //misc output reg
	(io_c_read_valid && io_address == 4'h2)                      ? { interrupt, 2'b0, 1'b1, 4'b0 } : //input status 0
	((io_b_read_valid || io_d_read_valid) && io_address == 4'hA) ? { ~host_io_vertical_retrace, 3'b0, host_io_vertical_retrace, 2'b0, host_io_not_displaying } : //input status 1
	((io_b_read_valid || io_d_read_valid) && io_address == 4'h8) ? { dmc_bit_7_key, herc_2nd_page_enabled, dmc_bit_5_key, 5'b00000} : // display mode control
	(io_c_read_valid && io_address == 4'h0)                      ? { 2'b0, attrib_pas, attrib_io_index } : //attrib read index (regardless the flip-flop state)
	(io_c_read_valid && io_address == 4'h1)                      ? host_io_read_attrib : //attrib read data
	(io_c_read_valid && io_address == 4'h4)                      ? { 5'd0, seq_io_index } : //seq index
	(io_c_read_valid && io_address == 4'h5)                      ? host_io_read_seq : //seq data
	(io_c_read_valid && io_address == 4'h6)                      ? dac_mask : //pel mask
	(io_c_read_valid && io_address == 4'h7)                      ? { 6'd0, dac_is_read? 2'b11 : 2'b00 } : //dac state
	(io_c_read_valid && io_address == 4'h8)                      ? dac_write_index :
	(io_c_read_valid && io_address == 4'h9)                      ? dac_reg9 :
	(io_c_read_valid && io_address == 4'hB)                      ? { 2'b00, seg_rd[5:4], 2'b00, seg_wr[5:4] } :
	(io_c_read_valid && io_address == 4'hD)                      ? { seg_rd[3:0], seg_wr[3:0] } :
	(io_c_read_valid && io_address == 4'hE)                      ? { 4'd0, graph_io_index } :
	(io_c_read_valid && io_address == 4'hF)                      ? host_io_read_graph :
	((io_b_read_valid || io_d_read_valid) && io_address == 4'h4) ? { 2'b0, crtc_io_index } :
	((io_b_read_valid || io_d_read_valid) && io_address == 4'h5) ? host_io_read_crtc :
	(io_b_read_valid || io_d_read_valid)                         ? 8'hFF :
	                                                               8'h00; // 6'h1A (Feature Control Register)

//------------------------------------------------------------------------------ mem addressing

wire [1:0] host_memory_out_of_bounds_mask = { |graph_system_memory, graph_system_memory[1] };

// graph_system_memory
// 0: A0000h for 128kb   ->   00000h <= mem_address[16:0] < 20000h
// 1: A0000h for  64kb   ->   00000h <= mem_address[16:0] < 10000h
// 2: B0000h for  32kb   ->   10000h <= mem_address[16:0] < 18000h
// 3: B8000h for  32kb   ->   18000h <= mem_address[16:0] < 20000h
wire host_memory_out_of_bounds = |((mem_address[16:15] ^ graph_system_memory) & host_memory_out_of_bounds_mask);

wire [16:0] host_address_reduced = { ~host_memory_out_of_bounds_mask & mem_address[16:15], mem_address[14:0] };

wire [15:0] host_address =
	(seq_access_chain4)             ? { host_address_reduced[15:2], host_write ? seg_wr[1:0] : seg_rd[1:0] } : // segment select allows bank switching (4 banks) when 4 x 64kb plane RAM is active (used by e.g. Alien Carnage)
	(~seq_access_odd_even_disabled) ? { host_address_reduced[15:1], ~general_odd_even_page } :                 // general_odd_even_page selects the 1=upper/0=lower 64kb page of memory when in odd/even mode
	                                  host_address_reduced[15:0];

assign vga_memmode = { general_enable_ram, graph_system_memory };

//------------------------------------------------------------------------------ mem read

wire [7:0] host_ram_q [3:0];

reg [7:0] host_ram_reg [3:0]; // latched data

reg host_read_out_of_bounds;
always @(posedge clk_sys) begin
	if(~rst_n)                                           host_read_out_of_bounds <= 1'b0;
	else if(mem_read_valid && host_memory_out_of_bounds) host_read_out_of_bounds <= 1'b1;
	else                                                 host_read_out_of_bounds <= 1'b0;
end

reg [16:0] host_address_reduced_last;
always @(posedge clk_sys) begin
	if(~rst_n)              host_address_reduced_last <= 17'd0;
	else if(mem_read_valid) host_address_reduced_last <= host_address_reduced;
end

reg host_read_last;
always @(posedge clk_sys) begin
	if(~rst_n)   host_read_last <= 1'd0;
	else         host_read_last <= mem_read_valid && ~(host_memory_out_of_bounds);
end

wire [1:0] host_read_chain4_plane = host_address_reduced_last[1:0]; // chain4: single plane selected by A1:A0

wire [1:0] host_read_mode0_plane =
	(~seq_access_odd_even_disabled) ? { graph_read_map_select[1], host_address_reduced_last[0] } : // (A0=0) even: planes 0,2; (A0=1) odd: planes 1,3
	                                  graph_read_map_select;                                       // read plane select register

wire [7:0] host_read_mode1_data;
genvar pixel_i;
generate
	for (pixel_i = 0; pixel_i < 8; pixel_i = pixel_i + 1) begin : gen_host_read_mode1_data
	assign host_read_mode1_data[pixel_i] = 4'b0000 == (
		({ host_ram_q[3][pixel_i],  host_ram_q[2][pixel_i], host_ram_q[1][pixel_i], host_ram_q[0][pixel_i] } ^ graph_color_compare_map) & graph_color_compare_dont_care
	);
	end
endgenerate

assign mem_readdata =
	host_read_out_of_bounds   ? 8'hFF :                              // read address is out of bounds
	seq_access_chain4         ? host_ram_q[host_read_chain4_plane] : // chain4 mode bypasses read mode logic
	(graph_read_mode == 1'd0) ? host_ram_q[host_read_mode0_plane] :  // read mode 0
	                            host_read_mode1_data;                // read mode 1

always @(posedge clk_sys) begin
	if(~rst_n) begin
		host_ram_reg[0] <= 8'h00;
		host_ram_reg[1] <= 8'h00;
		host_ram_reg[2] <= 8'h00;
		host_ram_reg[3] <= 8'h00;
	end else if(host_read_last) begin
		host_ram_reg[0] <= host_ram_q[0];
		host_ram_reg[1] <= host_ram_q[1];
		host_ram_reg[2] <= host_ram_q[2];
		host_ram_reg[3] <= host_ram_q[3];
	end
end

//------------------------------------------------------------------------------ mem write

wire [7:0] host_write_set [3:0]; // one byte per plane
wire [7:0] host_writedata [3:0]; // one byte per plane

// Rotate
wire [7:0] host_writedata_rotate = (mem_writedata << (8 - graph_write_rotate)) |
                                   (mem_writedata >> graph_write_rotate);

// Bit Mask for Write Mode 3
wire [7:0] host_write_mode_3_mask = host_writedata_rotate & graph_write_mask;

genvar plane_i;
generate
	for (plane_i = 0; plane_i < 4; plane_i = plane_i + 1) begin : gen_host_writedata
`ifdef AO486_VGA_ET4000_WRITE_MODE_2_SET_RESET_OVERRIDE
		// The ET4000 datasheet explicitly states that, in Write Mode 2, the set/reset operation
		// functions normally, overriding the write mode 2 bit for a given map when enabled.
		// Could this be an ET4000 documentation error or an ET4000 hardware deviation from standard VGA behavior?
		// This causes disappearing Japanese main menu text in the game Rusty.

		// Set/Reset for Write Mode 0, 2 (host_write_set is only used for write mode 0, 2)
		assign host_write_set[plane_i] = graph_write_enable_map[plane_i] ? {8{graph_write_set_map[plane_i]}} : // write mode 0, 2 with set/reset enable (also for write mode 2 according to the ET4000 datasheet)
		                                 graph_write_mode[1]             ? {8{mem_writedata[plane_i]}} :       // write mode 2
		                                                                   host_writedata_rotate;              // write mode 0
`else
		// Set/Reset for Write Mode 0, 2 (host_write_set is only used for write mode 0, 2)
		assign host_write_set[plane_i] = graph_write_mode[1]             ? {8{mem_writedata[plane_i]}} :       // write mode 2 ignores set/reset
		                                 graph_write_enable_map[plane_i] ? {8{graph_write_set_map[plane_i]}} : // write mode 0 with    set/reset enable
		                                                                   host_writedata_rotate;              // write mode 0 without set/reset enable
`endif
		assign host_writedata[plane_i] =
			(~graph_write_mode[0]) ? ( // Write Mode 0, 2
				// Logical function (ALU) and Bit Mask combined
				// 0=Replace:                                                (input &  mask) | (latch & ~mask)
				// 1=AND:     ((input & latch) & mask) | (latch & ~mask) <=> (input | ~mask) & latch
				// 2=OR:      ((input | latch) & mask) | (latch & ~mask) <=> (input &  mask) | latch
				// 3=XOR:     ((input ^ latch) & mask) | (latch & ~mask) <=> (input &  mask) ^ latch
				(graph_write_function==2'd0) ? (host_write_set[plane_i] &  graph_write_mask) | (host_ram_reg[plane_i] & ~graph_write_mask) :
				(graph_write_function==2'd1) ? (host_write_set[plane_i] | ~graph_write_mask) & host_ram_reg[plane_i] :
				(graph_write_function==2'd2) ? (host_write_set[plane_i] &  graph_write_mask) | host_ram_reg[plane_i] :
			  /*(graph_write_function==2'd3)*/ (host_write_set[plane_i] &  graph_write_mask) ^ host_ram_reg[plane_i]
			) : (graph_write_mode==2'd3) ? ( // Write Mode 3
				// The set/reset value passes the same logical function as the data of write modes 0 and 2;
				// the rotated CPU data ANDed with the Bit Mask register stands in for the bit mask.
				(graph_write_function==2'd0) ? ({8{graph_write_set_map[plane_i]}} &  host_write_mode_3_mask) | (host_ram_reg[plane_i] & ~host_write_mode_3_mask) :
				(graph_write_function==2'd1) ? ({8{graph_write_set_map[plane_i]}} | ~host_write_mode_3_mask) & host_ram_reg[plane_i] :
				(graph_write_function==2'd2) ? ({8{graph_write_set_map[plane_i]}} &  host_write_mode_3_mask) | host_ram_reg[plane_i] :
			  /*(graph_write_function==2'd3)*/ ({8{graph_write_set_map[plane_i]}} &  host_write_mode_3_mask) ^ host_ram_reg[plane_i]
			) : /*(graph_write_mode==2'd1)*/ ( // Write Mode 1
				// Latch Copy
				host_ram_reg[plane_i]
			);
	end
endgenerate

wire host_write = mem_write && ~(host_memory_out_of_bounds);

wire [3:0] host_write_plane_mask =
	(seq_access_chain4)             ? seq_map_write_enable & (4'b0001 << host_address_reduced[1:0]) : // chain4: single plane selected by A1:A0
	(~seq_access_odd_even_disabled) ? seq_map_write_enable & (4'b0101 << host_address_reduced[0]) :   // (A0=0) even: planes 0,2; (A0=1) odd: planes 1,3
	                                  seq_map_write_enable;                                           // use map mask directly

//------------------------------------------------------------------------------ memory address (graph)

wire dot_memory_load_active;
wire dot_memory_load;
wire dot_memory_load_first_in_frame;
wire dot_memory_load_first_in_line_matched;
wire dot_memory_load_first_in_line;
wire dot_memory_load_vertical_retrace_start;
wire dot_memory_load_vertical_retrace_end;

// memory load pipeline stages
reg memory_load_step_pre_first;
reg memory_load_step_pre;
reg memory_load_step_a;
reg memory_load_step_b;
always @(posedge clk_vga) if (ce_video) memory_load_step_pre_first <= dot_memory_load_first_in_frame || dot_memory_load_first_in_line_matched || dot_memory_load_first_in_line;
always @(posedge clk_vga) if (ce_video) memory_load_step_pre       <= dot_memory_load;
always @(posedge clk_vga) if (ce_video) memory_load_step_a         <= memory_load_step_pre;
always @(posedge clk_vga) if (ce_video) memory_load_step_b         <= memory_load_step_a;

reg [15:0] memory_start_line;
always @(posedge clk_vga) if (ce_video) if(memory_load_step_pre_first) memory_start_line <= memory_address;

reg [4:0] memory_row_scan_reg;
always @(posedge clk_vga) if (ce_video) if(memory_load_step_pre_first) memory_row_scan_reg <= memory_row_scan;

reg memory_row_scan_double;
always @(posedge clk_vga) if (ce_video) begin
	if(crtc_vertical_doublescan && (dot_memory_load_first_in_frame || dot_memory_load_first_in_line_matched))  memory_row_scan_double <= 1'b1;
	else if(crtc_vertical_doublescan && dot_memory_load_first_in_line)                                         memory_row_scan_double <= ~memory_row_scan_double;
	else if(~(crtc_vertical_doublescan) || dot_memory_load_vertical_retrace_start)                             memory_row_scan_double <= 1'b0;
end

//do not change charmap in the middle of a character row scan
reg [2:0] memory_char_map_a;
always @(posedge clk_vga) if (ce_video) begin
	if(dot_memory_load_first_in_frame || dot_memory_load_first_in_line_matched || (dot_memory_load_first_in_line && memory_row_scan == 5'd0))  memory_char_map_a <= seq_char_map_a;
end

reg [2:0] memory_char_map_b;
always @(posedge clk_vga) if (ce_video) begin
	if(dot_memory_load_first_in_frame || dot_memory_load_first_in_line_matched || (dot_memory_load_first_in_line && memory_row_scan == 5'd0))  memory_char_map_b <= seq_char_map_b;
end

// Latch Start Address and Byte Panning at Vertical Retrace Start
reg [15:0] memory_address_start_reg;
always @(posedge clk_vga) if (ce_video) begin
	if(dot_memory_load_vertical_retrace_start)  memory_address_start_reg <= crtc_address_start[15:0] + { 14'd0, crtc_address_byte_panning };
end

// Latch Horizontal Panning at Vertical Retrace End
reg [3:0] memory_panning_reg;
always @(posedge clk_vga) if (ce_video) begin
	if(dot_memory_load_first_in_line_matched && attrib_panning_after_compare_match)  memory_panning_reg <= 4'd0;
	else if(dot_memory_load_vertical_retrace_end)                                    memory_panning_reg <= attrib_panning_value;
end

reg [15:0] memory_address;
always @(posedge clk_vga) if (ce_video) begin
	if(dot_memory_load_first_in_line_matched)  memory_address <= 16'd0;
	else if(dot_memory_load_first_in_frame)    memory_address <= memory_address_start_reg;
	else if(dot_memory_load_first_in_line)     memory_address <= (memory_row_scan_double || memory_row_scan_reg < crtc_row_max) ? memory_start_line :
	                                                                                                                              memory_start_line + { 6'd0, crtc_address_offset[8:0], 1'b0 };
	else if(dot_memory_load)                   memory_address <= memory_address + 16'd1;
end

reg [4:0] memory_row_scan;
always @(posedge clk_vga) if (ce_video) begin
	if(dot_memory_load_first_in_line_matched)  memory_row_scan <= 5'd0;
	else if(dot_memory_load_first_in_frame)    memory_row_scan <= (crtc_row_preset <= crtc_row_max) ?     crtc_row_preset : 
	                                                                                                      5'd0;
	else if(dot_memory_load_first_in_line)     memory_row_scan <= (memory_row_scan_double) ?              memory_row_scan_reg : 
	                                                              (memory_row_scan_reg == crtc_row_max) ? 5'd0 : 
	                                                                                                      memory_row_scan_reg + 5'd1;
end

// Memory Address Counter Address Bits [15:0]
wire [15:0] memory_address_step_1 =
	(crtc_address_doubleword)?  { memory_address[13:0], memory_address[15:14] } :
	(crtc_address_byte)?        memory_address :
	(crtc_address_bit0)?        { memory_address[14:0], memory_address[15] } :
	                            { memory_address[14:0], memory_address[13] };

// Frame Buffer Address Decoder
wire [15:0] memory_address_step_2 = {
	memory_address_step_1[15],
	(crtc_address_bit14)?           memory_address_step_1[14] : memory_row_scan[1],
	(crtc_address_bit13)?           memory_address_step_1[13] : memory_row_scan[0],
	memory_address_step_1[12:0]
};

reg [15:0] memory_address_reg_final;
always @(posedge clk_vga) if (ce_video) if(memory_load_step_pre) memory_address_reg_final <= memory_address;

//------------------------------------------------------------------------------

wire [7:0] plane_ram_q [3:0];

//------------------------------------------------------------------------------ memory address (txt)

// The character select function is enabled when the Character Font Select A/B values differ
wire char_map_select = (memory_char_map_a != memory_char_map_b);

// Attribute bit 3 selects between the two character sets. When both fields name the same map, that map
// is displayed, whichever it is: a font loaded into block 1-7 and selected for both sets (INT 10h
// AX=1103h BL=05h for block 1) must not fall back to map 0.
wire [2:0] memory_txt_map_number = plane_ram_q[1][3] ? memory_char_map_b : memory_char_map_a;

// Note: In 64kb mode (16kb per plane) when seq_access_256kb is not set, only character maps 0 (offset 0k) and 4 (offset 8k) are available
wire [2:0] memory_txt_font_sel = seq_access_256kb ? memory_txt_map_number : { memory_txt_map_number[2], 2'b00 };

// Font character bitmap address
wire [15:0] memory_txt_address = { memory_txt_font_sel[1:0], memory_txt_font_sel[2], plane_ram_q[0][7:0], memory_row_scan_reg[4:0] };

//------------------------------------------------------------------------------ plane ram (4 * 64kb)

dpram_difclk #(16,8,16,8) plane_ram_0
(
	.clk_a          (clk_sys),
	.address_a      (host_address),
	.data_a         (host_writedata[0]),
	.wren_a         (general_enable_ram && host_write && host_write_plane_mask[0]),
	.q_a            (host_ram_q[0]),

	.clk_b          (clk_vga),
	.enable_b       (ce_video && dot_memory_load_active && ~seq_screen_disable),
	.address_b      (memory_address_step_2),
	.q_b            (plane_ram_q[0])
);

dpram_difclk #(16,8,16,8) plane_ram_1
(
	.clk_a          (clk_sys),
	.address_a      (host_address),
	.data_a         (host_writedata[1]),
	.wren_a         (general_enable_ram && host_write && host_write_plane_mask[1]),
	.q_a            (host_ram_q[1]),

	.clk_b          (clk_vga),
	.enable_b       (ce_video && dot_memory_load_active && ~seq_screen_disable),
	.address_b      (memory_address_step_2),
	.q_b            (plane_ram_q[1])
);

dpram_difclk #(16,8,16,8) plane_ram_2
(
	.clk_a          (clk_sys),
	.address_a      (host_address),
	.data_a         (host_writedata[2]),
	.wren_a         (general_enable_ram && host_write && host_write_plane_mask[2]),
	.q_a            (host_ram_q[2]),

	.clk_b          (clk_vga),
	.enable_b       (ce_video && dot_memory_load_active && ~seq_screen_disable),
	.address_b      (memory_load_step_a ? memory_txt_address : memory_address_step_2),
	.q_b            (plane_ram_q[2])
);

dpram_difclk #(16,8,16,8) plane_ram_3
(
	.clk_a          (clk_sys),
	.address_a      (host_address),
	.data_a         (host_writedata[3]),
	.wren_a         (general_enable_ram && host_write && host_write_plane_mask[3]),
	.q_a            (host_ram_q[3]),

	.clk_b          (clk_vga),
	.enable_b       (ce_video && dot_memory_load_active && ~seq_screen_disable),
	.address_b      (memory_address_step_2),
	.q_b            (plane_ram_q[3])
);

//------------------------------------------------------------------------------

reg [7:0] plane_ram [3:0];

always @(posedge clk_vga) if (ce_video) if(memory_load_step_a) plane_ram[0] <= plane_ram_q[0];
always @(posedge clk_vga) if (ce_video) if(memory_load_step_a) plane_ram[1] <= plane_ram_q[1];
always @(posedge clk_vga) if (ce_video) if(memory_load_step_a) plane_ram[2] <= plane_ram_q[2];
always @(posedge clk_vga) if (ce_video) if(memory_load_step_a) plane_ram[3] <= plane_ram_q[3];

//------------------------------------------------------------------------------

reg [5:0] plane_shift_cnt;
always @(posedge clk_vga) if (ce_video) begin
	if(memory_load_step_b)              plane_shift_cnt <= 6'd1;
	else if(plane_shift_cnt == 6'd34)   plane_shift_cnt <= 6'd0;
	else if(plane_shift_cnt != 6'd0)    plane_shift_cnt <= plane_shift_cnt + 6'd1;
end

wire plane_shift_enable = 
	(~(seq_dotclock_divided) && plane_shift_cnt >= 6'd1) ||
	(  seq_dotclock_divided  && plane_shift_cnt >= 6'd1 && plane_shift_cnt[0]);

wire plane_shift_9dot =
	~(seq_8dot_char) && plane_shift_enable &&
	(~(seq_dotclock_divided) && plane_shift_cnt == 6'd9) ||
	(  seq_dotclock_divided  && plane_shift_cnt == 6'd17);

//------------------------------------------------------------------------------ shift register control

wire [7:0] plane_shift_value [3:0];

assign plane_shift_value[3] =
	(graph_shift_mode==2'd0) ? plane_ram[3] :
	(graph_shift_mode==2'd1) ? { plane_ram[2][7],plane_ram[2][5],plane_ram[2][3],plane_ram[2][1], plane_ram[3][7],plane_ram[3][5],plane_ram[3][3],plane_ram[3][1] } :
	                           { plane_ram[0][7],plane_ram[0][3],plane_ram[1][7],plane_ram[1][3], plane_ram[2][7],plane_ram[2][3],plane_ram[3][7],plane_ram[3][3] };

assign plane_shift_value[2] =
	(graph_shift_mode==2'd0) ? plane_ram[2] :
	(graph_shift_mode==2'd1) ? { plane_ram[2][6],plane_ram[2][4],plane_ram[2][2],plane_ram[2][0], plane_ram[3][6],plane_ram[3][4],plane_ram[3][2],plane_ram[3][0] } :
	                           { plane_ram[0][6],plane_ram[0][2],plane_ram[1][6],plane_ram[1][2], plane_ram[2][6],plane_ram[2][2],plane_ram[3][6],plane_ram[3][2] };

assign plane_shift_value[1] =
	(graph_shift_mode==2'd0) ? plane_ram[1] :
	(graph_shift_mode==2'd1) ? { plane_ram[0][7],plane_ram[0][5],plane_ram[0][3],plane_ram[0][1], plane_ram[1][7],plane_ram[1][5],plane_ram[1][3],plane_ram[1][1] } :
	                           { plane_ram[0][5],plane_ram[0][1],plane_ram[1][5],plane_ram[1][1], plane_ram[2][5],plane_ram[2][1],plane_ram[3][5],plane_ram[3][1] };

assign plane_shift_value[0] =
	(graph_shift_mode==2'd0) ? plane_ram[0] :
	(graph_shift_mode==2'd1) ? { plane_ram[0][6],plane_ram[0][4],plane_ram[0][2],plane_ram[0][0], plane_ram[1][6],plane_ram[1][4],plane_ram[1][2],plane_ram[1][0] } :
	                           { plane_ram[0][4],plane_ram[0][0],plane_ram[1][4],plane_ram[1][0], plane_ram[2][4],plane_ram[2][0],plane_ram[3][4],plane_ram[3][0] };

reg [7:0] plane_shift [3:0];

integer shift_i;
always @(posedge clk_vga) if (ce_video) begin
	for (shift_i = 0; shift_i < 4; shift_i = shift_i + 1) begin
		if(memory_load_step_b)      plane_shift[shift_i] <= plane_shift_value[shift_i];
		else if(plane_shift_enable) plane_shift[shift_i] <= { plane_shift[shift_i][6:0], 1'b0 };
	end
end

//------------------------------------------------------------------------------

reg [7:0] plane_txt_shift;

wire blink_txt_value;
wire blink_cursor_value;

wire txt_blink_enabled = attrib_blinking && plane_ram[1][7] && blink_txt_value;

wire txt_underline_enable = plane_ram[1][2:0] == 3'b001 && crtc_row_underline == memory_row_scan_reg;

wire txt_cursor_enable =
	~(crtc_cursor_off) &&
	blink_cursor_value &&
	memory_address_reg_final == crtc_address_cursor + { 14'd0, crtc_cursor_skew } &&
	crtc_cursor_row_start <= memory_row_scan_reg && memory_row_scan_reg <= crtc_cursor_row_end;

wire [7:0] plane_txt_shift_value =
	(txt_blink_enabled)                         ? 8'd0 : 
	(txt_underline_enable || txt_cursor_enable) ? 8'hFF : 
	                                              plane_ram_q[2];

always @(posedge clk_vga) if (ce_video) begin
	if(memory_load_step_b) plane_txt_shift <= plane_txt_shift_value;
	else if(plane_shift_enable) plane_txt_shift <= { plane_txt_shift[6:0], 1'b0 };
end

// Monochrome Emulation (e.g. MDA/Hercules): Mode 7 Palette (ET4000)
// 0 = 0/3 = Black
// 8 = 1/3 = Black (??? but should have been dark gray = 1/3 = 18-bit RGB 15h 15h 15h ???)
// 7 = 2/3 = White
// F = 3/3 = High Intensity White
// Note:
// Normal 2/3 text becomes 3/3 intensity when the foreground intensity bit is set.
// Foreground text becomes 1/3 intensity when it's set to 0/3, but only under Reverse Video, not under Non-Display.
wire txt_mono_non_display   = (plane_ram[1][6:4] == 3'b000) && (plane_ram[1][2:0] == 3'b000); // 00h, 08h, 80h, 88h
wire txt_mono_reverse_video = (plane_ram[1][6:4] == 3'b111) && (plane_ram[1][2:0] == 3'b000); // 70h, 78h, F0h, F8h

// In alphanumeric modes bit 3 of the attribute byte can control:
// - Foreground intensity (default)
// - Switch between character maps (when character maps a and b differ)
//
// There seems to be conflicting information about bit 3 controlling both of the above functions simultaneously or
// whether the foreground intensity should be disabled when character map select is active.
//
// Some demo's (e.g. Prehistorik 2 cracktro by Hybrid) rely on both functions to be active simultaneously,
// so this seems to be the more compatible behavior?
`ifdef AO486_VGA_TXT_ATTRIBUTE_BYTE_BIT_3
reg [3:0] txt_foreground;
// When character map select is active the attribute byte bit 3 controls only character map switching and not the foreground intensity.
always @(posedge clk_vga) if (ce_video) if (memory_load_step_b) begin
	if (attrib_mono_emulation) txt_foreground <= { plane_ram[1][3] && ~txt_mono_non_display, {3{ ~txt_mono_non_display && ~txt_mono_reverse_video }} };
	else                       txt_foreground <= { ~char_map_select & plane_ram[1][3], plane_ram[1][2:0] }; // Hybrid cracktro does not show the Hybrid logo
end
`else
reg [3:0] txt_foreground;
// Allow the attribute byte bit 3 to simultaneously control both character map switching and the foreground intensity.
always @(posedge clk_vga) if (ce_video) if (memory_load_step_b) begin
	if (attrib_mono_emulation) txt_foreground <= { plane_ram[1][3] && ~txt_mono_non_display, {3{ ~txt_mono_non_display && ~txt_mono_reverse_video }} };
	else                       txt_foreground <= plane_ram[1][3:0]; // Hybrid cracktro OK
end
`endif

reg [3:0] txt_background;
always @(posedge clk_vga) if (ce_video) if (memory_load_step_b) begin
	if (attrib_mono_emulation) txt_background <= { ~attrib_blinking && plane_ram[1][7] && txt_mono_reverse_video, {3{ txt_mono_reverse_video }} };
	else                       txt_background <= { ~attrib_blinking && plane_ram[1][7], plane_ram[1][6:4] };
end

// Duplicate the 8th dot to the 9th when the 3 most significant bits of the character number are 3'b110 (0xC0-0xDF range).
// The box-drawing characters from 0xB0 to 0xBF are not extended, as they do not point to the right and so do not require extending.
wire txt_line_graphic_char = (plane_ram[0][7:5] == 3'b110);

//------------------------------------------------------------------------------

wire [3:0] pel_input;

reg [3:0] pel_input_last;
always @(posedge clk_vga) if (ce_video) if(plane_shift_enable) pel_input_last <= pel_input;

reg pel_line_graphic_char;
always @(posedge clk_vga) if (ce_video) if(plane_shift_enable) pel_line_graphic_char <= txt_line_graphic_char;

reg [3:0] pel_background;
always @(posedge clk_vga) if (ce_video) if(plane_shift_enable) pel_background <= txt_background;

assign pel_input =
	(plane_shift_9dot && ((attrib_9bit_same_as_8bit && pel_line_graphic_char) || txt_underline_enable))?   pel_input_last :
	(plane_shift_9dot)?                                                                                    pel_background :

	(attrib_graphic_mode)?  { plane_shift[3][7], plane_shift[2][7], plane_shift[1][7], plane_shift[0][7] } :
	(plane_txt_shift[7])?   txt_foreground :
	                        txt_background;

//------------------------------------------------------------------------------

wire [3:0] pel_after_enable = attrib_mask & pel_input;

//APA blinking logic (undocumented)
wire [3:0] pel_after_blink =
	(attrib_graphic_mode && attrib_blinking && blink_txt_value)?    { 1'b1, pel_after_enable[2:0] } :
	(attrib_graphic_mode && attrib_blinking)?                       pel_after_enable ^ 4'b1000 :
	                                                                pel_after_enable;

reg [39:0] pel_shift_reg;
always @(posedge clk_vga) if (ce_video) if(plane_shift_enable) pel_shift_reg <= { 4'd0, pel_after_blink, pel_shift_reg[35:4] };

wire [7:0] pel_after_panning = pel_shift_reg[memory_panning_reg[3] ? 0 : 4*(memory_panning_reg+4'd1) +: 8];

reg plane_shift_enable_last;
always @(posedge clk_vga) if (ce_video) plane_shift_enable_last <= plane_shift_enable;

reg pel_color_8bit_cnt;
always @(posedge clk_vga) if (ce_video) begin
	if(plane_shift_enable && ~plane_shift_enable_last)  pel_color_8bit_cnt <= 1'b0;
	else                                                pel_color_8bit_cnt <= ~pel_color_8bit_cnt;
end

reg [7:0] pel_color_8bit_buffer;
always @(posedge clk_vga) if (ce_video) begin
	if(pel_color_8bit_cnt) pel_color_8bit_buffer <= pel_after_panning;
end
//------------------------------------------------------------------------------

reg vgareg_blank;
reg vgaprep_not_displaying;

wire [5:0] pel_palette;
wire [5:0] host_palette_q;

dpram_difclk #(4,6,4,6) internal_palette_ram
(
	.clk_a          (clk_sys),
	.address_a      (attrib_io_index[3:0]),
	.data_a         (io_writedata[5:0]),
	.wren_a         (attrib_io_write && attrib_io_index < 5'h10 && ~attrib_pas),
	.q_a            (host_palette_q),

	.clk_b          (clk_vga),
	// Not gated with the blanking. vgareg_blank is the blanking one dot late: when the horizontal
	// blanking ends in the character right before the picture, with no border character between
	// them, the look-up of the first picture dot was skipped and the dot kept the border colour.
	// The output is forced to black during blanking where vga_r/g/b are registered.
	.enable_b       (ce_video && attrib_pas && ~seq_screen_disable),
	.address_b      (pel_after_panning[3:0]),
	.q_b            (pel_palette)
);

// Attribute Controller - Register 14h - Color Select
// --------------------------------------------------
// Source: dosbox-x - vga_attr.cpp
`ifdef AO486_VGA_COLOR_SELECT
// Normal VGA/SVGA behavior:
// - Ignore color select in 256-color mode entirely.
// - Otherwise, if attrib_color_bit5_4_enable is enabled, replace bits 5-4 with bits 1-0 of color select.
// - Always replace bits 7-6 with bits 3-2 of color select.
wire [7:0] pel_color_index = 
	(attrib_pelclock_div2) ? { pel_color_8bit_buffer[3:0], pel_color_8bit_buffer[7:4] } : // 256-color
	                         { attrib_color_bit7_6_value, attrib_color_bit5_4_enable ? attrib_color_bit5_4_value : pel_palette[5:4], pel_palette[3:0] }; // internal palette
`else
// Tseng ET4000AX behavior (according to how COPPER.EXE treats the hardware) and according to real hardware:
// - If attrib_color_bit5_4_enable is enabled, replace bits 7-4 of the
//   color index with the entire color select register. COPPER.EXE line fading
//   tricks will not work correctly otherwise.
// - If attrib_color_bit5_4_enable is not enabled, then do not apply any Color Select register bits.
//   This is contrary to standard VGA behavior that would always apply Color
//   Select bits 3-2 to index bits 7-6 in any mode other than 256-color mode.
wire [7:0] pel_color_index = 
	(attrib_pelclock_div2) ? { attrib_color_bit5_4_enable ? { attrib_color_bit7_6_value, attrib_color_bit5_4_value } : pel_color_8bit_buffer[3:0], pel_color_8bit_buffer[7:4] } : // 256-color
	                         { attrib_color_bit5_4_enable ? { attrib_color_bit7_6_value, attrib_color_bit5_4_value } : { 2'b0, pel_palette[5:4] }, pel_palette[3:0] }; // internal palette
`endif

wire [7:0] pel_dac_index = 
	(vgaprep_not_displaying) ? attrib_color_overscan :
	(~attrib_pas)            ? 8'h00 : // 0 according to Intel documentation, attrib_color_overscan according to ET4000 documentation?
	                           pel_color_index;

//------------------------------------------------------------------------------ dac

wire [17:0] dac_color;
wire [17:0] dac_read_q;

dpram_difclk #(8,18,8,18) dac_ram
(
	.clk_a          (clk_sys),
	.address_a      (dac_is_read? dac_read_index : dac_write_index),
	.data_a         ({ dac_write_buffer, io_writedata[5:0] }),
	.wren_a         (io_c_write && io_address == 4'h9 && dac_cnt == 2'd2),
	.q_a            (dac_read_q),

	.clk_b          (clk_vga),
	.enable_b       (ce_video && ~seq_screen_disable), // not gated with the blanking: see internal_palette_ram
	.address_b      (pel_dac_index),
	.q_b            (dac_color)
);

always @(posedge clk_sys) begin
	vga_pal_d  <= { dac_write_buffer, io_writedata[5:0] };
	vga_pal_a  <= dac_write_index;
	vga_pal_we <= io_c_write && io_address == 4'h9 && dac_cnt == 2'd2;
end

//------------------------------------------------------------------------------ host io read

always @(posedge clk_sys) begin
	io_readdata <= host_io_read_wire;
	if(io_c_read_valid) begin
		if(io_address == 4'h1 && attrib_io_index <= 5'hF) io_readdata <= host_palette_q;
		if(io_address == 4'h9 && ~dac_is_read)            io_readdata <= 8'h3F;
		if(io_address == 4'h9 && dac_cnt == 2'd0)         io_readdata <= dac_read_q[17:12];
		if(io_address == 4'h9 && dac_cnt == 2'd1)         io_readdata <= dac_read_q[11:6];
		if(io_address == 4'h9 && dac_cnt == 2'd2)         io_readdata <= dac_read_q[5:0];
	end
end

//------------------------------------------------------------------------------ sequencer

wire vertical_doublescan = crtc_vertical_doublescan || crtc_row_max == 1'd1;

// VGA
localparam [2:0] VGA_H_TOTAL_EXTRA = 3'd4; // +5 = +4 zero-based
localparam [0:0] VGA_V_TOTAL_EXTRA = 1'd1; // +2 = +1 zero-based

reg  [3:0] dot_cnt;
reg  [8:0] horiz_cnt;
reg [10:0] vert_cnt;

wire  [8:0] horiz_total    = crtc_horizontal_total + VGA_H_TOTAL_EXTRA;
wire [10:0] vert_total     = crtc_vertical_total   + VGA_V_TOTAL_EXTRA;

wire hde = horiz_cnt < crtc_horizontal_display_size;
wire vde = vert_cnt <= crtc_vertical_display_size;

wire hbs = horiz_cnt      == crtc_horizontal_blanking_start;
wire hbe = horiz_cnt[5:0] == crtc_horizontal_blanking_end;
wire vbs = vert_cnt       == crtc_vertical_blanking_start;
wire vbe = vert_cnt[7:0]  == crtc_vertical_blanking_end;
wire hss = horiz_cnt      == crtc_horizontal_retrace_start + crtc_horizontal_retrace_skew;
wire hse = horiz_cnt[4:0] == crtc_horizontal_retrace_end + crtc_horizontal_retrace_skew;
wire vss = vert_cnt       == crtc_vertical_retrace_start;
wire vse = vert_cnt[3:0]  == crtc_vertical_retrace_end;

wire horiz_2nd_to_last_cnt = (horiz_cnt == horiz_total - 1'd1);
wire horiz_last_cnt        = (horiz_cnt == horiz_total);
wire vert_first_cnt        = (vert_cnt  == 11'd0);
wire vert_last_cnt         = (vert_cnt  == vert_total);

reg dot_cnt_div;
always @(posedge clk_vga) if (ce_video) dot_cnt_div <= ~(dot_cnt_div);

wire dot_cnt_enable = ~(seq_dotclock_divided) || dot_cnt_div;

//wire character_last_dot = dot_cnt_enable && dot_cnt == (seq_8dot_char ? 4'd7 : 4'd8);
wire character_last_dot = dot_cnt_enable && dot_cnt == { ~seq_8dot_char, {3{seq_8dot_char}} };

// dot_cnt (the dot counter) is clocked by dot_cnt_enable
always @(posedge clk_vga) if (ce_video) begin
	if (dot_cnt_enable) begin
		if (character_last_dot)   dot_cnt <= 4'd0;
		else                      dot_cnt <= dot_cnt + 1'd1;
	end
end

// horiz_cnt (the character counter) is clocked by character_last_dot
always @(posedge clk_vga) if (ce_video) begin
	if (character_last_dot) begin
		if (horiz_last_cnt)       horiz_cnt <= 9'd0;
		else                      horiz_cnt <= horiz_cnt + 1'd1;
	end
end

// vert_cnt (the scanline counter) is clocked by HSYNC
always @(posedge clk_vga) if (ce_video) begin
	if (character_last_dot && hss) begin
		if (vert_last_cnt)        vert_cnt <= 11'd0;
		else                      vert_cnt <= vert_cnt + 1'd1;
	end
end

//------------------------------------------------------------------------------ dot memory load

// Horizontally offset -2 characters to prime the pipeline and add +1 extra character to accommodate horizontal panning
//localparam [1:0] PREFETCH_OFFSET    = 2'd2; // amount of horizontal characters needed to prime the pipeline before active display ouput starts
//localparam       EXTRA_PANNING_CHAR = 1'd1; // amount of horizontal characters needed extra at the end of each line to accommodate possible panning
//wire horiz_line_fetch = (horiz_total - PREFETCH_OFFSET < horiz_cnt) || (horiz_cnt <= crtc_horizontal_display_size - PREFETCH_OFFSET + EXTRA_PANNING_CHAR);
//wire horiz_line_fetch = (horiz_total - PREFETCH_OFFSET < horiz_cnt) || (horiz_cnt < crtc_horizontal_display_size);
//wire horiz_line_fetch = (horiz_total - PREFETCH_OFFSET < horiz_cnt) || hde;
wire horiz_line_fetch = horiz_2nd_to_last_cnt || horiz_last_cnt || hde;
wire vert_frame_fetch = vde;

//reg dot_memory_load_dot_cnt;
//always @(posedge clk_vga) if (ce_video) begin
//	//dot_memory_load_dot_cnt <= (  seq_8dot_char  && ~(seq_dotclock_divided) &&   dot_cnt_enable  && dot_cnt == 4'd1) || // dot_cnt == 4'b0001   e.g. mode 03 or mode 13
//	//                           (  seq_8dot_char  &&   seq_dotclock_divided  && ~(dot_cnt_enable) && dot_cnt == 4'd5) || // dot_cnt == 4'b0101   e.g. mode 0d
//	//                           (~(seq_8dot_char) && ~(seq_dotclock_divided) &&   dot_cnt_enable  && dot_cnt == 4'd2) || // dot_cnt == 4'b0010   e.g. mode 07
//	//                           (~(seq_8dot_char) &&   seq_dotclock_divided  && ~(dot_cnt_enable) && dot_cnt == 4'd6);   // dot_cnt == 4'b0110   e.g. mode 00_400
//	dot_memory_load_dot_cnt <= (seq_dotclock_divided ^ dot_cnt_enable) && dot_cnt == { 1'b0, seq_dotclock_divided, ~seq_8dot_char, seq_8dot_char };
//end

//wire dot_memory_load_dot_cnt = 
//	(  seq_8dot_char  && ~(seq_dotclock_divided) && dot_cnt_enable && dot_cnt == 4'd2) || // dot_cnt == 4'b0010   e.g. mode 03 or mode 13
//	(  seq_8dot_char  &&   seq_dotclock_divided  && dot_cnt_enable && dot_cnt == 4'd5) || // dot_cnt == 4'b0101   e.g. mode 0d
//	(~(seq_8dot_char) && ~(seq_dotclock_divided) && dot_cnt_enable && dot_cnt == 4'd3) || // dot_cnt == 4'b0011   e.g. mode 07
//	(~(seq_8dot_char) &&   seq_dotclock_divided  && dot_cnt_enable && dot_cnt == 4'd6);   // dot_cnt == 4'b0110   e.g. mode 00_400
wire dot_memory_load_dot_cnt = dot_cnt_enable && dot_cnt == { 1'b0, seq_dotclock_divided, ~(seq_8dot_char & seq_dotclock_divided), seq_8dot_char ~^ seq_dotclock_divided };

assign dot_memory_load_active                = horiz_line_fetch && vert_frame_fetch;
assign dot_memory_load                       = dot_memory_load_dot_cnt && dot_memory_load_active;
assign dot_memory_load_first_in_line         = dot_memory_load_dot_cnt && horiz_2nd_to_last_cnt && vde;
assign dot_memory_load_first_in_frame        = dot_memory_load_first_in_line && vert_first_cnt;
assign dot_memory_load_first_in_line_matched = dot_memory_load_first_in_line && (
	// svga_et4000: when vertical line doubling is active use aligned line compare
	vert_cnt == crtc_line_compare + (~vertical_doublescan || crtc_line_compare[0])
);

//------------------------------------------------------------------------------ blink rate

reg [5:0] blink_cnt;
always @(posedge clk_vga) if (ce_video) if (dot_memory_load_vertical_retrace_end) blink_cnt <= blink_cnt + 6'd1;

assign blink_txt_value    = blink_cnt[5]; // = VSYNC rate divided by 32
assign blink_cursor_value = blink_cnt[4]; // = VSYNC rate divided by 16

//------------------------------------------------------------------------------ vga timing signals

//reg vgaprep_dot_timing;
//always @(posedge clk_vga) if (ce_video) begin
//	//vgaprep_dot_timing <= (  seq_8dot_char  && ~(seq_dotclock_divided) && dot_cnt_enable && dot_cnt == 4'd5) || // dot_cnt == 4'b0101   e.g. mode 03 or mode 13
//	//                      (  seq_8dot_char  &&   seq_dotclock_divided  && dot_cnt_enable && dot_cnt == 4'd6) || // dot_cnt == 4'b0110   e.g. mode 0d
//	//                      (~(seq_8dot_char) && ~(seq_dotclock_divided) && dot_cnt_enable && dot_cnt == 4'd6) || // dot_cnt == 4'b0110   e.g. mode 07
//	//                      (~(seq_8dot_char) &&   seq_dotclock_divided  && dot_cnt_enable && dot_cnt == 4'd7);   // dot_cnt == 4'b0111   e.g. mode 00_400
//	vgaprep_dot_timing <= dot_cnt_enable && dot_cnt == { 2'b01, ~seq_8dot_char | seq_dotclock_divided, seq_8dot_char ^ seq_dotclock_divided };
//end

//wire vgaprep_dot_timing = 
//	(  seq_8dot_char  && ~(seq_dotclock_divided) &&   dot_cnt_enable  && dot_cnt == 4'd6) || // dot_cnt == 4'b0110   e.g. mode 03 or mode 13
//	(  seq_8dot_char  &&   seq_dotclock_divided  && ~(dot_cnt_enable) && dot_cnt == 4'd7) || // dot_cnt == 4'b0111   e.g. mode 0d
//	(~(seq_8dot_char) && ~(seq_dotclock_divided) &&   dot_cnt_enable  && dot_cnt == 4'd7) || // dot_cnt == 4'b0111   e.g. mode 07
//	(~(seq_8dot_char) &&   seq_dotclock_divided  && ~(dot_cnt_enable) && dot_cnt == 4'd8);   // dot_cnt == 4'b1000   e.g. mode 00_400
wire vgaprep_dot_timing = (seq_dotclock_divided ^ dot_cnt_enable) && dot_cnt == { ~seq_8dot_char & seq_dotclock_divided, {2{seq_8dot_char | ~seq_dotclock_divided}}, seq_8dot_char ~^ seq_dotclock_divided };

// Split blanking into non-wraparound and wraparound blanking to be able to present top blanking as active display to the scaler

// Horizontal Blanking (Excluding Blanking Wraparound)
reg vgaprep_horiz_blank_no_wraparound;
always @(posedge clk_vga) if (ce_video) begin
	if (vgaprep_dot_timing) begin
		if      (hbs)                                                            vgaprep_horiz_blank_no_wraparound <= 1'b1;
		else if ((hbe || horiz_last_cnt) && vgaprep_horiz_blank_no_wraparound)   vgaprep_horiz_blank_no_wraparound <= 1'b0;
	end
end

// Horizontal Blanking Wraparound (when hbe happens in the next line (blanking characters at the left side of the next line))
reg vgaprep_horiz_blank_wraparound;
always @(posedge clk_vga) if (ce_video) begin
	if (vgaprep_dot_timing) begin
		if      (~hbe && vgaprep_horiz_blank_no_wraparound && horiz_last_cnt)    vgaprep_horiz_blank_wraparound <= 1'b1;
		else if ( hbe && vgaprep_horiz_blank_wraparound)                         vgaprep_horiz_blank_wraparound <= 1'b0;
	end
end

reg [8:0] horiz_overscan_left;
always @(posedge clk_vga) if (ce_video) begin
	if (vgaprep_dot_timing) begin
		if (hbe && vgaprep_horiz_blank_no_wraparound && horiz_cnt < horiz_total) horiz_overscan_left <= horiz_total - horiz_cnt;
		else if   (vgaprep_horiz_blank_no_wraparound && horiz_last_cnt)          horiz_overscan_left <= 9'd0;
	end
end

// Vertical Blanking (Excluding Blanking Wraparound)
reg vgaprep_vert_blank_no_wraparound;
always @(posedge clk_vga) if (ce_video) begin
	if (vgaprep_dot_timing) if (hss) begin
		if      (vbs)                                                            vgaprep_vert_blank_no_wraparound <= 1'b1;
		else if ((vbe || vert_last_cnt) && vgaprep_vert_blank_no_wraparound)     vgaprep_vert_blank_no_wraparound <= 1'b0;
	end
end

// Vertical Blanking Wraparound (when vbe happens in the next frame (blanking lines at the top of the next frame))
reg vgaprep_vert_blank_wraparound;
always @(posedge clk_vga) if (ce_video) begin
	if (vgaprep_dot_timing) if (hss) begin
		if      (~vbe && vgaprep_vert_blank_no_wraparound && vert_last_cnt)      vgaprep_vert_blank_wraparound <= 1'b1;
		else if ( vbe && vgaprep_vert_blank_wraparound)                          vgaprep_vert_blank_wraparound <= 1'b0;
	end
end

reg [10:0] vert_overscan_top;
always @(posedge clk_vga) if (ce_video) begin
	if (vgaprep_dot_timing) begin
		if (vbe && vgaprep_vert_blank_no_wraparound && vert_cnt < vert_total)    vert_overscan_top <= vert_total - vert_cnt;
		else if   (vgaprep_vert_blank_no_wraparound && vert_last_cnt)            vert_overscan_top <= 11'd0;
	end
end

wire vgaprep_blank_no_wraparound = vgaprep_horiz_blank_no_wraparound || vgaprep_vert_blank_no_wraparound;
wire vgaprep_blank_wraparound    = vgaprep_horiz_blank_wraparound    || vgaprep_vert_blank_wraparound;
//wire vgaprep_horiz_blank = vgaprep_horiz_blank_no_wraparound || vgaprep_horiz_blank_wraparound;
wire vgaprep_vert_blank  = vgaprep_vert_blank_no_wraparound  || vgaprep_vert_blank_wraparound;
wire vgaprep_blank = vgaprep_blank_no_wraparound || vgaprep_blank_wraparound;

// Horizontal Sync
reg vgaprep_horiz_sync;
always @(posedge clk_vga) if (ce_video) begin
	if (vgaprep_dot_timing) begin
		if      (hss)                          vgaprep_horiz_sync <= 1'b1;
		else if (hse && vgaprep_horiz_sync)    vgaprep_horiz_sync <= 1'b0;
		//else if (hbe && vgaprep_horiz_sync)    vgaprep_horiz_sync <= 1'b0; // also end horizontal sync at horizontal blanking end?
	end
end

// Prevent an extra vsync pulse within a frame to work around an observed
// Earthworm Jim 2 issue.
//
// Earthworm Jim 2 configures the VGA for 60 Hz, then measures the time between
// vsync pulses (about 16.66 ms per frame). If the VGA setup occurs during
// vsync and the new crtc_vertical_retrace_start value is higher than the
// current value, an extra vsync pulse can occur during that frame.
//
// The extra pulse can make the first measured frame time fall outside the
// game's accepted range: 14.25 ms (70.175 Hz) to 22.222 ms (45 Hz). If any
// measurement is out of range, the game falls back to PIT channel 2 instead
// of using the default PIT channel 0 for tasks such as joystick handling.
//
// Suppressing the possible extra pulse makes the first measured frame time
// longer than the target of about 16.66 ms, but keeps it within the accepted
// range and prevents the game from switching to PIT channel 2.
//
// Workaround:
// Starting the game with the -f command-line option bypasses the frame-time
// measurements and uses predefined minimum and maximum PIT-count values. This
// option also forces the game to use PIT channel 0.
//
reg frame_vsync_occurred;
always @(posedge clk_vga) if (ce_video) begin
	if (vgaprep_dot_timing) if (hss) begin
		if      (vss)                          frame_vsync_occurred <= 1'b1;
		else if (vert_last_cnt)                frame_vsync_occurred <= 1'b0;
	end
end

// Vertical Sync
reg vgaprep_vert_sync;
always @(posedge clk_vga) if (ce_video) begin
	if (vgaprep_dot_timing) if (hss) begin
		if      (vss && ~frame_vsync_occurred) vgaprep_vert_sync <= 1'b1;   // allow only one vsync pulse per frame
		else if (vse && vgaprep_vert_sync)     vgaprep_vert_sync <= 1'b0;
		//else if (vbe && vgaprep_vert_sync)     vgaprep_vert_sync <= 1'b0; // also end vertical sync at vertical blanking end?
	end
end

// Display Enabled
always @(posedge clk_vga) if (ce_video) begin
	if (vgaprep_dot_timing) begin
		if ((horiz_last_cnt || hde) && vde)    vgaprep_not_displaying <= 1'b0;
		else                                   vgaprep_not_displaying <= 1'b1;
	end
end

//------------------------------------------------------------------------------ Pulse: VBS, VSS, VSE

// Input Status 1 Register - bit 0
assign host_io_not_displaying   = vgaprep_not_displaying || vgaprep_blank; // 0=active_display, 1=(overscan||blank||sync)
// Input Status 1 Register - bit 3
assign host_io_vertical_retrace = vgaprep_vert_sync;

reg vgaprep_vert_blank_last;
always @(posedge clk_vga) if (ce_video) vgaprep_vert_blank_last <= vgaprep_vert_blank;
reg host_io_vertical_retrace_last;
always @(posedge clk_vga) if (ce_video) host_io_vertical_retrace_last <= host_io_vertical_retrace;

assign dot_memory_load_vertical_blank_start   = vgaprep_vert_blank && ~(vgaprep_vert_blank_last);
assign dot_memory_load_vertical_retrace_start = host_io_vertical_retrace && ~(host_io_vertical_retrace_last);
assign dot_memory_load_vertical_retrace_end   = ~(host_io_vertical_retrace) && host_io_vertical_retrace_last;

//------------------------------------------------------------------------------ vga output

wire hide_overscan = ~vga_border;

always @(posedge clk_vga) if (ce_video) vgareg_blank <= vgaprep_blank; // blanking gates DAC

reg vgareg_blank_n;
always @(posedge clk_vga) if (ce_video) vgareg_blank_n <= ~(vgaprep_blank_no_wraparound || (hide_overscan && vgaprep_not_displaying)); // omit blanking wraparound to show top blanking as active display
always @(posedge clk_vga) if (ce_video) vga_blank_n <= vgareg_blank_n;

reg vgareg_horiz_sync;
always @(posedge clk_vga) if (ce_video) vgareg_horiz_sync <= (vgaprep_horiz_sync && crtc_timing_enable)? ~(general_hsync) : general_hsync;
always @(posedge clk_vga) if (ce_video) vga_horiz_sync <= vgareg_horiz_sync;

reg vgareg_vert_sync;
always @(posedge clk_vga) if (ce_video) vgareg_vert_sync <= (vgaprep_vert_sync && crtc_timing_enable)? ~(general_vsync) : general_vsync;
always @(posedge clk_vga) if (ce_video) vga_vert_sync <= vgareg_vert_sync;

always @(posedge clk_vga) if (ce_video) begin
	vga_r <= (~seq_async_reset_n || ~seq_sync_reset_n || seq_screen_disable || vgareg_blank) ? 8'd0 : { dac_color[17:12], dac_color[17:16] };
	vga_g <= (~seq_async_reset_n || ~seq_sync_reset_n || seq_screen_disable || vgareg_blank) ? 8'd0 : { dac_color[11:6],  dac_color[11:10] };
	vga_b <= (~seq_async_reset_n || ~seq_sync_reset_n || seq_screen_disable || vgareg_blank) ? 8'd0 : { dac_color[5:0],   dac_color[5:4]   };
end

//------------------------------------------------------------------------------

reg ce_div3;
always @(posedge clk_vga) begin
	reg [1:0] cnt;
	reg old_hs;

	if(ce_video) begin
		ce_div3 <= 0;
		cnt <= cnt + 1'd1;
		if(cnt >= 2) begin
			cnt <= 0;
			ce_div3 <= 1;
		end
		old_hs <= vga_horiz_sync;
		if(~old_hs & vga_horiz_sync) cnt <= 0;
	end
end

// Using the ce_video_reg register and dot_cnt_div instead of dot_cnt_enable fixes spikes in the vga_ce signal.
reg ce_video_reg;
always @(posedge clk_vga) ce_video_reg <= ce_video;

assign vga_ce = ce_video_reg & (
	(vga_flags[1:0] == 3) ? ce_div3 : 
	                        ~vga_lores | (                                                                                     // when in vga_lores mode (not 4x mode)...
	                                        ~(vertical_doublescan & vert_cnt[0]) &                                             // undo vertical doublescan when active (omits odd lines)
	                                        (attrib_pelclock_div2 ? pel_color_8bit_cnt : ~seq_dotclock_divided | ~dot_cnt_div) // undo horizontal pixel doubling when active (omits doubled pixels)
	                                     )
);

//------------------------------------------------------------------------------

always @(posedge clk_sys) begin
	vga_rd_seg     <= seg_rd;
	vga_wr_seg     <= seg_wr;
	vga_start_addr <= crtc_address_start;
	vga_width      <= hide_overscan ? ((crtc_horizontal_display_size <= crtc_horizontal_blanking_start) ? crtc_horizontal_display_size + 1'd1 : crtc_horizontal_blanking_start + 1'd1)
	                                : crtc_horizontal_blanking_start + 1'd1 + horiz_overscan_left;
	vga_stride     <= crtc_address_offset;
	vga_height     <= hide_overscan ? ((crtc_vertical_display_size <= crtc_vertical_blanking_start) ? crtc_vertical_display_size + 1'd1 : crtc_vertical_blanking_start + 1'd1)
	                                : crtc_vertical_blanking_start + 1'd1 + vert_overscan_top;
	vga_flags      <= { vertical_doublescan,                        // vga_flags[3]   = vertical doublescan
	                    attrib_pelclock_div2,                       // vga_flags[2]   = 256-color
	                                                                // vga_flags[1:0] = color bit depth
	                    ~attrib_reg16[7] ?                 2'b00 :  // NOT Bypass internal palette (disables fb_en)
	                    (attrib_reg16[5:4] == 2) ?         2'b10 :  // 16bpp
	                    (crtc_reg37[7] && crtc_reg37[5]) ? 2'b11 :  // 24bpp
	                                                       2'b01 }; //  8bpp
	vga_off        <= 1'd0;
end

//------------------------------------------------------------------------------

endmodule
