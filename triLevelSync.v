module triLevelSync
(
    clk_27MHz,
    pinA,
    pinB,
    pulse_30Hz,
    PPSlocked,
    debug0,
    debug1,
    debug2
);

// {ALTERA_IO_BEGIN} DO NOT REMOVE THIS LINE!
input  wire clk_27MHz;
output reg  pinA;
output reg  pinB;
input  wire pulse_30Hz;
input  wire PPSlocked;
output wire debug0;
output wire debug1;
output reg  debug2;
// {ALTERA_IO_END} DO NOT REMOVE THIS LINE!

//*********************************************************
// SMPTE 274M 1080i50 timing on a 45 MHz clock
// (firmware case 50: Si5351 CLK0 = 45 MHz feeds the "clk_27MHz" pin)
//
//   Line period   : 1600 clk  = 35.55 us  (28.125 kHz line rate)
//   Frame period  : 1125 lines x 1600 clk = 1,800,000 clk = 40 ms (25 Hz)
//   Field period  : 562.5 lines x 1600 clk = 900,000 clk = 20 ms (50 Hz)
//
//   Field 1 V-sync : 10 eq pulses at half-line rate, clk 0 .. 7999
//   Field 2 V-sync : 10 eq pulses at half-line rate, clk 900,000 .. 907,999
//                    (eq pulses repeat every 800 clk = half-line, giving
//                    10 pulses across 5 line-equivalents per field)
//                    (starts mid-line, giving the half-line offset
//                    that distinguishes interlaced from progressive)
//
//   Per-line waveform timing:
//     0  .. 25  : sync-pulse high  (26 clk, ~0.58 us)
//     26 .. 52  : sync-pulse low   (27 clk, ~0.60 us)
//     53 ..     : mid (rest of line / half-line)
//
//   In V-sync : pattern repeats every 800 clk (half-line = eq pulses)
//   In active : pattern repeats every 1600 clk (full line = H-sync)
//*********************************************************

localparam [20:0] FRAME_LAST       = 21'd1799999;
localparam [20:0] FIELD2_BOUNDARY  = 21'd900000;
localparam [20:0] VSYNC1_LAST      = 21'd7999;
localparam [20:0] VSYNC2_LAST      = 21'd907999;
localparam [10:0] HALFLINE_LAST    = 11'd799;
localparam [10:0] LINE_LAST        = 11'd1599;
localparam [15:0] DEBUG_PULSE_LEN  = 16'd45000;

//*********************************************************
// Input synchronizers
//*********************************************************
reg pulse_meta = 1'b0;
reg pulse_sync = 1'b0;
reg pulse_dly  = 1'b0;
wire rising_pulse = pulse_sync & ~pulse_dly;

reg pps_meta = 1'b0;
reg pps_sync = 1'b0;
reg pps_dly  = 1'b0;
wire rising_pps = pps_sync & ~pps_dly;

//*********************************************************
// Sequence state
//*********************************************************
reg        free_run     = 1'b0;
reg        running      = 1'b0;
reg [20:0] frame_clock  = 21'd0;
reg [10:0] line_clock   = 11'd0;
reg [10:0] vsync_clock  = 11'd0;
reg        vsync_active = 1'b0;

reg debug0_trigger;
reg debug1_trigger;

//*********************************************************
// Boundary detection (one cycle before transition)
//*********************************************************
wire frame_ends_now    = (frame_clock == FRAME_LAST);
wire field2_starts_now = (frame_clock == FIELD2_BOUNDARY - 21'd1);
wire vsync1_ends_now   = (frame_clock == VSYNC1_LAST);
wire vsync2_ends_now   = (frame_clock == VSYNC2_LAST);

//*********************************************************
// Main state machine
//*********************************************************
always @(posedge clk_27MHz) begin
    pulse_meta <= pulse_30Hz;
    pulse_sync <= pulse_meta;
    pulse_dly  <= pulse_sync;
    pps_meta   <= PPSlocked;
    pps_sync   <= pps_meta;
    pps_dly    <= pps_sync;

    debug0_trigger <= 1'b0;
    debug1_trigger <= 1'b0;

    if (rising_pps) begin
        free_run <= 1'b0;
        running  <= 1'b0;
    end

    if (!free_run && rising_pulse) begin
        free_run       <= 1'b1;
        running        <= 1'b1;
        frame_clock    <= 21'd0;
        line_clock     <= 11'd0;
        vsync_clock    <= 11'd0;
        vsync_active   <= 1'b1;
        debug0_trigger <= 1'b1;
        debug1_trigger <= 1'b1;
    end
    else if (running) begin
        if (frame_ends_now) begin
            frame_clock    <= 21'd0;
            line_clock     <= 11'd0;
            vsync_clock    <= 11'd0;
            vsync_active   <= 1'b1;
            debug0_trigger <= 1'b1;
        end
        else begin
            frame_clock <= frame_clock + 21'd1;

            if (line_clock == LINE_LAST) line_clock <= 11'd0;
            else                         line_clock <= line_clock + 11'd1;

            if (field2_starts_now) begin
                vsync_clock  <= 11'd0;
                vsync_active <= 1'b1;
            end
            else if (vsync1_ends_now || vsync2_ends_now) begin
                vsync_active <= 1'b0;
            end
            else if (vsync_active) begin
                if (vsync_clock == HALFLINE_LAST) vsync_clock <= 11'd0;
                else                              vsync_clock <= vsync_clock + 11'd1;
            end
        end
    end
end

//*********************************************************
// Output waveform
//*********************************************************
always @(posedge clk_27MHz) begin
    if (!running) begin
        {pinA, pinB} <= 2'b10;
    end
    else if (vsync_active) begin
        // Eq pulses at half-line rate during V-sync (no broad pulse plateau)
        case (vsync_clock)
            11'd0:    {pinA, pinB} <= 2'b11;
            11'd26:   {pinA, pinB} <= 2'b00;
            11'd53:   {pinA, pinB} <= 2'b10;
            default:  ;
        endcase
    end
    else begin
        case (line_clock)
            11'd0:    {pinA, pinB} <= 2'b11;
            11'd26:   {pinA, pinB} <= 2'b00;
            11'd53:   {pinA, pinB} <= 2'b10;
            default:  ;
        endcase
    end
end

//*********************************************************
// debug2: high if PPS arrives after sequence start
//*********************************************************
always @(posedge clk_27MHz) begin
    if (debug0_trigger)      debug2 <= 1'b0;
    else if (rising_pulse)   debug2 <= 1'b1;
end

//*********************************************************
// debug0 / debug1 stretched pulses
//*********************************************************
reg [15:0] debug0_ctr = 16'd0;
always @(posedge clk_27MHz) begin
    if (debug0_trigger)            debug0_ctr <= DEBUG_PULSE_LEN - 16'd1;
    else if (debug0_ctr != 16'd0)  debug0_ctr <= debug0_ctr - 16'd1;
end

reg [15:0] debug1_ctr = 16'd0;
always @(posedge clk_27MHz) begin
    if (debug1_trigger)            debug1_ctr <= DEBUG_PULSE_LEN - 16'd1;
    else if (debug1_ctr != 16'd0)  debug1_ctr <= debug1_ctr - 16'd1;
end

assign debug0 = (debug0_ctr != 16'd0);
assign debug1 = (debug1_ctr != 16'd0);

endmodule
