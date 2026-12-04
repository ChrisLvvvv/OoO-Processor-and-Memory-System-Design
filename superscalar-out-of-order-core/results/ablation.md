## Cycles per config

| config | mul_throughput | add_raw_chain | store_blocked | cdb_pressure | mixed_workload | random |
|---|---|---|---|---|---|---|
| 000 | 99 (0.162) | 82 (0.195) | 49 (0.327) | 28 (0.571) | 47 (0.340) | 21489 (0.374) |
| 001 | 24 (0.667) | 82 (0.195) | 49 (0.327) | 23 (0.696) | 47 (0.340) | 20130 (0.399) |
| 010 | 99 (0.162) | 82 (0.195) | 49 (0.327) | 28 (0.571) | 46 (0.348) | 20949 (0.383) |
| 011 | 24 (0.667) | 82 (0.195) | 49 (0.327) | 23 (0.696) | 46 (0.348) | 19540 (0.411) |
| 100 | 99 (0.162) | 82 (0.195) | 28 (0.571) | 28 (0.571) | 41 (0.390) | 19876 (0.404) |
| 101 | 24 (0.667) | 82 (0.195) | 28 (0.571) | 23 (0.696) | 41 (0.390) | 18422 (0.436) |
| 110 | 99 (0.162) | 82 (0.195) | 28 (0.571) | 28 (0.571) | 40 (0.400) | 19771 (0.406) |
| 111 | 24 (0.667) | 82 (0.195) | 28 (0.571) | 23 (0.696) | 40 (0.400) | 18309 (0.439) |

Cells are cycles (IPC). Config bits: STORE_EARLY, FAST_STORE_READY, MUL_PIPELINED.

## Where the random-suite gain comes from

Baseline 21489 cycles, optimized 18309 cycles, reduction 3180 (14.8%).

| option | alone | last | share | share of baseline |
|---|---|---|---|---|
| OPT_STORE_EARLY | 1613 | 1231 | 1429.0 | 6.6% |
| OPT_FAST_STORE_READY | 540 | 113 | 333.5 | 1.6% |
| OPT_MUL_PIPELINED | 1359 | 1462 | 1417.5 | 6.6% |

## Share of each option per benchmark (cycles saved)

| benchmark | baseline | optimized | reduction | OPT_STORE_EARLY | OPT_FAST_STORE_READY | OPT_MUL_PIPELINED |
|---|---|---|---|---|---|---|
| mul_throughput | 99 | 24 | 75.8% | 0.0 | 0.0 | 75.0 |
| add_raw_chain | 82 | 82 | 0.0% | 0.0 | 0.0 | 0.0 |
| store_blocked | 49 | 28 | 42.9% | 21.0 | 0.0 | 0.0 |
| cdb_pressure | 28 | 23 | 17.9% | 0.0 | 0.0 | 5.0 |
| mixed_workload | 47 | 40 | 14.9% | 6.0 | 1.0 | 0.0 |
| random | 21489 | 18309 | 14.8% | 1429.0 | 333.5 | 1417.5 |
