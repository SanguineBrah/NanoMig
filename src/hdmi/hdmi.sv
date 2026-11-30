// Implementation of HDMI Spec v1.4a
// By Sameer Puri https://github.com/sameer

// The original hdmi.sv generated its own timing completely independent.
// This version synchronizes to an external sync signal which is expected to
// have exactly half the horizontal refresh rate.

module hdmi 
#(
    // The IT content bit indicates that image samples are generated in an ad-hoc
    // manner (e.g. directly from values in a framebuffer, as by a PC video
    // card) and therefore aren't suitable for filtering or analog
    // reconstruction.  This is probably what you want if you treat pixels
    // as "squares".  If you generate a properly bandlimited signal or obtain
    // one from elsewhere (e.g. a camera), this can be turned off.
    //
    // This flag also tends to cause receivers to treat RGB values as full
    // range (0-255).
    parameter bit IT_CONTENT = 1'b1,

    // A true HDMI signal sends auxiliary data (i.e. audio, preambles) which prevents it from being parsed by DVI signal sinks.
    // HDMI signal sinks are fortunately backwards-compatible with DVI signals.
    // Enable this flag if the output should be a DVI signal. You might want to do this to reduce resource usage or if you're only outputting video.
    parameter bit DVI_OUTPUT = 1'b0,

    // **All parameters below matter ONLY IF you plan on sending auxiliary data (DVI_OUTPUT == 1'b0)**

    // As specified in Section 7.3, the minimal audio requirements are met: 16-bit or more L-PCM audio at 32 kHz, 44.1 kHz, or 48 kHz.
    // See Table 7-4 or README.md for an enumeration of sampling frequencies supported by HDMI.
    // Note that sinks may not support rates above 48 kHz.
    parameter int AUDIO_RATE = 44100,

    // Defaults to 16-bit audio, the minmimum supported by HDMI sinks. Can be anywhere from 16-bit to 24-bit.
    parameter int AUDIO_BIT_WIDTH = 16,

    // Some HDMI sinks will show the source product description below to users (i.e. in a list of inputs instead of HDMI 1, HDMI 2, etc.).
    // If you care about this, change it below.
    parameter bit [8*8-1:0] VENDOR_NAME = {"Unknown", 8'd0}, // Must be 8 bytes null-padded 7-bit ASCII
    parameter bit [8*16-1:0] PRODUCT_DESCRIPTION = {"FPGA", 96'd0}, // Must be 16 bytes null-padded 7-bit ASCII
    parameter bit [7:0] SOURCE_DEVICE_INFORMATION = 8'h00 // See README.md or CTA-861-G for the list of valid codes
)
(
    input logic 		      clk_pixel_x5,
    input logic 		      clk_pixel,
    input logic 		      clk_audio,

    input logic                       pal_mode,    // 1 for pal timing
    input logic [1:0]                 screen,      // 0 std, 1 overscan, 2 for some jailbars
    input logic                       short_frame, // 1 if short frame has been detected
    input logic                       interlace,   // 1 if interlace has been detected
    // synchronous reset back to 0,0
    input logic 		      reset,
    input logic [23:0] 		      rgb, 
    input logic [AUDIO_BIT_WIDTH-1:0] audio_sample_word [1:0],

    // These outputs go to your HDMI port
`ifdef TMDS_BY_LOGIC
    output logic [5:0] tmds,       // 6+2 pins/pmod used for hdmi
    output logic [1:0] tmds_clock
`else
   // These outputs go to your HDMI port
    output logic [2:0] tmds,
    output logic tmds_clock
`endif    
);

localparam int NUM_CHANNELS = 3;
logic hsync;
logic vsync;

logic [1:0] invert;

// Video timing. The thresholds further below are derived from these constants.
localparam integer H_FRAME_W  = 908;                // frame width, all modes
localparam integer H_SCREEN_N = 720, H_HS_LEN_N = 72; // normal
localparam integer H_SCREEN_O = 768, H_HS_LEN_O = 72; // overscan
localparam integer H_SCREEN_W = 832, H_HS_LEN_W = 48; // wide
localparam integer H_HS_START = 24;
localparam integer V_FRAME_P = 626, V_SCREEN_P = 576; // PAL
localparam integer V_FRAME_N = 526, V_SCREEN_N = 480; // NTSC
localparam integer V_VS_START = 5, V_VS_LEN = 5;

// PAL/NTSC               start     frame                screen              s_start              s_len
wire [54:0] htiming0n = { 11'd0,   11'(H_FRAME_W), 11'(H_SCREEN_N), 11'(H_HS_START), 11'(H_HS_LEN_N) }; // normal
wire [54:0] htiming0o = { 11'd0,   11'(H_FRAME_W), 11'(H_SCREEN_O), 11'(H_HS_START), 11'(H_HS_LEN_O) }; // overscan
wire [54:0] htiming0w = { 11'd0,   11'(H_FRAME_W), 11'(H_SCREEN_W), 11'(H_HS_START), 11'(H_HS_LEN_W) }; // wide
wire [39:0] vtiming0  = {          10'(V_FRAME_P), 10'(V_SCREEN_P), 10'(V_VS_START), 10'(V_VS_LEN) }; // PAL
wire [39:0] vtiming1  = {          10'(V_FRAME_N), 10'(V_SCREEN_N), 10'(V_VS_START), 10'(V_VS_LEN) }; // NTSC
wire [7:0] cea0 = 8'd17; // CEA is HDMI mode in group 1
wire [7:0] cea1 = 8'd2;

wire [54:0] htiming0 = 
	    (screen==2'd2)?htiming0w:
	    (screen==2'd1)?htiming0o:
	    htiming0n;   
   
wire [102:0]  timing = pal_mode?{  htiming0, vtiming0, cea0 }:
                                {  htiming0, vtiming1, cea1 };

// demux timing parameters   
wire [10:0] start_x           = timing[102:92];

wire [10:0] frame_width       = timing[91:81];
wire [10:0] screen_width      = timing[80:70];
wire [10:0] hsync_pulse_start = timing[69:59];
wire [10:0] hsync_pulse_size  = timing[58:48];

// if we have a short frame, then the scandoubler outputs two lines less
// if amiga outputs interlaced video, then the scandoubler outputs one line
// less resulting in an odd overall frame height
wire [9:0] frame_height       = timing[47:38] - (short_frame ? 10'd2 : 10'd0) - (interlace ? 10'd1 : 10'd0);
wire [9:0] screen_height      = timing[37:28];
wire [9:0] vsync_pulse_start  = timing[27:18];
wire [9:0] vsync_pulse_size   = timing[17: 8];

wire [7:0] cea                = timing[7:0]; 
   
assign invert = 2'b11;

// The timing values above are muxes of constants. Comparing cx/cy against
// expressions like screen_width + hsync_pulse_start would build runtime adders
// behind those muxes, so all thresholds are instead selected from per-mode
// constants that are folded at elaboration time. Each value is exactly the
// expression it replaces (see the comment next to it).
function automatic [10:0] h_const(input [1:0] scr, input integer n, input integer o, input integer w);
    h_const = (scr == 2'd2) ? 11'(w) : (scr == 2'd1) ? 11'(o) : 11'(n);
endfunction
function automatic [9:0] v_const(input pal, input integer p, input integer n);
    v_const = pal ? 10'(p) : 10'(n);
endfunction

// screen_width + hsync_pulse_start (+ hsync_pulse_size)
wire [10:0] h_hsync_start = h_const(screen, H_SCREEN_N+H_HS_START, H_SCREEN_O+H_HS_START, H_SCREEN_W+H_HS_START);
wire [10:0] h_hsync_end   = h_const(screen, H_SCREEN_N+H_HS_START+H_HS_LEN_N, H_SCREEN_O+H_HS_START+H_HS_LEN_O, H_SCREEN_W+H_HS_START+H_HS_LEN_W);
// screen_height + vsync_pulse_start (+ vsync_pulse_size), with and without - 1
wire [9:0] v_vsync_start    = v_const(pal_mode, V_SCREEN_P+V_VS_START,   V_SCREEN_N+V_VS_START);
wire [9:0] v_vsync_end      = v_const(pal_mode, V_SCREEN_P+V_VS_START+V_VS_LEN, V_SCREEN_N+V_VS_START+V_VS_LEN);
wire [9:0] v_vsync_start_m1 = v_const(pal_mode, V_SCREEN_P+V_VS_START-1,   V_SCREEN_N+V_VS_START-1);
wire [9:0] v_vsync_end_m1   = v_const(pal_mode, V_SCREEN_P+V_VS_START+V_VS_LEN-1, V_SCREEN_N+V_VS_START+V_VS_LEN-1);
// screen_height - 1
wire [9:0] v_screen_m1 = v_const(pal_mode, V_SCREEN_P-1, V_SCREEN_N-1);
// screen_width - 1
wire [10:0] h_screen_m1 = h_const(screen, H_SCREEN_N-1, H_SCREEN_O-1, H_SCREEN_W-1);
// frame_height - 1, frame_height depends on pal_mode, short_frame and interlace
reg [9:0] v_frame_m1;
always_comb begin
    case ({short_frame, interlace})
        2'b00: v_frame_m1 = v_const(pal_mode, V_FRAME_P-1,     V_FRAME_N-1);
        2'b01: v_frame_m1 = v_const(pal_mode, V_FRAME_P-1-1,   V_FRAME_N-1-1);
        2'b10: v_frame_m1 = v_const(pal_mode, V_FRAME_P-2-1,   V_FRAME_N-2-1);
        2'b11: v_frame_m1 = v_const(pal_mode, V_FRAME_P-2-1-1, V_FRAME_N-2-1-1);
    endcase
end
// frame_width is 908 in all modes
localparam [10:0] H_FRAME = 11'(H_FRAME_W);

reg [10:0] cx;
reg [9:0] cy;

always_comb begin
    hsync <= invert[0] ^ (cx >= h_hsync_start && cx < h_hsync_end);
    // vsync pulses should begin and end at the start of hsync, so special
    // handling is required for the lines on which vsync starts and ends
    if (cy == v_vsync_start_m1)
        vsync <= invert[1] ^ (cx >= h_hsync_start);
    else if (cy == v_vsync_end_m1)
        vsync <= invert[1] ^ (cx < h_hsync_start);
    else
        vsync <= invert[1] ^ (cy >= v_vsync_start && cy < v_vsync_end);
end

localparam real VIDEO_RATE = 32E6;

// Wrap-around pixel position counters indicating the pixel to be generated by the user in THIS clock and sent out in the NEXT clock.
always_ff @(posedge clk_pixel)
begin
    if (reset)
    begin
        cx <= start_x;
        cy <= 10'd0;    // start_y
    end
    else
    begin
        cx <= cx == H_FRAME-1'b1 ? 11'd0 : cx + 1'b1;
        cy <= cx == H_FRAME-1'b1 ? cy == v_frame_m1 ? 10'd0 : cy + 1'b1 : cy;
    end
end

// See Section 5.2
logic video_data_period = 0;
always_ff @(posedge clk_pixel)
begin
    if (reset)
        video_data_period <= 0;
    else
        video_data_period <= cx < screen_width && cy < screen_height;
end

logic [2:0] mode = 3'd1;
logic [23:0] video_data = 24'd0;
logic [5:0] control_data = 6'd0;
logic [11:0] data_island_data = 12'd0;

`ifdef HDMI_TEST_PATTERN
// cx is 11 bits, cy is 10 bits
wire [23:0] rgb_test = { cy[9:6],cx[9:6],  cy[5:0],2'b00,  cx[5:0],2'b00 };
`endif
   
generate
    if (!DVI_OUTPUT)
    begin: true_hdmi_output
        logic video_guard = 1;
        logic video_preamble = 0;
        always_ff @(posedge clk_pixel)
        begin
            if (reset)
            begin
                video_guard <= 1;
                video_preamble <= 0;
            end
            else
            begin
                video_guard <= cx >= H_FRAME - 2 && cx < H_FRAME && (cy == v_frame_m1 || cy < v_screen_m1 /* no VG at end of last line */);
                video_preamble <= cx >= H_FRAME - 10 && cx < H_FRAME - 2 && (cy == v_frame_m1 || cy < v_screen_m1 /* no VP at end of last line */);
            end
        end

        // See Section 5.2.3.1
        // num_packets_alongside = min(18, (frame_width - screen_width - 30) / 32)
        // with frame_width = 908 and screen_width = 720/768/832 this is 4/3/1.
        // The thresholds below assume it is between 1 and 18 in every mode, so
        // the min() and the "> 0" check of the original code are not needed.
        localparam integer NPA_N = (H_FRAME_W - H_SCREEN_N - 30) / 32;
        localparam integer NPA_O = (H_FRAME_W - H_SCREEN_O - 30) / 32;
        localparam integer NPA_W = (H_FRAME_W - H_SCREEN_W - 30) / 32;
        // screen_width + 4/12/14, and the end of the data island
        // screen_width + 14 + num_packets_alongside * 32
        wire [10:0] h_di_preamble = h_const(screen, H_SCREEN_N+4,  H_SCREEN_O+4,  H_SCREEN_W+4);
        wire [10:0] h_di_guard    = h_const(screen, H_SCREEN_N+12, H_SCREEN_O+12, H_SCREEN_W+12);
        wire [10:0] h_di_start    = h_const(screen, H_SCREEN_N+14, H_SCREEN_O+14, H_SCREEN_W+14);
        wire [10:0] h_di_end      = h_const(screen, H_SCREEN_N+14+NPA_N*32, H_SCREEN_O+14+NPA_O*32, H_SCREEN_W+14+NPA_W*32);
        wire [10:0] h_di_end_p2   = h_const(screen, H_SCREEN_N+14+NPA_N*32+2, H_SCREEN_O+14+NPA_O*32+2, H_SCREEN_W+14+NPA_W*32+2);
        // 5'(cx + screen_width + 18) == 0  <=>  cx[4:0] == 5'(-(screen_width + 18))
        wire [4:0] h_pkt_phase = 5'(h_const(screen, -(H_SCREEN_N+18), -(H_SCREEN_O+18), -(H_SCREEN_W+18)));

        logic data_island_period_instantaneous;
        assign data_island_period_instantaneous = cx >= h_di_start && cx < h_di_end;
        logic packet_enable;
        assign packet_enable = data_island_period_instantaneous && cx[4:0] == h_pkt_phase;

        logic data_island_guard = 0;
        logic data_island_preamble = 0;
        logic data_island_period = 0;
        always_ff @(posedge clk_pixel)
        begin
            if (reset)
            begin
                data_island_guard <= 0;
                data_island_preamble <= 0;
                data_island_period <= 0;
            end
            else
            begin
	        data_island_guard <=
                    (cx >= h_di_guard && cx < h_di_start) /* leading guard */ || 
                    (cx >= h_di_end && cx < h_di_end_p2) /* trailing guard */;
                data_island_preamble <= cx >= h_di_preamble && cx < h_di_guard;
                data_island_period <= data_island_period_instantaneous;
            end
        end

        // See Section 5.2.3.4
        logic [23:0] header;
        logic [55:0] sub [3:0];
        logic video_field_end;
        assign video_field_end = cx == h_screen_m1 && cy == v_screen_m1;
        logic [4:0] packet_pixel_counter;
        packet_picker #(
            .VIDEO_RATE(VIDEO_RATE),
            .IT_CONTENT(IT_CONTENT),
            .AUDIO_RATE(AUDIO_RATE),
            .AUDIO_BIT_WIDTH(AUDIO_BIT_WIDTH),
            .VENDOR_NAME(VENDOR_NAME),
            .PRODUCT_DESCRIPTION(PRODUCT_DESCRIPTION),
            .SOURCE_DEVICE_INFORMATION(SOURCE_DEVICE_INFORMATION)
        ) packet_picker (.clk_pixel(clk_pixel), .clk_audio(clk_audio), .reset(reset), .cea(cea), .video_field_end(video_field_end), .packet_enable(packet_enable), .packet_pixel_counter(packet_pixel_counter), .audio_sample_word(audio_sample_word), .header(header), .sub(sub));
        logic [8:0] packet_data;
        packet_assembler packet_assembler (.clk_pixel(clk_pixel), .reset(reset), .data_island_period(data_island_period), .header(header), .sub(sub), .packet_data(packet_data), .counter(packet_pixel_counter));


        always_ff @(posedge clk_pixel)
        begin
            if (reset)
            begin
                mode <= 3'd2;
                video_data <= 24'd0;
                control_data <= 6'd0;
                data_island_data <= 12'd0;
            end
            else
            begin
                mode <= data_island_guard ? 3'd4 : data_island_period ? 3'd3 : video_guard ? 3'd2 : video_data_period ? 3'd1 : 3'd0;
`ifdef HDMI_TEST_PATTERN
                video_data <= rgb_test;
`else
                video_data <= rgb;
`endif
                control_data <= {{1'b0, data_island_preamble}, {1'b0, video_preamble || data_island_preamble}, {vsync, hsync}}; // ctrl3, ctrl2, ctrl1, ctrl0, vsync, hsync
                data_island_data[11:4] <= packet_data[8:1];
                data_island_data[3] <= cx != 0;
                data_island_data[2] <= packet_data[0];
                data_island_data[1:0] <= {vsync, hsync};
            end
        end
    end
    else // DVI_OUTPUT = 1
    begin
        always_ff @(posedge clk_pixel)
        begin
            if (reset)
            begin
                mode <= 3'd0;
                video_data <= 24'd0;
                control_data <= 6'd0;
            end
            else
            begin
                mode <= video_data_period ? 3'd1 : 3'd0;
`ifdef HDMI_TEST_PATTERN
                video_data <= rgb_test;
`else
                video_data <= rgb;
`endif
                control_data <= {4'b0000, {vsync, hsync}}; // ctrl3, ctrl2, ctrl1, ctrl0, vsync, hsync
            end
        end
    end
endgenerate

// All logic below relates to the production and output of the 10-bit TMDS code.
logic [9:0] tmds_internal [NUM_CHANNELS-1:0] /* verilator public_flat */ ;
genvar i;
generate
    // TMDS code production.
    for (i = 0; i < NUM_CHANNELS; i++)
    begin: tmds_gen
        tmds_channel #(.CN(i)) tmds_channel (.clk_pixel(clk_pixel), .video_data(video_data[i*8+7:i*8]), .data_island_data(data_island_data[i*4+3:i*4]), .control_data(control_data[i*2+1:i*2]), .mode(mode), .tmds(tmds_internal[i]));
    end
endgenerate

serializer #(.NUM_CHANNELS(NUM_CHANNELS)) serializer(.clk_pixel(clk_pixel), .clk_pixel_x5(clk_pixel_x5), .reset(reset), .tmds_internal(tmds_internal), .tmds(tmds), .tmds_clock(tmds_clock));

endmodule
