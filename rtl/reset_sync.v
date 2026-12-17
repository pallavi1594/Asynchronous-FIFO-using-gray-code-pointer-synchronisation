`timescale 1ns / 1ps
//==============================================================================
// File: reset_sync.v
// Description: Reset synchronizer - asynchronous assertion, synchronous
//              de-assertion (Cummings FIFO1 paper sec. 5.5; Mills & Cummings,
//              "Synchronous Resets? Asynchronous Resets?", SNUG 2002).
//==============================================================================

module reset_sync #(
    parameter STAGES = 2               // >= 2
)(
    input  wire clk,
    input  wire arst_n,                // asynchronous reset in (active low)
    output wire rst_n                  // reset out: asserts immediately,
                                       // releases on a clk edge
);

    (* ASYNC_REG = "TRUE" *) reg [STAGES-1:0] sync_reg;

    always @(posedge clk or negedge arst_n) begin
        if (!arst_n)
            sync_reg <= {STAGES{1'b0}};
        else
            sync_reg <= {sync_reg[STAGES-2:0], 1'b1};
    end

    assign rst_n = sync_reg[STAGES-1];

endmodule
