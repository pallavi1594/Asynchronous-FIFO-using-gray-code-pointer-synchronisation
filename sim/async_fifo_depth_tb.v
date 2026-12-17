//==============================================================================
// File: async_fifo_depth_tb.v
// Description: Self-checking testbench for parametric-depth async_fifo.
//   - scoreboard checks every word for order and value
//   - checks no overflow / underflow, and that exactly DEPTH words fit
//   - random traffic at several write/read rate mixes
//   - fill levels / almost-full / almost-empty invariants (paper sec. 5.6)
//   - sticky overflow / underflow flags (paper sec. 3.4)
// Override: DEPTH, WPER_PS, RPER_PS, FORCE_HANDSHAKE, SEED, AFM, AEM, RESET_SYNC
//==============================================================================
`timescale 1ps/1ps

module async_fifo_depth_tb;

    parameter DATA_WIDTH      = 8;
    parameter DEPTH           = 10;
    parameter FORCE_HANDSHAKE = 0;
    parameter WPER_PS         = 10000;   // 10 ns
    parameter RPER_PS         = 17000;   // 17 ns
    parameter SEED            = 1;
    parameter AFM             = DEPTH / 4;   // ALMOST_FULL_MARGIN
    parameter AEM             = DEPTH / 4;   // ALMOST_EMPTY_MARGIN
    parameter RESET_SYNC      = 1;

    localparam AW = $clog2(DEPTH);

    reg                   wclk = 0, rclk = 0;
    reg                   wrst_n = 0, rrst_n = 0;
    reg                   winc = 0, rinc = 0;
    reg  [DATA_WIDTH-1:0] wdata = 0;
    wire [DATA_WIDTH-1:0] rdata;
    wire                  wfull, rempty;
    wire                  walmost_full, ralmost_empty, woverflow, runderflow;
    wire [AW:0]           wfill, rfill;
    wire [AW:0]           waddr, raddr;

    always #(WPER_PS/2) wclk = ~wclk;
    initial begin #(RPER_PS/3); forever #(RPER_PS/2) rclk = ~rclk; end  // phase offset

    async_fifo #(
        .DATA_WIDTH      (DATA_WIDTH),
        .DEPTH           (DEPTH),
        .ALMOST_FULL_MARGIN (AFM),
        .ALMOST_EMPTY_MARGIN(AEM),
        .RESET_SYNC      (RESET_SYNC),
        .FORCE_HANDSHAKE (FORCE_HANDSHAKE)
    ) dut (
        .wclk(wclk), .wrst_n(wrst_n), .winc(winc), .wdata(wdata),
        .wfull(wfull), .walmost_full(walmost_full), .wfill(wfill),
        .woverflow(woverflow), .waddr(waddr),
        .rclk(rclk), .rrst_n(rrst_n), .rinc(rinc), .rdata(rdata),
        .rempty(rempty), .ralmost_empty(ralmost_empty), .rfill(rfill),
        .runderflow(runderflow), .raddr(raddr)
    );

    wire wrst_int = dut.wrst_n_i;   // internal (synchronized) resets
    wire rrst_int = dut.rrst_n_i;

    //--------------------------------------------------------------------------
    // Reference model (ideal FIFO, simulation only)
    //--------------------------------------------------------------------------
    localparam MQ = 4096;
    reg [DATA_WIDTH-1:0] model [0:MQ-1];
    integer head = 0, tail = 0, count = 0;
    integer n_wr = 0, n_rd = 0, errors = 0;

    always @(posedge wclk) if (wrst_int && winc && !wfull) begin
        model[tail % MQ] = wdata;
        tail  = tail + 1;
        count = count + 1;
        n_wr  = n_wr + 1;
        if (count > DEPTH) begin
            errors = errors + 1;
            $display("ERROR @%0t: OVERFLOW, %0d words stored in a %0d-deep FIFO", $time, count, DEPTH);
        end
    end

    always @(posedge rclk) if (rrst_int && rinc && !rempty) begin
        if (count <= 0) begin
            errors = errors + 1;
            $display("ERROR @%0t: UNDERFLOW, read accepted while model empty", $time);
        end else begin
            if (rdata !== model[head % MQ]) begin
                errors = errors + 1;
                if (errors < 10)
                    $display("ERROR @%0t: data mismatch exp=%h got=%h", $time, model[head % MQ], rdata);
            end
            head  = head + 1;
            count = count - 1;
        end
        n_rd = n_rd + 1;
    end

    //--------------------------------------------------------------------------
    // Fill-level, almost flags and sticky error flag checks
    //   writer may over-estimate the fill level, reader may under-estimate it
    //--------------------------------------------------------------------------
    reg exp_ovf = 0, exp_unf = 0;
    integer seen_af = 0, seen_not_ae = 0, flag_err = 0;

    always @(posedge wclk) if (wrst_int && winc && wfull) exp_ovf = 1;
    always @(posedge rclk) if (rrst_int && rinc && rempty) exp_unf = 1;

    task flag_error(input [8*48-1:0] msg);
        begin
            errors = errors + 1; flag_err = flag_err + 1;
            if (flag_err < 8) $display("ERROR @%0t: %0s (count=%0d wfill=%0d rfill=%0d)", $time, msg, count, wfill, rfill);
        end
    endtask

    always @(negedge wclk) if (wrst_int) begin
        if (wfull !== (wfill == DEPTH))                 flag_error("wfull != (wfill == DEPTH)");
        if (walmost_full !== (wfill >= DEPTH - AFM))    flag_error("walmost_full inconsistent with wfill");
        if (wfill > DEPTH)                              flag_error("wfill > DEPTH");
        if (count > wfill)                              flag_error("writer under-estimates fill level");
        if (woverflow !== exp_ovf)                      flag_error("woverflow mismatch");
        if (walmost_full) seen_af = 1;
    end

    always @(negedge rclk) if (rrst_int) begin
        if (rempty !== (rfill == 0))                    flag_error("rempty != (rfill == 0)");
        if (ralmost_empty !== (rfill <= AEM))           flag_error("ralmost_empty inconsistent with rfill");
        if (rfill > count)                              flag_error("reader over-estimates fill level");
        if (runderflow !== exp_unf)                     flag_error("runderflow mismatch");
        if (!ralmost_empty) seen_not_ae = 1;
    end

    //--------------------------------------------------------------------------
    // Stimulus (driven on falling edges)
    //--------------------------------------------------------------------------
    integer wprob = 0, rprob = 0;
    integer seed_w = SEED, seed_r = SEED + 7;

    always @(negedge wclk) begin
        winc  <= ($unsigned($random(seed_w)) % 100) < wprob;
        wdata <= $random(seed_w);
        seed_w = seed_w + 1;
    end
    always @(negedge rclk) begin
        rinc  <= ($unsigned($random(seed_r)) % 100) < rprob;
        seed_r = seed_r + 1;
    end

    task run_wclks(input integer n); repeat (n) @(posedge wclk); endtask

    integer i, filled;
    integer mixes_w [0:5];
    integer mixes_r [0:5];

    initial begin
        mixes_w[0]=50;  mixes_r[0]=50;
        mixes_w[1]=95;  mixes_r[1]=30;
        mixes_w[2]=30;  mixes_r[2]=95;
        mixes_w[3]=100; mixes_r[3]=100;
        mixes_w[4]=70;  mixes_r[4]=60;
        mixes_w[5]=10;  mixes_r[5]=100;

        // Reset
        run_wclks(5);
        if (woverflow !== 0 || runderflow !== 0 || ralmost_empty !== 1 || walmost_full !== 0 || wfill !== 0 || rfill !== 0) begin
            errors = errors + 1;
            $display("ERROR: wrong flag values during reset");
        end
        wrst_n = 1; rrst_n = 1;
        wait (wrst_int && rrst_int);
        run_wclks(5);

        //------------------------------------------------------------------
        // 1. Capacity: write until full with no reads -> exactly DEPTH words
        //------------------------------------------------------------------
        wprob = 100; rprob = 0;
        run_wclks(20 * DEPTH + 50);
        wprob = 0;
        run_wclks(10);
        filled = count;
        if (count != DEPTH || !wfull) begin
            errors = errors + 1;
            $display("ERROR: capacity test stored %0d words (expected %0d), wfull=%b", count, DEPTH, wfull);
        end

        // Drain completely
        rprob = 100;
        run_wclks(20 * DEPTH + 100);
        rprob = 0;
        run_wclks(20);
        if (count != 0 || !rempty || wfull) begin
            errors = errors + 1;
            $display("ERROR: drain test count=%0d rempty=%b wfull=%b", count, rempty, wfull);
        end

        //------------------------------------------------------------------
        // 2. Random traffic at several rate mixes
        //------------------------------------------------------------------
        for (i = 0; i < 6; i = i + 1) begin
            wprob = mixes_w[i]; rprob = mixes_r[i];
            run_wclks(4000);
        end

        // Final drain
        wprob = 0; rprob = 100;
        run_wclks(40 * DEPTH + 200);
        rprob = 0;
        run_wclks(20);
        if (count != 0 || !rempty || wfull) begin
            errors = errors + 1;
            $display("ERROR: final drain count=%0d rempty=%b wfull=%b", count, rempty, wfull);
        end
        if (wfill != 0 || rfill != 0 || !ralmost_empty || walmost_full) begin
            errors = errors + 1;
            $display("ERROR: final fill levels wfill=%0d rfill=%0d ae=%b af=%b", wfill, rfill, ralmost_empty, walmost_full);
        end
        if (!seen_af || !seen_not_ae) begin
            errors = errors + 1;
            $display("ERROR: almost flags never toggled (af=%0d not_ae=%0d)", seen_af, seen_not_ae);
        end
        if (n_wr < 1000) begin
            errors = errors + 1;
            $display("ERROR: too little traffic (%0d writes)", n_wr);
        end

        $display("RESULT DEPTH=%0d style=%s W=%0dps R=%0dps AFM=%0d AEM=%0d RSYNC=%0d writes=%0d reads=%0d capacity=%0d ovf=%b unf=%b errors=%0d : %s",
                 DEPTH, (dut.USE_GRAY ? "gray     " : "handshake"), WPER_PS, RPER_PS, AFM, AEM, RESET_SYNC,
                 n_wr, n_rd, filled, woverflow, runderflow, errors, (errors == 0) ? "PASS" : "FAIL");
        $finish;
    end

endmodule
