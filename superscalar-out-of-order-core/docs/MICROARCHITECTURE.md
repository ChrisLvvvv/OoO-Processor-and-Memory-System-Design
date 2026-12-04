# Microarchitecture

## Block diagram

```mermaid
flowchart TD
    IQ["Instruction queue (16)"] --> DEC["2 decoders"]
    DEC --> RN["Rename + dispatch (2-wide)"]
    RN --> ROB["ROB (8)"]
    RN --> ARS["ADD RS (4)"]
    RN --> MRS["MUL RS (4)"]
    RN --> LSQ["LSQ (4, FIFO)"]
    ARS --> ADD["Adder, 4 cycles"]
    MRS --> MUL["Multiplier, 6 cycles"]
    LSQ --> LSU["LSU, 2 cycles + 64-word memory"]
    ADD --> CDB["CDB (1 per cycle, oldest first)"]
    MUL --> CDB
    LSU --> CDB
    LSU -->|store ready| ROB
    CDB --> ROB
    CDB -->|wakeup| ARS
    CDB -->|wakeup| MRS
    CDB -->|wakeup| LSQ
    ROB -->|commit, 2-wide| RF["Register file + RAT"]
    RF --> RN
```

There is no PC, branch, exception or speculation. The program is preloaded
into the instruction queue and every dispatched instruction retires.

## Cycle model

All state updates on the rising edge. Each cycle the control logic decides,
from the current state:

1. **Commit** the ready prefix (0, 1 or 2) at the ROB head.
2. **CDB**: grant the oldest pending ADD/MUL/LW result (age = `tag - rob_head`).
3. **Issue**: each RS picks its oldest entry with both operands ready; the LSQ
   head issues if it is ready. A unit can accept a new op on the same edge its
   result is granted.
4. **Dispatch** up to two instructions in order. Free space counts slots freed
   by this cycle's commit and issue. If lane 0 cannot dispatch, lane 1 does not.

A source operand is resolved in this order:

1. unused or x0: value 0
2. lane 1 reading lane 0's destination: wait on lane 0's new tag
3. RAT empty after this cycle's commits: register file value (commit values bypassed)
4. producer result on the CDB this cycle: take it
5. producer already complete in the ROB: take its value
6. otherwise wait on the producer tag

Operands woken by the CDB at edge N can issue at edge N+1. A result written to
the ROB at edge N can retire at edge N+1 at the earliest.

### Latency (N = issue edge)

| Op | Result on CDB | Earliest retire | Notes |
|---|---|---|---|
| ADD | N+4 | N+5 | |
| MUL | N+6 | N+7 | pipelined: next MUL can issue at N+1 |
| LW  | N+2 | N+3 | memory read on edge N+1 |
| SW  | - | N+2 (opt) / N+3 (baseline) | memory write on edge N+1 |
| NOP | - | dispatch+1 | ready at allocation |

## Baseline vs optimized

| Parameter | Baseline (0) | Optimized (1) |
|---|---|---|
| `OPT_STORE_EARLY` | SW issues only when its tag equals the ROB head after this cycle's commits | SW issues as soon as base and data are ready |
| `OPT_FAST_STORE_READY` | ROB ready one edge after the memory write (registered pulse) | ROB ready on the memory-write edge |
| `OPT_MUL_PIPELINED` | one MUL in flight; next issue after its result is granted | 6 stages, one new MUL per cycle; a stage holds when the next one is full |

Why early store issue is safe: nothing is speculative, so every store will
retire anyway, and the LSQ issues loads and stores strictly in program order,
so a later load still sees the store's data. The cost is only that memory is
updated before the store retires, which does not matter without exceptions.

## Module interfaces

| Module | Main inputs | Main outputs |
|---|---|---|
| `top` | clk, reset, IQ/register/memory preload ports | `retire_valid[1:0]`, `retire_rd[1:0]`, `retire_value[1:0]`, `mem_write_valid/addr/data`, `done` |
| `instruction_queue` | preload, `shift_count` | two head words, count |
| `decoder` | instruction word | `uop_t` (op, rd, rs1, rs2, imm, flags) |
| `rename_regfile` | two uops, lane 0 tag, commits, CDB, ROB entries, renames | four resolved operands, register file, RAT |
| `rob` | two allocations, CDB, store ready | two commit bundles, head, tail, count |
| `rs_bank` | two allocations, CDB, `issue_accept`, ROB head | selected oldest ready entry, count |
| `lsq` | two allocations, CDB, `pop` | head entry, count |
| `adder_fu` / `multiplier_fu` | start, tag, operands, grant | `can_accept`, `result_pending`, tag, result |
| `lsu` | start, store flag, tag, base, data, imm, grant | `can_accept`, load result, store ready, memory write |

`retire_rd` is 0 for instructions that do not write a register (SW, NOP, or
rd = x0). Retirement lanes are in program order.

## Verification

`tb/tb_top.sv` runs every program on a sequential reference model and checks
each cycle: operand values at issue, CDB values, memory writes and retirement
(through the top-level ports) against the reference, oldest-first selection in
both RSs and the CDB, and structural invariants. Final registers and memory are
compared after drain. Any failure ends the simulation with `$fatal`.
