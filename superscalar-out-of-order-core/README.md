# Two-Wide Out-of-Order Core

A two-wide Tomasulo-style out-of-order core in SystemVerilog, rebuilt from the
ECSE 4780 Project 2 design with a few microarchitecture optimizations.

## Design

- 5-instruction RV32-style subset: `ADD`, `MUL`, `LW`, `SW`, `NOP`
- 16-entry preloaded instruction queue, 2-wide in-order dispatch with register renaming
- 8-entry ROB, 2-wide in-order commit
- 4-entry ADD and MUL reservation stations (oldest-ready-first issue)
- 4-entry FIFO load/store queue
- FUs: 4-cycle adder, 6-cycle multiplier, 2-cycle load/store unit with 64-word data memory
- Single CDB, oldest result wins

Rename resolves each source from (in order): the older lane's new destination,
the register file after this cycle's commits, the current CDB broadcast, or a
completed ROB entry. Otherwise it waits on the producer's ROB tag.

### Optimizations

Each one is a parameter on `top` (default on). Setting all to 0 gives the
original course behavior.

| Parameter | On | Off (original) |
|---|---|---|
| `OPT_STORE_EARLY` | SW issues from the LSQ head as soon as its operands are ready | SW waits until it is the ROB head |
| `OPT_FAST_STORE_READY` | SW marks its ROB entry ready on the memory-write edge | one extra registered cycle |
| `OPT_MUL_PIPELINED` | 6-stage pipelined multiplier, one new op per cycle | one MUL at a time |

Issuing stores early is safe here because there is no speculation or
exception, so every dispatched instruction retires, and the LSQ keeps all
memory operations in program order.

## Files

```
rtl/   ooo_pkg, decoder, instruction_queue, rename_regfile, rob,
       rs_bank, lsq, adder_fu, multiplier_fu, lsu, top
tb/    tb_top.sv (reference model, directed tests, random programs, checkers)
scripts/files.f, scripts/run_modelsim.do
```

## Running

Verilator (5.x):

```
make                        # all tests, optimized config
make baseline               # all tests, optimizations off
make test TEST=mixed_drain  # one test
make test TEST=random SEED=3 NRAND=5000
make test TEST=random RAND_ID=42 ARGS=+VERBOSE   # rerun one random program with a timeline
```

ModelSim / Questa:

```
vsim -c -do scripts/run_modelsim.do
vsim -c -do "set BASELINE 1; do scripts/run_modelsim.do"
```

## Verification

Every test runs against a sequential reference model, and the testbench checks
each cycle that:

- every instruction dispatches, issues, writes back and retires exactly once, in a legal order
- issued operand values, CDB values, store writes and retired values match the reference
- the CDB and both reservation stations always pick the oldest candidate
- no x0 rename/write, no non-contiguous commit, no younger-lane-only dispatch, no waiting on a dead tag
- final registers and all 64 memory words match after drain, and nothing is left in flight

Tests: the 23 original directed cases, 8 extra corner cases (dispatch on the
same edge as the producer's CDB, reading a completed but unretired ROB entry,
tag reuse on a full ROB, pointer wraparound, FU turnover, store/load LSU reuse,
x0 and arithmetic edges, WAW/RAW chains), and 1000 reproducible random
programs of 0 to 16 instructions.

## Results

Total cycles for the 1000 random programs (`SEED=1`, Verilator, all tests
passing in both configs):

| Config | Cycles |
|---|---|
| Original (`make baseline`) | 21489 |
| Optimized (`make`) | 18309 (-14.8%) |
