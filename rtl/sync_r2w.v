`timescale 1ns / 1ps
//==============================================================================
// File: sync_r2w.v
// Description: Synchronizes the Gray-coded read pointer into the write clock
//              domain through exactly SYNC_STAGES flip-flops (paper default: 2).
//              Contains only flip-flops clocked by wclk (Cummings sec. 6.3/6.4).
//==============================================================================

module sync_r2w #(
    parameter ADDR_WIDTH  = 4,
    parameter SYNC_STAGES = 2                   // >= 2
)(
    input  wire                  wclk,
    input  wire                  wrst_n,
    input  wire [ADDR_WIDTH:0]   rptr_gray,
    output wire [ADDR_WIDTH:0]   rptr_gray_sync
);

    // Synchronizer chain: sync_reg[0] is the first (metastable) stage
    (* ASYNC_REG = "TRUE" *) reg [ADDR_WIDTH:0] sync_reg [SYNC_STAGES-1:0];

    integer i;

    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) begin
            for (i = 0; i < SYNC_STAGES; i = i + 1)
                sync_reg[i] <= {(ADDR_WIDTH+1){1'b0}};
        end else begin
            sync_reg[0] <= rptr_gray;
            for (i = 1; i < SYNC_STAGES; i = i + 1)
                sync_reg[i] <= sync_reg[i-1];
        end
    end

    assign rptr_gray_sync = sync_reg[SYNC_STAGES-1];

endmodule
