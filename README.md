# OoO Processor and Memory System Design

This repository contains a series of SystemVerilog computer architecture projects focused on cache systems, coherence behavior, superscalar execution, out-of-order scheduling, and precise commit logic.

## Projects

| Project | Area | Description |
|---|---|---|
| Simple Cache Controller | Memory System Design | Direct-mapped write-back cache with write-allocate behavior and FSM-based miss handling. |
| Cache Coherence Protocol | Multiprocessor Architecture | Cache coherence behavior for a multi-core memory system using state transitions and bus-level requests. |
| Superscalar Out-of-Order Core | Processor Microarchitecture | Dispatch, scheduling, execution, and out-of-order behavior. |
| Reorder Buffer and Precise Commit Unit | Out-of-Order Commit Logic | ROB-based in-order commit, completion tracking, exception handling, and flush recovery. |

## Technical Areas

- SystemVerilog
- Computer architecture
- Cache and memory system design
- Cache coherence protocols
- Superscalar execution
- Out-of-order processing
- Reorder buffer design
- Hardware verification

## Repository Structure

- simple-cache-controller/
- cache-coherence-protocol/
- superscalar-out-of-order-core/
- reorder-buffer-precise-commit/

Each project contains cleaned source code, testbenches, waveform evidence, and concise design documentation.