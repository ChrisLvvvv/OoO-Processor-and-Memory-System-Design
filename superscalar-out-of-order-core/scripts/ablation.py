#!/usr/bin/env python3
"""Ablation table from results/benchmark.csv.

Prints cycles for every config and benchmark, then splits the total cycle
reduction on the random suite (000 -> 111) between the three optimizations.
'Alone' is the gain of turning one option on from the baseline, 'last' is the
loss of turning it off from the full config, and 'share' is the average
marginal gain over all orders the options can be turned on (Shapley value),
which adds up exactly to the total.
"""
import csv
import itertools
import sys

NAMES = ["OPT_STORE_EARLY", "OPT_FAST_STORE_READY", "OPT_MUL_PIPELINED"]

rows = list(csv.DictReader(open(sys.argv[1] if len(sys.argv) > 1 else "results/benchmark.csv")))
cycles = {(r["config"], r["benchmark"]): int(r["cycles"]) for r in rows}
ipc = {(r["config"], r["benchmark"]): r["ipc"] for r in rows}
configs = sorted({r["config"] for r in rows})
benches = list(dict.fromkeys(r["benchmark"] for r in rows))

print("## Cycles per config\n")
print("| config | " + " | ".join(benches) + " |")
print("|---|" + "---|" * len(benches))
for c in configs:
    cells = [f"{cycles[(c, b)]} ({ipc[(c, b)]})" for b in benches]
    print(f"| {c} | " + " | ".join(cells) + " |")
print("\nCells are cycles (IPC). Config bits: STORE_EARLY, FAST_STORE_READY, MUL_PIPELINED.\n")


def cfg(bits):
    return "".join("1" if b else "0" for b in bits)


def attribution(bench):
    base = cycles[("000", bench)]
    full = cycles[("111", bench)]
    out = []
    for f in range(3):
        alone = base - cycles[(cfg([i == f for i in range(3)]), bench)]
        last = cycles[(cfg([i != f for i in range(3)]), bench)] - full
        share = 0.0
        orders = list(itertools.permutations(range(3)))
        for order in orders:
            on = [False] * 3
            for g in order:
                if g == f:
                    before = cycles[(cfg(on), bench)]
                    on[g] = True
                    share += before - cycles[(cfg(on), bench)]
                    break
                on[g] = True
        out.append((NAMES[f], alone, last, share / len(orders)))
    return base, full, out


base, full, out = attribution("random")
total = base - full
print("## Where the random-suite gain comes from\n")
print(f"Baseline {base} cycles, optimized {full} cycles, "
      f"reduction {total} ({100.0 * total / base:.1f}%).\n")
print("| option | alone | last | share | share of baseline |")
print("|---|---|---|---|---|")
for name, alone, last, share in out:
    print(f"| {name} | {alone} | {last} | {share:.1f} | {100.0 * share / base:.1f}% |")

print("\n## Share of each option per benchmark (cycles saved)\n")
print("| benchmark | baseline | optimized | reduction | " + " | ".join(NAMES) + " |")
print("|---|---|---|---|" + "---|" * len(NAMES))
for bench in benches:
    base, full, out = attribution(bench)
    shares = " | ".join(f"{s:.1f}" for _, _, _, s in out)
    print(f"| {bench} | {base} | {full} | {100.0 * (base - full) / base:.1f}% | {shares} |")
