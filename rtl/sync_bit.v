`timescale 1ns / 1ps
//==============================================================================
// File: sync_bit.v
// Description: Single-bit multi-flop synchronizer (used for the req/ack
//              handshake of the arbitrary-depth pointer transfer).
//==============================================================================

module sync_bit #(
    parameter STAGES = 2               // >= 2
)(
    input  wire clk,
    input  wire rst_n,
    input  wire d,                     // asynchronous input
    output wire q                      // synchronized output
);

    (* ASYNC_REG = "TRUE" *) reg [STAGES-1:0] sync_reg;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            sync_reg <= {STAGES{1'b0}};
        else
            sync_reg <= {sync_reg[STAGES-2:0], d};
    end

    assign q = sync_reg[STAGES-1];

endmodule
