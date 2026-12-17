`timescale 1ns / 1ps
//==============================================================================
// File: rptr_empty_bin.v
// Description: Read pointer and empty flag for ARBITRARY FIFO depth.
//              Pointer = {wrap, addr}: addr counts 0..DEPTH-1, and the wrap
//              bit toggles each time addr rolls over.
//              Empty : pointers fully equal (address and wrap bit).
//==============================================================================

module rptr_empty_bin #(
    parameter DEPTH      = 10,
    parameter ADDR_WIDTH = $clog2(DEPTH)
)(
    input  wire                  rclk,
    input  wire                  rrst_n,
    input  wire                  rinc,
    input  wire [ADDR_WIDTH:0]   wptr_sync,    // sampled write pointer {wrap, addr}
    output reg                   rempty,
    output reg  [ADDR_WIDTH:0]   rptr,         // {wrap, addr}
    output wire [ADDR_WIDTH-1:0] raddr
);

    wire                  wrap = rptr[ADDR_WIDTH];
    wire [ADDR_WIDTH-1:0] addr = rptr[ADDR_WIDTH-1:0];
    wire                  inc  = rinc & ~rempty;
    wire [ADDR_WIDTH:0]   rptr_next;
    wire                  rempty_val;

    localparam [ADDR_WIDTH-1:0] LAST_ADDR = DEPTH - 1;

    assign raddr = addr;

    // Modulo-DEPTH increment with wrap toggle
    assign rptr_next = !inc                              ? rptr :
                       (addr == LAST_ADDR)               ? {~wrap, {ADDR_WIDTH{1'b0}}} :
                                                           {wrap, addr + 1'b1};

    always @(posedge rclk or negedge rrst_n) begin
        if (!rrst_n)
            rptr <= {(ADDR_WIDTH+1){1'b0}};
        else
            rptr <= rptr_next;
    end

    // Registered empty flag, computed from the next pointer (as in the paper)
    assign rempty_val = (rptr_next == wptr_sync);

    always @(posedge rclk or negedge rrst_n) begin
        if (!rrst_n)
            rempty <= 1'b1;
        else
            rempty <= rempty_val;
    end

endmodule
