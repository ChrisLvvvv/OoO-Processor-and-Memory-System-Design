# Simple Cache Controller Design Notes

## Purpose

This module implements a direct-mapped cache controller with write-back and write-allocate behavior. It models the control path between a 32-bit processor-side interface and a 128-bit memory-side block interface.

## Cache Configuration

| Parameter | Value |
|---|---:|
| Cache organization | Direct-mapped |
| Cache capacity | 8 KiB |
| Number of lines | 512 |
| Block size | 16 bytes |
| Words per block | 4 |
| Processor data width | 32 bits |
| Memory block width | 128 bits |

## Address Breakdown

| Field | Width | Address Bits |
|---|---:|---|
| Tag | 19 bits | `[31:13]` |
| Index | 9 bits | `[12:4]` |
| Block offset | 2 bits | `[3:2]` |
| Byte offset | 2 bits | `[1:0]` |

## Controller FSM

The controller uses four states:

| State | Function |
|---|---|
| `IDLE` | Waits for a valid processor request and latches request fields |
| `COMPARE` | Checks valid bit and tag match, then handles read/write hit behavior |
| `WRITEBACK` | Writes the evicted dirty block to memory |
| `ALLOCATE` | Reads the requested 128-bit block from memory and installs it in the cache |

A cache hit completes in the `COMPARE` state. A clean miss goes directly to `ALLOCATE`. A dirty miss first enters `WRITEBACK`, then moves to `ALLOCATE`.

## Verification Coverage

The directed testbench includes:

- Read miss followed by allocation
- Read hit from an allocated block
- Write hit with dirty-bit update
- Read-after-write correctness
- Conflict miss with dirty block eviction
- Write-back correctness after eviction
- Word selection within a 128-bit block

## Known Simplifications

- The memory model is behavioral and only used for simulation.
- The processor request is latched when entering the compare stage.
- Byte-level writes are not modeled; writes update full 32-bit words.
- The testbench is directed rather than randomized.