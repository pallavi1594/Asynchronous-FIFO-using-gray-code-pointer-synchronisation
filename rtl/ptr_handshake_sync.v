`timescale 1ns / 1ps
//==============================================================================
// File: ptr_handshake_sync.v
// Description: Transfers a multi-bit BINARY pointer to another clock domain
//              using a sampled holding register and a toggle req/ack
//              handshake (Cummings SNUG 2002, FIFO1 paper, sections 2.3 & 7.0).
//
//   Source domain : samples src_ptr into 'hold' and toggles 'req' -- but only
//                   after the previous sample has been acknowledged, so 'hold'
//                   is guaranteed stable while the destination captures it.
//   Dest domain   : detects the synchronized req toggle, captures 'hold' into
//                   dst_ptr and returns 'ack' (= req) to the source.
//
// Because 'hold' never changes while it is being captured, the pointer does
// not need to be Gray coded, which is what allows arbitrary FIFO depths.
// dst_ptr is a sampled (older) copy of src_ptr: full/empty become slightly
// more pessimistic, but can never overflow or underflow (paper sec. 2.3).
//==============================================================================

module ptr_handshake_sync #(
    parameter W           = 5,
    parameter SYNC_STAGES = 2
)(
    // Source clock domain
    input  wire         src_clk,
    input  wire         src_rst_n,
    input  wire [W-1:0] src_ptr,       // registered pointer in source domain

    // Destination clock domain
    input  wire         dst_clk,
    input  wire         dst_rst_n,
    output reg  [W-1:0] dst_ptr        // sampled pointer in destination domain
);

    //--------------------------------------------------------------------------
    // Source side: holding register + request toggle
    //--------------------------------------------------------------------------
    reg  [W-1:0] hold;
    reg          req;
    wire         ack_sync;

    always @(posedge src_clk or negedge src_rst_n) begin
        if (!src_rst_n) begin
            hold <= {W{1'b0}};
            req  <= 1'b0;
        end else if (ack_sync == req) begin   // previous sample acknowledged
            hold <= src_ptr;
            req  <= ~req;
        end
    end

    //--------------------------------------------------------------------------
    // Destination side: capture on new request, return acknowledge
    //--------------------------------------------------------------------------
    wire req_sync;
    reg  ack;

    always @(posedge dst_clk or negedge dst_rst_n) begin
        if (!dst_rst_n) begin
            dst_ptr <= {W{1'b0}};
            ack     <= 1'b0;
        end else if (req_sync != ack) begin   // new sample available
            dst_ptr <= hold;                  // 'hold' is stable here
            ack     <= req_sync;
        end
    end

    //--------------------------------------------------------------------------
    // Single-bit synchronizers for the handshake
    //--------------------------------------------------------------------------
    sync_bit #(.STAGES(SYNC_STAGES)) u_sync_req (
        .clk   (dst_clk),
        .rst_n (dst_rst_n),
        .d     (req),
        .q     (req_sync)
    );

    sync_bit #(.STAGES(SYNC_STAGES)) u_sync_ack (
        .clk   (src_clk),
        .rst_n (src_rst_n),
        .d     (ack),
        .q     (ack_sync)
    );

endmodule
