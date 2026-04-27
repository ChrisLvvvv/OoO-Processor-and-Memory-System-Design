# Simple Cache Controller

## Overview

This project implements a direct-mapped cache controller in SystemVerilog. The cache uses a write-back and write-allocate policy, with an FSM-based control path for hit detection, clean miss allocation, dirty block write-back, and memory refill.

## Design Features

- Direct-mapped cache organization
- 8 KiB cache capacity
- 512 cache lines
- 16-byte cache block size
- 32-bit processor-side data interface
- 128-bit memory-side block interface
- Valid and dirty bit tracking per cache line
- Write-back replacement policy
- Write-allocate behavior on write miss
- FSM-based miss handling

## Source Files

| File | Description |
|---|---|
| `src/cache_top.sv` | Cache controller implementation |
| `testbench/testbench.sv` | Directed testbench with a behavioral memory model |
| `docs/design_notes.md` | Design notes and verification summary |

## Verification

The directed testbench exercises read misses, read hits, write hits, dirty conflict misses, write-back behavior, and word selection within a 128-bit block. The memory model adds delayed ready signaling to check the cache controller’s request/response behavior.