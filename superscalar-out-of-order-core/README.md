# Two-Wide Out-of-Order Core

A two-wide Tomasulo-style out-of-order core in SystemVerilog, rebuilt from the
ECSE 4780 Project 2 design with three microarchitecture optimizations.

- 5-instruction RV32-style subset: `ADD`, `MUL`, `LW`, `SW`, `NOP`
- 16-entry preloaded instruction queue, 2-wide in-order dispatch with register renaming
- 8-entry ROB, 2-wide in-order commit
- 4-entry ADD and MUL reservation stations, 4-entry FIFO load/store queue
- 4-cycle adder, 6-cycle multiplier, 2-cycle load/store unit with 64-word data memory
- Single CDB, oldest result first
- Retirement port (`retire_valid`, `retire_rd`, `retire_value`, 2 lanes) and memory write port

Details: [docs/MICROARCHITECTURE.md](docs/MICROARCHITECTURE.md)

## Optimizations

Parameters on `top`, all on by default. All off gives the original behavior.

| Parameter | On | Off (original) |
|---|---|---|
| `OPT_STORE_EARLY` | SW issues as soon as its operands are ready | SW waits until it is the ROB head |
| `OPT_FAST_STORE_READY` | SW is ROB-ready on the memory-write edge | one extra cycle |
| `OPT_MUL_PIPELINED` | pipelined multiplier, one new MUL per cycle | one MUL at a time |

## Files

```
rtl/      ooo_pkg, decoder, instruction_queue, rename_regfile, rob,
          rs_bank, lsq, adder_fu, multiplier_fu, lsu, top
tb/       tb_top.sv  reference model, directed tests, microbenchmarks, random programs, checkers
scripts/  files.f, run_modelsim.do, ablation.py
results/  benchmark.csv, ablation.md
docs/     MICROARCHITECTURE.md
```

## Running

Verilator 5.x. `CFG` is three bits: STORE_EARLY, FAST_STORE_READY, MUL_PIPELINED.

```
make                                   # all tests, CFG=111
make baseline                          # all tests, CFG=000
make test CFG=101 TEST=mixed_drain     # one test, one config
make test TEST=random RAND_ID=42 VERBOSE=1   # rerun one random program with a timeline
make regress                           # all tests in all 8 configs
make bench                             # regenerate results/benchmark.csv and results/ablation.md
```

ModelSim / Questa:

```
vsim -c -do scripts/run_modelsim.do
vsim -c -do "set CFG 000; do scripts/run_modelsim.do"
```

A failing run exits with a non-zero status (`$fatal`).

## Tests

- 23 original directed tests and 8 extra corner cases (dispatch on the producer's
  CDB edge, completed-but-unretired producer, tag reuse on a full ROB, pointer
  wraparound, FU turnover, store/load LSU reuse, x0 and arithmetic edges, WAW/RAW chains)
- 5 microbenchmarks: `mul_throughput`, `add_raw_chain`, `store_blocked`, `cdb_pressure`, `mixed_workload`
- 1000 reproducible random programs of 0 to 16 instructions

Every program is checked against a sequential reference model, cycle by cycle
and at the end. GitHub Actions runs the full suite in all 8 configs.

## Results

Verilator 5.020, 1000 random programs with `SEED=1`, all tests passing in all
8 configs. Full data: [results/benchmark.csv](results/benchmark.csv),
[results/ablation.md](results/ablation.md).

| Config | Cycles | IPC |
|---|---|---|
| 000 (original) | 21489 | 0.374 |
| 111 (optimized) | 18309 | 0.439 |

The 3180-cycle (14.8%) reduction, split by averaging each option's gain over
every order of turning the options on:

| Option | Alone | Added last | Share |
|---|---|---|---|
| `OPT_STORE_EARLY` | 1613 | 1231 | 1429 (6.6%) |
| `OPT_MUL_PIPELINED` | 1359 | 1462 | 1418 (6.6%) |
| `OPT_FAST_STORE_READY` | 540 | 113 | 334 (1.6%) |

- Early store issue removes most LSQ-full stalls (546 to 173 cycles), because
  loads behind a store no longer wait for the store to reach the ROB head.
- The pipelined multiplier cuts ROB-full stalls (3129 to 2707 cycles): MULs no
  longer queue behind each other, so the ROB head retires sooner.
- Fast store ready is worth 540 cycles alone but only 113 on top of early
  issue: once stores issue early they are usually done before reaching the
  ROB head, so the extra cycle is hidden.

Microbenchmarks (cycles, original to optimized): `mul_throughput` 99 to 24,
`store_blocked` 49 to 28, `cdb_pressure` 28 to 23, `mixed_workload` 47 to 40,
`add_raw_chain` 82 to 82 (a chain of dependent ADDs is latency bound, so none of the
options help).
