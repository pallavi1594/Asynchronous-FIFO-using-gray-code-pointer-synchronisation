`timescale 1ns / 1ps
//==============================================================================
// File: async_fifo.v
// Description: Asynchronous FIFO with parametric depth, almost-full /
//              almost-empty flags, fill levels, sticky overflow / underflow
//              error flags and optional per-domain reset synchronizers.
//
// Based on: C. E. Cummings, "Simulation and Synthesis Techniques for
//           Asynchronous FIFO Design," SNUG San Jose 2002, Rev 1.3.
//
// Pointer-crossing style (chosen automatically at elaboration):
//   DEPTH = power of 2 and >= 4  -> Gray-code pointers + multi-flop
//                                   synchronizers (paper FIFO1, sec. 4-6)
//   any other DEPTH              -> binary pointers transferred with a sampled
//                                   holding register and req/ack handshake
//                                   (paper sec. 2.3 and 7.0)
//   FORCE_HANDSHAKE = 1          -> handshake style for every depth
//
// Additional features from the paper:
//   sec. 5.6  wfill / walmost_full   (write domain)
//             rfill / ralmost_empty  (read domain)
//             Computed with binary arithmetic on the binary pointers (sec. 4).
//             Like full/empty they are pessimistic: the writer may see the
//             FIFO fuller, and the reader emptier, than it really is - never
//             the other way round.
//   sec. 3.4  woverflow / runderflow: sticky error flags, set by a write
//             attempted while full / a read attempted while empty; cleared
//             only by reset.
//   sec. 5.5  RESET_SYNC = 1: each reset is asserted asynchronously and
//             released synchronously to its own clock.
//
// rdata is first-word-fall-through: valid whenever rempty == 0 (paper 2.2).
//==============================================================================

module async_fifo #(
    parameter DATA_WIDTH          = 8,
    parameter DEPTH               = 16,           // any value >= 2
    parameter SYNC_STAGES         = 2,            // >= 2
    parameter ALMOST_FULL_MARGIN  = DEPTH / 4,    // walmost_full  when free words   <= margin
    parameter ALMOST_EMPTY_MARGIN = DEPTH / 4,    // ralmost_empty when stored words <= margin
    parameter RESET_SYNC          = 1,            // 1 = internal reset synchronizers
    parameter FORCE_HANDSHAKE     = 0,
    parameter ADDR_WIDTH          = $clog2(DEPTH) // derived - do not override
)(
    // Write clock domain
    input  wire                    wclk,
    input  wire                    wrst_n,
    input  wire                    winc,          // write request
    input  wire [DATA_WIDTH-1:0]   wdata,
    output wire                    wfull,
    output reg                     walmost_full,
    output reg  [ADDR_WIDTH:0]     wfill,         // words stored, as seen by writer
    output reg                     woverflow,     // sticky: write attempted while full
    output wire [ADDR_WIDTH:0]     waddr,         // write pointer (debug)

    // Read clock domain
    input  wire                    rclk,
    input  wire                    rrst_n,
    input  wire                    rinc,          // read acknowledge
    output wire [DATA_WIDTH-1:0]   rdata,
    output wire                    rempty,
    output reg                     ralmost_empty,
    output reg  [ADDR_WIDTH:0]     rfill,         // words stored, as seen by reader
    output reg                     runderflow,    // sticky: read attempted while empty
    output wire [ADDR_WIDTH:0]     raddr          // read pointer (debug)
);

    //--------------------------------------------------------------------------
    // Elaboration-time parameter checks
    //--------------------------------------------------------------------------
    localparam IS_POW2  = ((DEPTH & (DEPTH - 1)) == 0);
    localparam USE_GRAY = IS_POW2 && (DEPTH >= 4) && (FORCE_HANDSHAKE == 0);
    localparam PW       = ADDR_WIDTH + 1;         // pointer width

    // Verilog-2005 has no elaboration-time $error: an illegal parameter
    // instantiates a module that does not exist, so elaboration stops with
    // the module name below as the error message.
    generate
        if (DEPTH < 2) begin : g_chk_depth
            ERROR_async_fifo_DEPTH_must_be_at_least_2 u_err ();
        end
        if (ADDR_WIDTH != $clog2(DEPTH)) begin : g_chk_aw
            ERROR_async_fifo_ADDR_WIDTH_is_derived_from_DEPTH_do_not_override u_err ();
        end
        if (SYNC_STAGES < 2) begin : g_chk_sync
            ERROR_async_fifo_SYNC_STAGES_must_be_at_least_2 u_err ();
        end
        if (ALMOST_FULL_MARGIN < 0 || ALMOST_FULL_MARGIN >= DEPTH) begin : g_chk_afm
            ERROR_async_fifo_ALMOST_FULL_MARGIN_must_be_0_to_DEPTH_minus_1 u_err ();
        end
        if (ALMOST_EMPTY_MARGIN < 0 || ALMOST_EMPTY_MARGIN >= DEPTH) begin : g_chk_aem
            ERROR_async_fifo_ALMOST_EMPTY_MARGIN_must_be_0_to_DEPTH_minus_1 u_err ();
        end
    endgenerate

    //--------------------------------------------------------------------------
    // Helper functions (binary pointer arithmetic, paper sec. 4 and 5.6)
    //--------------------------------------------------------------------------
    // Gray -> binary
    function automatic [PW-1:0] gray2bin(input [PW-1:0] g);
        integer k;
        begin
            gray2bin[PW-1] = g[PW-1];
            for (k = PW - 2; k >= 0; k = k - 1)
                gray2bin[k] = gray2bin[k+1] ^ g[k];
        end
    endfunction

    // Number of words between two pointers (ahead = write side, behind = read)
    //   Gray style      : pointers are binary counters modulo 2*DEPTH
    //   Handshake style : pointers are {wrap, addr} with addr in 0..DEPTH-1
    function automatic [PW-1:0] ptr_diff(input [PW-1:0] ahead, input [PW-1:0] behind);
        reg [PW:0] tmp;
        begin
            if (USE_GRAY)
                ptr_diff = ahead - behind;
            else if (ahead[PW-1] == behind[PW-1])
                ptr_diff = ahead[PW-2:0] - behind[PW-2:0];
            else begin
                tmp      = DEPTH + ahead[PW-2:0] - behind[PW-2:0];
                ptr_diff = tmp[PW-1:0];
            end
        end
    endfunction

    // Next value of a {wrap, addr} pointer (handshake style)
    function automatic [PW-1:0] hs_next(input [PW-1:0] p, input inc);
        begin
            if (!inc)
                hs_next = p;
            else if (p[PW-2:0] == DEPTH - 1)
                hs_next = {~p[PW-1], {(PW-1){1'b0}}};
            else
                hs_next = {p[PW-1], p[PW-2:0] + 1'b1};
        end
    endfunction

    //--------------------------------------------------------------------------
    // Reset synchronizers (paper sec. 5.5)
    //--------------------------------------------------------------------------
    wire wrst_n_i, rrst_n_i;

    generate
        if (RESET_SYNC) begin : g_rst_sync
            reset_sync #(.STAGES(SYNC_STAGES)) u_wrst_sync (
                .clk    (wclk),
                .arst_n (wrst_n),
                .rst_n  (wrst_n_i)
            );
            reset_sync #(.STAGES(SYNC_STAGES)) u_rrst_sync (
                .clk    (rclk),
                .arst_n (rrst_n),
                .rst_n  (rrst_n_i)
            );
        end else begin : g_no_rst_sync
            assign wrst_n_i = wrst_n;
            assign rrst_n_i = rrst_n;
        end
    endgenerate

    //--------------------------------------------------------------------------
    // Internal signals
    //--------------------------------------------------------------------------
    wire [ADDR_WIDTH-1:0] waddr_int, raddr_int;

    // Binary views used for fill levels (driven by the selected style)
    wire [PW-1:0] w_wptr_next;   // write pointer after this wclk edge
    wire [PW-1:0] w_rptr_seen;   // read pointer as seen in the write domain
    wire [PW-1:0] r_rptr_next;   // read pointer after this rclk edge
    wire [PW-1:0] r_wptr_seen;   // write pointer as seen in the read domain

    //--------------------------------------------------------------------------
    // Pointer / flag logic
    //--------------------------------------------------------------------------
    generate
        if (USE_GRAY) begin : g_gray
            //------------------------------------------------------------------
            // Power-of-2 depth: Gray-code pointers (paper FIFO1)
            //------------------------------------------------------------------
            wire [ADDR_WIDTH:0] wptr, rptr;
            wire [ADDR_WIDTH:0] wptr_gray, rptr_gray;
            wire [ADDR_WIDTH:0] rptr_gray_sync, wptr_gray_sync;

            assign waddr = wptr;
            assign raddr = rptr;

            assign w_wptr_next = wptr + (winc & ~wfull);
            assign w_rptr_seen = gray2bin(rptr_gray_sync);
            assign r_rptr_next = rptr + (rinc & ~rempty);
            assign r_wptr_seen = gray2bin(wptr_gray_sync);

            wptr_full #(
                .ADDR_WIDTH(ADDR_WIDTH)
            ) u_wptr_full (
                .wclk          (wclk),
                .wrst_n        (wrst_n_i),
                .winc          (winc),
                .wfull         (wfull),
                .wptr          (wptr),
                .wptr_gray     (wptr_gray),
                .waddr         (waddr_int),
                .rptr_gray_sync(rptr_gray_sync)
            );

            rptr_empty #(
                .ADDR_WIDTH(ADDR_WIDTH)
            ) u_rptr_empty (
                .rclk          (rclk),
                .rrst_n        (rrst_n_i),
                .rinc          (rinc),
                .rempty        (rempty),
                .rptr          (rptr),
                .rptr_gray     (rptr_gray),
                .raddr         (raddr_int),
                .wptr_gray_sync(wptr_gray_sync)
            );

            sync_r2w #(
                .ADDR_WIDTH  (ADDR_WIDTH),
                .SYNC_STAGES (SYNC_STAGES)
            ) u_sync_r2w (
                .wclk          (wclk),
                .wrst_n        (wrst_n_i),
                .rptr_gray     (rptr_gray),
                .rptr_gray_sync(rptr_gray_sync)
            );

            sync_w2r #(
                .ADDR_WIDTH  (ADDR_WIDTH),
                .SYNC_STAGES (SYNC_STAGES)
            ) u_sync_w2r (
                .rclk          (rclk),
                .rrst_n        (rrst_n_i),
                .wptr_gray     (wptr_gray),
                .wptr_gray_sync(wptr_gray_sync)
            );

        end else begin : g_hs
            //------------------------------------------------------------------
            // Arbitrary depth: binary pointers + req/ack handshake
            // (paper sections 2.3 and 7.0)
            //------------------------------------------------------------------
            wire [ADDR_WIDTH:0] wptr, rptr;          // {wrap, addr}
            wire [ADDR_WIDTH:0] rptr_sync, wptr_sync;

            assign waddr = wptr;
            assign raddr = rptr;

            assign w_wptr_next = hs_next(wptr, winc & ~wfull);
            assign w_rptr_seen = rptr_sync;
            assign r_rptr_next = hs_next(rptr, rinc & ~rempty);
            assign r_wptr_seen = wptr_sync;

            wptr_full_bin #(
                .DEPTH     (DEPTH),
                .ADDR_WIDTH(ADDR_WIDTH)
            ) u_wptr_full (
                .wclk      (wclk),
                .wrst_n    (wrst_n_i),
                .winc      (winc),
                .rptr_sync (rptr_sync),
                .wfull     (wfull),
                .wptr      (wptr),
                .waddr     (waddr_int)
            );

            rptr_empty_bin #(
                .DEPTH     (DEPTH),
                .ADDR_WIDTH(ADDR_WIDTH)
            ) u_rptr_empty (
                .rclk      (rclk),
                .rrst_n    (rrst_n_i),
                .rinc      (rinc),
                .wptr_sync (wptr_sync),
                .rempty    (rempty),
                .rptr      (rptr),
                .raddr     (raddr_int)
            );

            // Read pointer -> write clock domain
            ptr_handshake_sync #(
                .W           (ADDR_WIDTH + 1),
                .SYNC_STAGES (SYNC_STAGES)
            ) u_hs_r2w (
                .src_clk   (rclk),
                .src_rst_n (rrst_n_i),
                .src_ptr   (rptr),
                .dst_clk   (wclk),
                .dst_rst_n (wrst_n_i),
                .dst_ptr   (rptr_sync)
            );

            // Write pointer -> read clock domain
            ptr_handshake_sync #(
                .W           (ADDR_WIDTH + 1),
                .SYNC_STAGES (SYNC_STAGES)
            ) u_hs_w2r (
                .src_clk   (wclk),
                .src_rst_n (wrst_n_i),
                .src_ptr   (wptr),
                .dst_clk   (rclk),
                .dst_rst_n (rrst_n_i),
                .dst_ptr   (wptr_sync)
            );
        end
    endgenerate

    //--------------------------------------------------------------------------
    // Fill levels and almost-full / almost-empty (paper sec. 5.6)
    // Registered from the next pointer, exactly like wfull / rempty, so that
    // wfull == (wfill == DEPTH) and rempty == (rfill == 0) on every cycle.
    //--------------------------------------------------------------------------
    wire [PW-1:0] wfill_next = ptr_diff(w_wptr_next, w_rptr_seen);
    wire [PW-1:0] rfill_next = ptr_diff(r_wptr_seen, r_rptr_next);

    always @(posedge wclk or negedge wrst_n_i) begin
        if (!wrst_n_i) begin
            wfill        <= {PW{1'b0}};
            walmost_full <= 1'b0;
        end else begin
            wfill        <= wfill_next;
            walmost_full <= (wfill_next >= DEPTH - ALMOST_FULL_MARGIN);
        end
    end

    always @(posedge rclk or negedge rrst_n_i) begin
        if (!rrst_n_i) begin
            rfill         <= {PW{1'b0}};
            ralmost_empty <= 1'b1;
        end else begin
            rfill         <= rfill_next;
            ralmost_empty <= (rfill_next <= ALMOST_EMPTY_MARGIN);
        end
    end

    //--------------------------------------------------------------------------
    // Sticky overflow / underflow error flags (paper sec. 3.4)
    // The FIFO itself is protected (writes when full and reads when empty are
    // ignored); these flags report that the surrounding logic tried anyway.
    //--------------------------------------------------------------------------
    always @(posedge wclk or negedge wrst_n_i) begin
        if (!wrst_n_i)
            woverflow <= 1'b0;
        else if (winc && wfull)
            woverflow <= 1'b1;
    end

    always @(posedge rclk or negedge rrst_n_i) begin
        if (!rrst_n_i)
            runderflow <= 1'b0;
        else if (rinc && rempty)
            runderflow <= 1'b1;
    end

    //--------------------------------------------------------------------------
    // FIFO storage (DEPTH words, need not be a power of 2)
    //--------------------------------------------------------------------------
    fifomem #(
        .DATA_WIDTH(DATA_WIDTH),
        .ADDR_WIDTH(ADDR_WIDTH),
        .DEPTH     (DEPTH)
    ) u_fifomem (
        .wclk  (wclk),
        .wfull (wfull),
        .winc  (winc),
        .waddr (waddr_int),
        .wdata (wdata),
        .raddr (raddr_int),
        .rdata (rdata)
    );

endmodule
