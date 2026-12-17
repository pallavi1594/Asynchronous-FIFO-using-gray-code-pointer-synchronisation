# Asynchronous FIFO Design

![License](https://img.shields.io/badge/license-MIT-blue.svg)
![Verilog](https://img.shields.io/badge/language-Verilog--2005-orange.svg)
![Status](https://img.shields.io/badge/status-simulation%20%26%20FPGA%20timing%20verified-green.svg)

A parameterizable **asynchronous FIFO** in Verilog-2005 for passing data safely between two unrelated clock domains. It follows Clifford Cummings' FIFO1 design (SNUG 2002, Rev 1.3) and extends it to **any FIFO depth**: power-of-2 depths use Gray-code pointers, and every other depth uses binary pointers with a req/ack handshake, as the paper describes in sections 2.3 and 7.0.

## Table of Contents

- [Features](#features)
- [Architecture](#architecture)
- [Module Hierarchy](#module-hierarchy)
- [Parameters](#parameters)
- [Interface Signals](#interface-signals)
- [Timing Behaviour](#timing-behaviour)
- [Usage Example](#usage-example)
- [Simulation](#simulation)
- [Verification](#verification)
- [FPGA Implementation](#fpga-implementation)
- [File Structure](#file-structure)
- [Project Status](#project-status)
- [References](#references)
- [Acknowledgments](#acknowledgments)
- [License](#license)

## Features

- ✅ **Any FIFO depth** (`DEPTH >= 2`), not limited to powers of 2
- ✅ **Automatic pointer style**: Gray-code pointers for power-of-2 depths, handshake-transferred binary pointers for all other depths
- ✅ **Configurable** data width and number of synchronizer stages
- ✅ **Registered full/empty flags**, each generated in its own clock domain
- ✅ **First-word fall-through read**: `rdata` is valid whenever `rempty` is low, with no extra read cycle
- ✅ **Almost-full / almost-empty flags and fill levels** in each domain, with configurable margins (paper §5.6)
- ✅ **Overflow/underflow protection**: writes when full and reads when empty are ignored, and **sticky error flags** record that they were attempted (paper §3.4)
- ✅ **Reset synchronizers**: each reset is asserted asynchronously and released on its own clock (paper §5.5)
- ✅ **FPGA-ready**: `ASYNC_REG` on all synchronizers, CDC timing constraints included, implemented on Xilinx Spartan-7 with timing met
- ✅ **Self-checking testbench**: scoreboard plus per-clock flag checks, run as a 144-configuration regression (12 depths × 4 clock ratios × 2 pointer styles, plus almost-flag margins and reset-sync options)

## Architecture

```mermaid
flowchart LR
    subgraph W["Write clock domain (wclk)"]
        WP["wptr_full<br/>write pointer + full flag"]
        SR2W["sync_r2w<br/>read ptr → wclk"]
    end
    subgraph R["Read clock domain (rclk)"]
        RP["rptr_empty<br/>read pointer + empty flag"]
        SW2R["sync_w2r<br/>write ptr → rclk"]
    end
    MEM[("fifomem<br/>DEPTH × DATA_WIDTH<br/>write: wclk · read: async")]

    WP -- "waddr, winc" --> MEM
    RP -- "raddr" --> MEM
    MEM -- "rdata" --> RP
    WP -- "write pointer" --> SW2R
    SW2R -- "synchronized write pointer" --> RP
    RP -- "read pointer" --> SR2W
    SR2W -- "synchronized read pointer" --> WP
```

### Key design concepts

1. **Extra pointer bit.** Pointers are one bit wider than the address. Equal pointers mean empty; equal addresses with different MSBs mean full (paper §2.2).
2. **Pointer crossing.**
   - *Gray style (power-of-2 depth):* the Gray-coded pointer changes one bit at a time and passes through `SYNC_STAGES` flip-flops (paper §4–6).
   - *Handshake style (any depth):* the binary pointer is copied into a holding register and transferred with a toggle req/ack handshake. The register is stable whenever it is captured, so Gray coding is not needed (paper §2.3, §7.0).
3. **Pessimistic flag removal.** `wfull` and `rempty` assert immediately but clear a few cycles late, because each compares against a delayed copy of the other pointer. This is safe: the FIFO can never overflow or underflow (paper §5.4).
4. **Storage.** `fifomem` writes on `wclk` and reads asynchronously (paper Example 3). On Xilinx FPGAs this maps to distributed (LUT) RAM.

## Module Hierarchy

```
async_fifo (top)
├── g_rst_sync — RESET_SYNC = 1
│   └── reset_sync (u_wrst_sync, u_rrst_sync)
├── g_gray  — DEPTH is a power of 2 and >= 4
│   ├── wptr_full          write pointer (binary + Gray) and full flag
│   ├── rptr_empty         read pointer (binary + Gray) and empty flag
│   ├── sync_r2w           Gray read pointer  → wclk domain
│   └── sync_w2r           Gray write pointer → rclk domain
├── g_hs    — any other DEPTH (or FORCE_HANDSHAKE = 1)
│   ├── wptr_full_bin      modulo-DEPTH write pointer and full flag
│   ├── rptr_empty_bin     modulo-DEPTH read pointer and empty flag
│   ├── ptr_handshake_sync (u_hs_r2w)  read pointer  → wclk domain
│   └── ptr_handshake_sync (u_hs_w2r)  write pointer → rclk domain
│       └── sync_bit       req / ack synchronizers
├── fill-level, almost-full/empty and sticky error logic (in async_fifo.v)
└── fifomem                DEPTH-word storage
```

## Parameters

| Parameter         | Default | Description                                                     |
|-------------------|---------|-----------------------------------------------------------------|
| `DATA_WIDTH`      | 8       | Data bus width (bits)                                           |
| `DEPTH`           | 16      | FIFO depth in words: **any value >= 2**                         |
| `SYNC_STAGES`     | 2       | Synchronizer flip-flop stages (>= 2), also used for reset synchronizers |
| `ALMOST_FULL_MARGIN`  | `DEPTH/4` | `walmost_full` = 1 when free words ≤ margin (0 … DEPTH-1)   |
| `ALMOST_EMPTY_MARGIN` | `DEPTH/4` | `ralmost_empty` = 1 when stored words ≤ margin (0 … DEPTH-1) |
| `RESET_SYNC`      | 1       | 1 = internal reset synchronizers (asynchronous assert, synchronous release) |
| `FORCE_HANDSHAKE` | 0       | 1 = use the handshake style even for power-of-2 depths          |
| `ADDR_WIDTH`      | derived | `$clog2(DEPTH)`. **Do not override** (elaboration error if you do) |

| `DEPTH`                 | Pointer style                       | Paper reference |
|-------------------------|-------------------------------------|-----------------|
| 4, 8, 16, 32, …         | Gray code + synchronizers           | §4–6            |
| 2, 3, 5, 10, 100, …     | Binary pointer + req/ack handshake  | §2.3, §7.0      |

**Example configurations**

- 8-bit data, 16 deep (Gray): `DATA_WIDTH=8`, `DEPTH=16`
- 32-bit data, 100 deep (handshake): `DATA_WIDTH=32`, `DEPTH=100`

## Interface Signals

### Write clock domain

| Signal   | Direction | Width          | Description                                        |
|----------|-----------|----------------|----------------------------------------------------|
| `wclk`   | Input     | 1              | Write clock                                        |
| `wrst_n` | Input     | 1              | Write-domain reset, active low (asynchronous)      |
| `winc`   | Input     | 1              | Write request; the word is written if `wfull` = 0  |
| `wdata`  | Input     | `DATA_WIDTH`   | Write data                                         |
| `wfull`  | Output    | 1              | FIFO full (registered)                             |
| `walmost_full` | Output | 1           | Free words ≤ `ALMOST_FULL_MARGIN` (registered)     |
| `wfill`  | Output    | `ADDR_WIDTH+1` | Words stored, as seen by the writer (0 … DEPTH)    |
| `woverflow` | Output | 1              | Sticky: a write was attempted while full. Cleared only by reset |
| `waddr`  | Output    | `ADDR_WIDTH+1` | Write pointer, for debug only                      |

### Read clock domain

| Signal   | Direction | Width          | Description                                        |
|----------|-----------|----------------|----------------------------------------------------|
| `rclk`   | Input     | 1              | Read clock                                         |
| `rrst_n` | Input     | 1              | Read-domain reset, active low (asynchronous)       |
| `rinc`   | Input     | 1              | Read acknowledge: pops the word on `rdata` if `rempty` = 0 |
| `rdata`  | Output    | `DATA_WIDTH`   | Head-of-FIFO data, valid while `rempty` = 0        |
| `rempty` | Output    | 1              | FIFO empty (registered)                            |
| `ralmost_empty` | Output | 1          | Stored words ≤ `ALMOST_EMPTY_MARGIN` (registered)  |
| `rfill`  | Output    | `ADDR_WIDTH+1` | Words stored, as seen by the reader (0 … DEPTH)    |
| `runderflow` | Output | 1             | Sticky: a read was attempted while empty. Cleared only by reset |
| `raddr`  | Output    | `ADDR_WIDTH+1` | Read pointer, for debug only                       |

> **Reset:** assert `wrst_n` and `rrst_n` together. Resetting one side while the other is active corrupts the pointers. With `RESET_SYNC = 1` (default) each reset is released on its own clock `SYNC_STAGES` edges later, so wait a few clocks after reset before the first write. Set `RESET_SYNC = 0` if your system already synchronizes the resets.

## Timing Behaviour

- **Write → read latency.** A word written into an empty FIFO clears `rempty` after the write edge plus:
  - **Gray style:** `SYNC_STAGES + 1` read-clock edges (3 with defaults; measured in simulation).
  - **Handshake style:** a few more read-clock edges, depending on the clock ratio (6 measured at 10 ns : 17 ns).
- **Full/empty clearing.** Both flags clear late, so the writer or reader is held off for a few extra cycles. Capacity is still exactly `DEPTH` words.
- **Fill levels and almost flags.** `wfill`/`walmost_full` and `rfill`/`ralmost_empty` are registered together with `wfull`/`rempty`, so `wfull == (wfill == DEPTH)` and `rempty == (rfill == 0)` always hold. Like full/empty they are pessimistic: the writer may see the FIFO fuller, and the reader emptier, than it really is, never the other way round.
- **Read data.** `rdata` already shows the head word while `rempty` is low. Asserting `rinc` moves to the next word on the next `rclk` edge.

## Usage Example

### Instantiation

```verilog
async_fifo #(
    .DATA_WIDTH (8),
    .DEPTH      (16),      // any depth >= 2
    .SYNC_STAGES(2)
) u_async_fifo (
    // Write side
    .wclk   (write_clk),
    .wrst_n (write_rst_n),
    .winc   (wr_valid & ~fifo_full),
    .wdata  (wr_data),
    .wfull  (fifo_full),
    .walmost_full(),        // optional status outputs,
    .wfill  (),             //   may be left open
    .woverflow(),
    .waddr  (),             // debug, may be left open

    // Read side
    .rclk   (read_clk),
    .rrst_n (read_rst_n),
    .rinc   (rd_ready & ~fifo_empty),
    .rdata  (rd_data),
    .rempty (fifo_empty),
    .ralmost_empty(),
    .rfill  (),
    .runderflow(),
    .raddr  ()              // debug, may be left open
);
```

### Write side

A word is accepted on any `wclk` edge where `winc = 1` and `wfull = 0`. Keep `wr_data` stable until it has been accepted:

```verilog
wire wr_accept = wr_valid & ~fifo_full;   // drive winc with this

always @(posedge write_clk or negedge write_rst_n)
    if (!write_rst_n)   wr_count <= 0;
    else if (wr_accept) wr_count <= wr_count + 1;   // e.g. next data word
```

> The FIFO ignores any write made while `wfull` = 1 (it never corrupts itself). `winc` may come from a register, as the paper's Rev 1.2 intends, but then the sender must keep the word until a clock edge where `wfull` was 0, otherwise that word is not stored. `woverflow` records any such dropped write.

### Read side (first-word fall-through)

`rdata` is valid whenever `rempty = 0`. Use the word, then pop it with `rinc`:

```verilog
wire rd_accept = rd_ready & ~fifo_empty;  // drive rinc with this

always @(posedge read_clk)
    if (rd_accept)
        captured <= rd_data;              // rd_data is valid in the SAME cycle
```

## Simulation

### Vivado xsim (one configuration)

Set `async_fifo_depth_tb` as the simulation top, choose the configuration with generics, and run:

```tcl
set_property top async_fifo_depth_tb [get_filesets sim_1]
set_property generic {DEPTH=16} [get_filesets sim_1]   ;# e.g. {DEPTH=10 AFM=1 RESET_SYNC=0}
launch_simulation
run all
```

The run ends with a line such as
`RESULT DEPTH=16 style=gray ... errors=0 : PASS`.

### Full regression (Icarus Verilog 12+)

Needs a bash shell (Linux, macOS, WSL or Git Bash) and Icarus Verilog 12 or newer. The RTL and testbench compile in strict Verilog-2005 mode (`iverilog -g2005`):

```bash
cd sim
./run_depth_regression.sh
```

It runs all 144 configurations and ends with `ALL CONFIGURATIONS PASSED`.

## Verification

### Self-checking testbench: `sim/async_fifo_depth_tb.v`

A self-checking scoreboard verifies every word for order and value. It also checks for overflow and underflow, checks that exactly `DEPTH` words fit, and runs six random rate mixes. On every clock it also checks:

- `wfull == (wfill == DEPTH)` and `rempty == (rfill == 0)`
- `walmost_full` and `ralmost_empty` agree with the fill levels and margins
- the writer never under-estimates, and the reader never over-estimates, the true fill level
- `woverflow` / `runderflow` set exactly when a write is attempted while full or a read while empty, and stay set

| Swept                 | Values                                         |
|-----------------------|------------------------------------------------|
| `DEPTH`               | 2, 3, 4, 5, 7, 8, 10, 16, 20, 33, 64, 100      |
| wclk : rclk (ns)      | 10:17, 17:10, 10:13.7, 7.3:31                  |
| Pointer style         | Gray (where applicable) and forced handshake   |
| Almost-flag margins   | `DEPTH/4`, plus extremes (1, DEPTH-1) and (DEPTH-1, 1) |
| `RESET_SYNC`          | 1 and 0                                        |

**Results**

- Icarus Verilog 12: 144/144 configurations pass.
- Vivado 2025.2 xsim: `DEPTH=16` (Gray style) and `DEPTH=10` (handshake style) both pass with `errors=0`.
- Deliberately broken versions of the full flag, the almost-full threshold, the overflow flag and the read fill level were each caught.

### Why non-integer clock ratios?

Coprime and non-integer periods (10:17, 10:13.7) make the clock edges drift relative to each other. Write and read edges then line up in many different ways during a run, which integer-ratio clocks (such as 10:20) never do.

### What RTL simulation does *not* prove

RTL simulation has no metastability model, so it cannot show the synchronizers resolving metastable values. CDC safety relies on:

- the standard Gray-code and handshake techniques from the paper,
- timing constraints that bound delay and bit skew on every crossing (see `constraints/`),
- static CDC checks (`report_cdc`) and, later, hardware testing.

## FPGA Implementation

**Target:** Xilinx Spartan-7 `xc7s50csga324-1`, wclk = 10 ns, rclk = 20 ns.

| Check                         | Result                                  |
|-------------------------------|-----------------------------------------|
| Setup (WNS)                   | +6.513 ns                               |
| Hold (WHS)                    | +0.122 ns                               |
| Pulse width (WPWS)            | +3.750 ns                               |
| Reset recovery / removal (internal synchronized resets) | +6.730 ns / +0.799 ns |
| Failing endpoints             | 0                                       |
| wclk → rclk Gray pointer (5 bits) | `MaxDelay 10 ns -datapath_only` applied, slack +8.625 ns  |
| rclk → wclk Gray pointer (5 bits) | `MaxDelay 20 ns -datapath_only` applied, slack +18.873 ns |

**CDC sign-off (`report_cdc`, `report_bus_skew`, `report_exceptions -ignored`)**

| Check | Result |
|-------|--------|
| Bus skew, write pointer (wclk → rclk) | 0.825 ns actual vs 10 ns limit, met |
| Bus skew, read pointer (rclk → wclk)  | 0.755 ns actual vs 10 ns limit, met |
| `report_cdc` | Every crossing goes through a 2-stage `ASYNC_REG` synchronizer with a datapath-only max delay. CDC-6 (multi-bit Gray bus) is reviewed and waived in `async_fifo_cdc_waivers.xdc`. Remaining: 2 × CDC-3 (Info), 0 warnings |
| Ignored timing exceptions | None |

> **About CDC-6:** Vivado reports every multi-bit bus that crosses through `ASYNC_REG` synchronizers, because it cannot tell that the bus is Gray coded. Here it is safe: only one bit changes per clock, and `set_bus_skew` keeps the bits within one clock period of each other.

### Constraints

| File | When to use |
|------|-------------|
| `constraints/async_fifo_clocks.xdc` | Always: clocks, `ASYNC_REG`, memory read path |
| `constraints/async_fifo_cdc_gray.xdc` | Gray style only: `set_max_delay -datapath_only` + `set_bus_skew` on both Gray pointer buses |
| `constraints/async_fifo_cdc_waivers.xdc` | Gray style only, implementation only: CDC-6 waiver for the Gray pointer buses |
| `constraints/async_fifo_cdc_handshake.xdc` | Handshake style only: `set_max_delay -datapath_only` on the holding registers and req/ack bits |

Do **not** add `set_clock_groups -asynchronous` or a blanket `set_false_path` between `wclk` and `rclk`: those override the delay and skew limits above. Pin locations belong in a separate board XDC.

Recommended sign-off commands after implementation:

```tcl
report_exceptions -ignored
report_cdc -details
report_bus_skew
check_timing -verbose
```

## File Structure

```
Asynchronous-FIFO-using-gray-code-pointer-synchronisation/
├── README.md
├── LICENSE
├── .gitignore
├── docs/
│   └── architecture.md          design explanation, measured timing, pitfalls
├── rtl/
│   ├── async_fifo.v            top level, selects the pointer style
│   ├── fifomem.v               FIFO storage
│   ├── wptr_full.v             Gray style: write pointer + full
│   ├── rptr_empty.v            Gray style: read pointer + empty
│   ├── sync_r2w.v              Gray style: read → write synchronizer
│   ├── sync_w2r.v              Gray style: write → read synchronizer
│   ├── wptr_full_bin.v         handshake style: write pointer + full
│   ├── rptr_empty_bin.v        handshake style: read pointer + empty
│   ├── ptr_handshake_sync.v    handshake style: pointer transfer
│   ├── sync_bit.v              single-bit synchronizer
│   └── reset_sync.v            reset synchronizer (async assert, sync release)
├── constraints/
│   ├── async_fifo_clocks.xdc
│   ├── async_fifo_cdc_gray.xdc
│   ├── async_fifo_cdc_waivers.xdc
│   └── async_fifo_cdc_handshake.xdc
└── sim/
    ├── async_fifo_depth_tb.v   self-checking testbench (all features)
    └── run_depth_regression.sh  Icarus regression script
```

## Project Status

- [x] RTL design (Cummings FIFO1, Gray pointers)
- [x] Parametric depth (any `DEPTH >= 2`, handshake pointers)
- [x] Self-checking testbench: 144/144 regression configurations, Gray and handshake styles pass in xsim
- [x] Synthesis and implementation on Spartan-7, timing met
- [x] CDC timing constraints (max delay + bus skew)
- [x] Reset synchronizers (asynchronous assert, synchronous release; paper §5.5)
- [x] Sticky overflow/underflow error flags (paper §3.4)
- [x] Almost-full / almost-empty flags and fill levels (paper §5.6)
- [ ] SVA assertions and formal proof (SymbiYosys)
- [ ] Hardware test on board (PRBS generator/checker, independent clocks)

## References

1. C. E. Cummings, "Simulation and Synthesis Techniques for Asynchronous FIFO Design," SNUG San Jose 2002, Rev 1.3. The Gray-style RTL in this repository follows the paper's FIFO1 design (Examples 2–7).
2. C. E. Cummings and P. Alfke, "Simulation and Synthesis Techniques for Asynchronous FIFO Design with Asynchronous Pointer Comparisons," SNUG San Jose 2002.
3. C. E. Cummings and D. Mills, "Synchronous Resets? Asynchronous Resets? I am so confused! How will I ever know which to use?," SNUG San Jose 2002. Basis of the reset synchronizer.
4. C. E. Cummings, "Clock Domain Crossing (CDC) Design & Verification Techniques Using SystemVerilog," SNUG Boston 2008.
5. Xilinx UG903, *Vivado Design Suite User Guide: Using Constraints*: `set_max_delay -datapath_only`, `set_bus_skew`.

## Acknowledgments

This project builds on [async-fifo](https://github.com/dianluniuniu/async-fifo) by **CHIUKUEI HUANG**, which provided the original Gray-pointer FIFO1 implementation (`wptr_full`, `rptr_empty`, `sync_r2w`, `sync_w2r`, `fifomem`) under the MIT License.

Added in this version: parametric (non-power-of-2) depth with handshake pointer transfer, almost-full/almost-empty flags and fill levels, sticky overflow/underflow flags, reset synchronizers, the synchronizer-depth fix, CDC timing constraints and waivers, the self-checking regression testbench, Spartan-7 implementation and CDC sign-off, and the documentation.

## License

MIT License. See [LICENSE](LICENSE), which keeps the original author's copyright notice as the license requires.

## Contact

**Maintainer:** Pallavi Kolliboyina · [github.com/pallavi1594/Asynchronous-FIFO-using-gray-code-pointer-synchronisation](https://github.com/pallavi1594/Asynchronous-FIFO-using-gray-code-pointer-synchronisation)
