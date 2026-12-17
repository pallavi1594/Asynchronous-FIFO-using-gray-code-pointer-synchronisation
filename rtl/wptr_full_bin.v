`timescale 1ns / 1ps
//==============================================================================
// File: wptr_full_bin.v
// Description: Write pointer and full flag for ARBITRARY FIFO depth.
//              Pointer = {wrap, addr}: addr counts 0..DEPTH-1, and the wrap
//              bit toggles each time addr rolls over (paper sec. 2.2, Fig. 1,
//              extended to non-power-of-2 depths).
//              Full : addresses equal, wrap bits different.
//==============================================================================

module wptr_full_bin #(
    parameter DEPTH      = 10,
    parameter ADDR_WIDTH = $clog2(DEPTH)
)(
    input  wire                  wclk,
    input  wire                  wrst_n,
    input  wire                  winc,
    input  wire [ADDR_WIDTH:0]   rptr_sync,    // sampled read pointer {wrap, addr}
    output reg                   wfull,
    output reg  [ADDR_WIDTH:0]   wptr,         // {wrap, addr}
    output wire [ADDR_WIDTH-1:0] waddr
);

    wire                  wrap = wptr[ADDR_WIDTH];
    wire [ADDR_WIDTH-1:0] addr = wptr[ADDR_WIDTH-1:0];
    wire                  inc  = winc & ~wfull;
    wire [ADDR_WIDTH:0]   wptr_next;
    wire                  wfull_val;

    localparam [ADDR_WIDTH-1:0] LAST_ADDR = DEPTH - 1;

    assign waddr = addr;

    // Modulo-DEPTH increment with wrap toggle
    assign wptr_next = !inc                              ? wptr :
                       (addr == LAST_ADDR)               ? {~wrap, {ADDR_WIDTH{1'b0}}} :
                                                           {wrap, addr + 1'b1};

    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n)
            wptr <= {(ADDR_WIDTH+1){1'b0}};
        else
            wptr <= wptr_next;
    end

    // Registered full flag, computed from the next pointer (as in the paper)
    assign wfull_val = (wptr_next[ADDR_WIDTH-1:0] == rptr_sync[ADDR_WIDTH-1:0]) &&
                       (wptr_next[ADDR_WIDTH]     != rptr_sync[ADDR_WIDTH]);

    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n)
            wfull <= 1'b0;
        else
            wfull <= wfull_val;
    end

endmodule
