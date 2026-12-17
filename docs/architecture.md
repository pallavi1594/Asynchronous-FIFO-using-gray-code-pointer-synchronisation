# Asynchronous FIFO: Architecture

This document explains how the FIFO in this repository works and why it is safe across clock domains. The design follows C. E. Cummings, *Simulation and Synthesis Techniques for Asynchronous FIFO Design*, SNUG San Jose 2002, Rev 1.3 ("the paper"). Section numbers such as §5.2 refer to that paper.

## Contents

1. [Overview](#1-overview)
2. [Block diagram](#2-block-diagram)
3. [Pointers and the extra MSB](#3-pointers-and-the-extra-msb)
4. [Gray code and the full test](#4-gray-code-and-the-full-test)
5. [Synchronizers and metastability](#5-synchronizers-and-metastability)
6. [Full and empty generation](#6-full-and-empty-generation)
7. [Why it cannot overflow or underflow](#7-why-it-cannot-overflow-or-underflow)
8. [Arbitrary depth: the handshake style](#8-arbitrary-depth-the-handshake-style)
9. [Fill levels and almost-full / almost-empty](#9-fill-levels-and-almost-full--almost-empty)
10. [Sticky overflow / underflow flags](#10-sticky-overflow--underflow-flags)
11. [Reset](#11-reset)
12. [Memory](#12-memory)
13. [Measured timing](#13-measured-timing)
14. [CDC constraints](#14-cdc-constraints)
15. [Common pitfalls](#15-common-pitfalls)
16. [Differences from the paper](#16-differences-from-the-paper)
17. [References](#17-references)

---

## 1. Overview

A FIFO passes data from a writer clocked by `wclk` to a reader clocked by `rclk`, where the two clocks are unrelated. Each side has its own pointer and works only in its own clock domain. The two sides exchange **only their pointers**, through synchronizers, to decide whether the FIFO is full (write side) or empty (read side). The data words themselves never go through a synchronizer: the memory is written in the write domain and read in the read domain, and the pointer exchange guarantees that a word is never read before it has been written.

| `DEPTH` | Pointer style | Paper |
|---|---|---|
| Power of 2, ≥ 4 | Gray-code pointers through 2-flop synchronizers | §4–6 (FIFO1) |
| Any other value (or `FORCE_HANDSHAKE = 1`) | Binary pointers through a holding register and req/ack handshake | §2.3, §7.0 |

The style is chosen automatically at elaboration (`generate` blocks `g_gray` and `g_hs` in `async_fifo.v`).

## 2. Block diagram

Gray style. Each synchronizer belongs to the domain of the clock that drives it: `sync_w2r` is clocked by `rclk`, and `sync_r2w` by `wclk` (paper Fig. 5).

```mermaid
flowchart LR
    subgraph W["Write domain: wclk, wrst_n"]
        WRS["reset_sync"]
        WP["wptr_full<br/>wbin, wptr_gray, wfull"]
        SR2W["sync_r2w<br/>2 flops on wclk"]
        WF["wfill, walmost_full,<br/>woverflow"]
    end
    subgraph R["Read domain: rclk, rrst_n"]
        RRS["reset_sync"]
        RP["rptr_empty<br/>rbin, rptr_gray, rempty"]
        SW2R["sync_w2r<br/>2 flops on rclk"]
        RF["rfill, ralmost_empty,<br/>runderflow"]
    end
    MEM[("fifomem<br/>write: wclk<br/>read: asynchronous")]

    WP -- "waddr = wbin[A-1:0], wdata" --> MEM
    RP -- "raddr = rbin[A-1:0]" --> MEM
    MEM -- "rdata" --> RP
    WP -- "wptr_gray" --> SW2R
    SW2R -- "wptr_gray_sync" --> RP
    RP -- "rptr_gray" --> SR2W
    SR2W -- "rptr_gray_sync" --> WP
    SR2W --> WF
    SW2R --> RF
```

The synchronized pointers go **only to the pointer and flag logic** of the opposite domain. They never address the memory: the memory is addressed by each side's own binary pointer.

## 3. Pointers and the extra MSB

Each pointer is `ADDR_WIDTH + 1` bits wide (paper §2.2):

- The lower `ADDR_WIDTH` bits address the memory.
- The extra MSB toggles every time the pointer wraps around.

| Condition | Meaning |
|---|---|
| All bits equal | **Empty**: both pointers have wrapped the same number of times |
| Address bits equal, MSB different | **Full**: the writer has wrapped once more than the reader |

The write pointer points at the next location to write. The read pointer points at the next word to read, and that word is already on `rdata` (first-word fall-through, §2.2).

## 4. Gray code and the full test

### Why Gray code

A binary pointer can change several bits on one increment (`0111 → 1000` changes all four). If the other clock samples it mid-change, it can capture a value that never existed, such as `0101` or `1101`. A Gray code changes **exactly one bit** per increment, so a sample taken mid-change is either the old value or the new value, and both are valid (§2.3).

```
binary  0000 0001 0010 0011 0100 0101 0110 0111 1000 1001 ...
gray    0000 0001 0011 0010 0110 0111 0101 0100 1100 1101 ...
```

Conversion: `gray = bin ^ (bin >> 1)`.

### Two registers per pointer (style #2, §4)

The pointer modules keep **both** a binary register (`wbin`, `rbin`) and a Gray register (`wptr_gray`, `rptr_gray`), updated together:

```verilog
// wptr_full.v
assign wbin_next  = wbin + (winc & ~wfull);
assign wgray_next = (wbin_next >> 1) ^ wbin_next;   // binary -> Gray
always @(posedge wclk or negedge wrst_n)
    if (!wrst_n) {wbin, wptr_gray} <= 0;
    else         {wbin, wptr_gray} <= {wbin_next, wgray_next};
```

The binary register addresses the memory and is used for fill-level arithmetic. The Gray register is the only thing that crosses to the other domain. No Gray-to-binary conversion is needed in the pointer path.

### Why the full test inverts the two top bits

The reflected Gray code is symmetric: the second half of the sequence is the first half mirrored, with the MSB set (§3.1, Fig. 2). So for an 8-deep FIFO (4-bit pointers), a write pointer that is exactly 8 ahead of the read pointer does **not** simply differ in the MSB:

| Read pointer | Gray | Write pointer (+8) | Gray |
|---|---|---|---|
| 0 | `0000` | 8 | `1100` |
| 1 | `0001` | 9 | `1101` |
| 3 | `0010` | 11 | `1110` |

The MSB **and** the second MSB differ, and all lower bits match. Inverting only the MSB, as you would for binary pointers, fails: `~MSB` of `0000` is `1000`, not `1100` (§5.2, Fig. 6). The correct full test is therefore:

```verilog
// wptr_full.v: three conditions of paper §5.2 in one comparison
assign wfull_val = (wgray_next == {~rptr_gray_sync[ADDR_WIDTH:ADDR_WIDTH-1],
                                    rptr_gray_sync[ADDR_WIDTH-2:0]});
```

This requires `ADDR_WIDTH ≥ 2` (`DEPTH ≥ 4`). Smaller depths use the handshake style automatically.

## 5. Synchronizers and metastability

When a flip-flop samples a signal that changes inside its setup/hold window, its output can stay between 0 and 1 (metastable) for an unbounded but, with high probability, short time. A second flip-flop on the same clock gives the first one a whole clock period to settle before its value is used.

```verilog
// sync_w2r.v: exactly SYNC_STAGES flops, all clocked by rclk
(* ASYNC_REG = "TRUE" *) reg [ADDR_WIDTH:0] sync_reg [SYNC_STAGES-1:0];
always @(posedge rclk or negedge rrst_n)
    if (!rrst_n) for (i = 0; i < SYNC_STAGES; i = i + 1) sync_reg[i] <= 0;
    else begin
        sync_reg[0] <= wptr_gray;                        // may go metastable
        for (i = 1; i < SYNC_STAGES; i = i + 1) sync_reg[i] <= sync_reg[i-1];
    end
assign wptr_gray_sync = sync_reg[SYNC_STAGES-1];
```

- **More stages give a higher MTBF (more reliable), at the cost of more latency.** MTBF grows exponentially with the settling time available: MTBF ≈ e^(t_settle/τ) / (T₀ · f_clk · f_data).
- Two stages (the paper's choice and the default) are enough for typical FPGA clock rates.
- `ASYNC_REG` tells Vivado to place the chain close together and not to optimize it.

Because only one Gray bit changes at a time, a metastable first stage can only resolve to the old or the new pointer value. Either is safe: the comparison is merely one update late.

## 6. Full and empty generation

Both flags are **registered** and computed from the **next** pointer value, so they are correct in the same cycle as the pointer update (§5.1, §5.2):

```verilog
// rptr_empty.v
assign rbin_next  = rbin + (rinc & ~rempty);
assign rgray_next = (rbin_next >> 1) ^ rbin_next;
assign rempty_val = (rgray_next == wptr_gray_sync);
always @(posedge rclk or negedge rrst_n)
    if (!rrst_n) rempty <= 1'b1;
    else         rempty <= rempty_val;
```

- `wfull` is generated entirely in the write domain, and `rempty` entirely in the read domain.
- Each side protects itself: the write pointer only advances when `winc & ~wfull`, the read pointer when `rinc & ~rempty`, and the memory is only written when `winc && !wfull` (Rev 1.2 change in the paper).

## 7. Why it cannot overflow or underflow

**Different clock speeds (§5.3).** A fast writer can advance its Gray pointer several times between two read-clock edges, so the read side may see the pointer jump by more than one. This is still safe: the earlier changes happened well before the sampling edge, and only the last change can be near it. That last change is a single-bit change, so the sample is the old or the new value.

**Pessimistic flags (§5.4).**

- `wfull` asserts **on time**: the writer compares its own up-to-date pointer with the read pointer. It **clears late**: after a read, the new read pointer needs two `wclk` edges to arrive, plus one for the registered flag.
- If a read happens in the same moment the FIFO fills, `wfull` may even be set *slightly early*, because that read has not yet reached the write side. The paper (§5.4.1) notes this is also pessimistic and not a design problem.
- `rempty` behaves the same way in the read domain.

A late clear only holds the writer or reader off for a few extra cycles. Because a flag can never clear early, the FIFO can never overflow or underflow. The capacity is still exactly `DEPTH` words (checked in the testbench).

## 8. Arbitrary depth: the handshake style

The standard Gray code used here only works for power-of-2 sequences. Even-length Gray codes exist but are not simple to convert, and odd-length ones do not exist at all, so the paper's Gray style is limited to `DEPTH = 2^n` (§3.2). For other depths the design uses the paper's alternative (§2.3, §7.0):

- **Pointers** are `{wrap, addr}`. `addr` counts `0 … DEPTH-1`, and `wrap` toggles each time it rolls over (`wptr_full_bin.v`, `rptr_empty_bin.v`). Full: addresses equal, wrap bits different. Empty: both equal.
- **Transfer** (`ptr_handshake_sync.v`): the source copies its pointer into a holding register and toggles `req`. The destination synchronizes `req` (`sync_bit`), captures the holding register, and returns `ack`. The source takes a new sample only after `ack` returns.
- **Handshake flavour:** §2.3 describes a ready/acknowledge handshake in which the sender clears *ready* after the acknowledge and then re-samples. This design uses the equivalent *toggle* (two-phase) form: each new sample flips `req`, and each capture flips `ack`. It needs the same synchronizers (2 flops for `req`, 2 for `ack`) and keeps the paper's key rule: the held value never changes until its acknowledge has returned.

```
source (src_clk)                 destination (dst_clk)
hold <= ptr ; req <= ~req  ───►  req_sync != ack ?
                                     dst_ptr <= hold   (hold is stable here)
                                     ack <= req_sync
ack_sync == req ? sample again ◄───
```

Because `hold` never changes while it is being captured, it does not need to be Gray coded. The cost is latency: each sample takes a full req/ack round trip, so full and empty clear a few cycles later than in the Gray style (measured: 6 read clocks instead of 3 at 10 ns : 17 ns). As in §2.3 of the paper, the pointer seen by the other side is only ever older, never ahead, so the flags stay pessimistic and safe.

## 9. Fill levels and almost-full / almost-empty

The paper describes almost-full/almost-empty but leaves them out of its RTL (§5.6). Its sketch adds a second, registered pointer (`wptr + 4`), converts the synchronized other pointer to binary, subtracts, and sets the flag when the difference is small. It also notes that style #2's binary pointers make this kind of arithmetic easier (§4, §7.0). This design uses the same idea in a slightly simpler form: it subtracts the two binary pointers directly and compares the result with a configurable margin, so no extra `+4` register is needed.

- `wfill` = words stored as seen by the writer: `wptr_next − rptr_seen`. In the Gray style, `rptr_seen = gray2bin(rptr_gray_sync)`. In the handshake style it is the modulo-`DEPTH` difference of the `{wrap, addr}` pointers.
- `rfill` = words stored as seen by the reader: `wptr_seen − rptr_next`.
- `walmost_full = (wfill ≥ DEPTH − ALMOST_FULL_MARGIN)` and `ralmost_empty = (rfill ≤ ALMOST_EMPTY_MARGIN)`.

All four are registered on the same edge as `wfull` / `rempty`, so `wfull == (wfill == DEPTH)` and `rempty == (rfill == 0)` always hold. Like full and empty they are pessimistic: the writer may see the FIFO fuller, and the reader emptier, than it really is, never the other way round. The testbench checks both properties on every clock.

## 10. Sticky overflow / underflow flags

The FIFO already ignores a write when full and a read when empty. The paper (§3.4) recommends also recording that such an attempt happened, because it indicates a bug in the surrounding logic:

```verilog
always @(posedge wclk or negedge wrst_n_i)
    if (!wrst_n_i)            woverflow <= 1'b0;
    else if (winc && wfull)   woverflow <= 1'b1;   // stays set until reset
```

`runderflow` works the same way in the read domain.

## 11. Reset

- `wrst_n` resets the write domain and `rrst_n` the read domain. Assert both together: resetting one side while the other keeps running leaves the pointers inconsistent.
- Asynchronous reset of the pointers is safe even though many bits change at once, because during reset the FIFO holds no valid data (§5.5).
- What matters is the **release**: if a reset is released close to a clock edge, some flops may leave reset one cycle later than others. With `RESET_SYNC = 1` (default), `reset_sync.v` asserts each reset immediately and releases it on its own clock (§5.5, Mills & Cummings). Vivado then times the release as recovery/removal checks, which pass in the implemented design.
- The FIFO leaves reset `SYNC_STAGES` clock edges after the external reset is released. Writes in that window are ignored.

## 12. Memory

`fifomem.v` follows Example 3 of the paper: a synchronous write on `wclk`, gated by `winc && !wfull`, and an asynchronous read `rdata = mem[raddr]`.

- On Xilinx FPGAs this maps to **distributed (LUT) RAM** (`RAM32M` / `RAM32X1D` in the Spartan-7 netlist). It is a simple dual-port memory: one write port and one read port.
- The asynchronous read is what gives first-word fall-through: `rdata` shows the word at `raddr` without a read cycle.
- Distributed RAM is ideal for small depths. For large depths, block RAM with a registered read would be more efficient. That needs one cycle of read latency and is listed as future work (paper §6.2).

## 13. Measured timing

Cycle-by-cycle traces from simulation (`DEPTH = 16`, Gray style, wclk = 10 ns, rclk = 17 ns, `SYNC_STAGES = 2`).

**Write into an empty FIFO** (written at the wclk edge at 145.0 ns):

| rclk edge (ns) | `sync_reg[0]` | `sync_reg[1]` | `rfill` | `rempty` |
|---|---|---|---|---|
| 145.8 | `00001` | `00000` | 0 | 1 |
| 162.8 | `00001` | `00001` | 0 | 1 |
| 179.8 | `00001` | `00001` | 1 | **0** |

`rempty` clears on the **3rd** read-clock edge after the write (`SYNC_STAGES + 1`). `rdata` already shows the word, but it is only valid once `rempty` = 0.

**Fill to full, try to write once more, then read one word** (`ALMOST_FULL_MARGIN = 4`):

| wclk edge (ns) | Event | `wfill` | `walmost_full` | `wfull` | `woverflow` |
|---|---|---|---|---|---|
| 475 | 12th write | 12 | **1** | 0 | 0 |
| 515 | 16th write | 16 | 1 | **1** | 0 |
| 525 | Write attempted while full (ignored) | 16 | 1 | 1 | **1** |
| ≈554 (rclk) | One word read | | | | |
| 565 | New read pointer arrives through `sync_r2w` | 16 | 1 | 1 | 1 |
| 575 | | 15 | 1 | **0** | 1 (sticky) |

`walmost_full` asserts exactly when 4 or fewer free words remain. `wfull` asserts on the write that fills the FIFO and clears 3 write-clock edges after the read. `woverflow` stays set.

## 14. CDC constraints

The RTL is only safe if the routed design keeps the crossing fast and the bits of each Gray pointer close together. `constraints/` enforces this:

| Constraint | Purpose |
|---|---|
| `set_max_delay -datapath_only <source period>` on each Gray bus | A new pointer value arrives before the next one is launched |
| `set_bus_skew <smaller period>` on each Gray bus | All bits of one pointer value arrive within one clock of each other, so the synchronizer never sees a mix of two values |
| `ASYNC_REG` on every synchronizer | Keeps each chain placed together and unoptimized |
| No `set_clock_groups` / blanket `set_false_path` | Those would override and silently remove the two constraints above |

Implemented on Spartan-7: bus skew 0.825 ns and 0.755 ns against a 10 ns limit. `report_cdc` shows every crossing synchronized with `ASYNC_REG`, and the expected CDC-6 (multi-bit Gray bus) is waived with this justification. See the README for the full sign-off.

## 15. Common pitfalls

| Pitfall | What goes wrong | How this design avoids it |
|---|---|---|
| Synchronizing a binary pointer | Multi-bit change sampled mid-transition gives a pointer that never existed | Gray pointers, or a held binary pointer with handshake |
| Using the Gray pointer's lower bits to address memory | Wrong addresses after the MSB wraps (§5.2, Fig. 6) | Memory is addressed by the binary register |
| Full test by inverting only the MSB | Wrong for reflected Gray code | MSB **and** 2nd MSB inverted |
| Combinational full/empty from current pointers | One cycle late, and glitchy outputs | Registered flags from the next pointer |
| Clock groups or false paths on the pointer buses | The tool may route the bits with any skew | Max delay + bus skew, no clock groups |
| Assuming a write was accepted without checking `wfull` | The FIFO ignores a write while full (memory and pointer are both gated, paper Rev 1.2), so the word is not stored | `winc` may come straight from a register, as Rev 1.2 intends, but the sender must keep the word until it sees `wfull = 0` on the accepting edge, or drive `winc = valid & ~wfull`. `woverflow` flags any dropped write |
| Releasing reset asynchronously | Flops leave reset on different cycles | `reset_sync`: asynchronous assert, synchronous release |
| Trusting RTL simulation for CDC | RTL simulation cannot show metastability | Constraints, `report_cdc`, and in future a hardware test |

## 16. Differences from the paper

The Gray-style core follows the paper's FIFO1 code (Examples 2–7). These are the deliberate differences:

| Topic | Paper | This design | Why |
|---|---|---|---|
| Module / parameter names | `fifo1`, `DSIZE`, `ASIZE`, `rq2_wptr`, `wq2_rptr` | `async_fifo`, `DATA_WIDTH`, `ADDR_WIDTH` (from `DEPTH`), `wptr_gray_sync`, `rptr_gray_sync` | Descriptive names; behaviour unchanged |
| Instance names | Same as the module names (§6.1) | `u_` prefix (`u_wptr_full`, …) | Common FPGA convention; the constraint files rely on these names |
| Synchronizer depth | Fixed 2 flops (§5.1, §6.3–6.4) | `SYNC_STAGES`, default 2 | Allows 3 stages for very fast clocks; default matches the paper |
| Static timing of the crossings | Set false paths on all `r*` / `w*` signals (§6.3–6.4) | `set_max_delay -datapath_only` + `set_bus_skew` on each Gray bus | A plain false path lets the tool route the Gray bits with any delay and skew. Modern FPGA practice bounds both, which keeps the one-bit-change guarantee true after routing |
| FIFO depth | Power of 2 (§3.2) | Any `DEPTH ≥ 2`, via the binary handshake of §2.3 / §7.0 | Uses the paper's own alternative for non-power-of-2 depths |
| Handshake form | Ready/acknowledge with ready cleared and re-sampled (§2.3) | Toggle (two-phase) req/ack | Equivalent safety, fewer states |
| Almost-full / almost-empty | Described, not implemented; sketch uses a registered `wptr + 4` (§5.6) | Implemented as a direct binary difference with configurable margins | Same principle, configurable, no extra pointer register |
| Overflow / underflow flags | Suggested (§3.4), not in the RTL | Implemented: `woverflow`, `runderflow` | As the paper recommends for a "safe, general purpose FIFO" |
| Reset release | Assumed to be synchronized outside the FIFO (§5.5, ref. [2]) | Optional internal `reset_sync` (`RESET_SYNC = 1`) | Makes the FIFO safe to drop into a design without extra reset logic |
| Memory | `ifdef VENDORRAM` option for an instantiated RAM (§6.2) | Behavioural RAM only (LUT RAM on FPGA) | Vendor/block-RAM option is future work |
| Verification | Behavioural reference model `beh_fifo` (§2.4); gate-level simulation with back-annotation suggested (§8.0) | Self-checking scoreboard plus per-clock flag invariants over 144 configurations; post-route STA and `report_cdc` in Vivado | Checks data and every flag on every clock; gate-level simulation not done |

## 17. References

1. C. E. Cummings, "Simulation and Synthesis Techniques for Asynchronous FIFO Design," SNUG San Jose 2002, Rev 1.3.
2. C. E. Cummings and D. Mills, "Synchronous Resets? Asynchronous Resets? I am so confused! How will I ever know which to use?," SNUG San Jose 2002.
3. C. E. Cummings and P. Alfke, "Simulation and Synthesis Techniques for Asynchronous FIFO Design with Asynchronous Pointer Comparisons," SNUG San Jose 2002.
4. Xilinx UG903, *Vivado Design Suite User Guide: Using Constraints*.
