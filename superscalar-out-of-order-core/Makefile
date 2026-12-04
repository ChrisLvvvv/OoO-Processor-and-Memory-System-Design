# Verilator flow. ModelSim: scripts/run_modelsim.do
#
# CFG is three bits: OPT_STORE_EARLY, OPT_FAST_STORE_READY, OPT_MUL_PIPELINED
#   make                          all tests, CFG=111 (optimized)
#   make baseline                 all tests, CFG=000 (original behavior)
#   make test CFG=101 TEST=<name> [SEED=n NRAND=n RAND_ID=n VERBOSE=1]
#   make regress                  all tests in all 8 configs
#   make bench                    regenerate results/benchmark.csv and the ablation table
#   make clean

CFG     ?= 111
TEST    ?= all
SEED    ?= 1
NRAND   ?= 1000
RAND_ID ?= -1
VERBOSE ?= 0
ARGS    ?=

SHELL := /bin/bash

RTL := $(shell cat scripts/files.f)
TB  := tb/tb_top.sv
CFGS := 000 001 010 011 100 101 110 111

bit = $(word $(2),$(subst 0,0 ,$(subst 1,1 ,$(1))))
VFLAGS = --binary --timing -j 0 --top-module tb_top \
  -GOPT_STORE_EARLY=$(call bit,$(1),1) \
  -GOPT_FAST_STORE_READY=$(call bit,$(1),2) \
  -GOPT_MUL_PIPELINED=$(call bit,$(1),3)

RUN_ARGS = +TEST=$(TEST) +SEED=$(SEED) +NRAND=$(NRAND) +RAND_ID=$(RAND_ID) \
  $(if $(filter 1,$(VERBOSE)),+VERBOSE) $(ARGS)

.PHONY: all test baseline regress bench modelsim clean
.SECONDARY:

all: test

build/cfg%/Vtb_top: $(RTL) $(TB)
	mkdir -p build/cfg$*
	verilator $(call VFLAGS,$*) --Mdir build/cfg$* $(RTL) $(TB) > build/cfg$*.log

test: build/cfg$(CFG)/Vtb_top
	$< $(RUN_ARGS)

baseline:
	$(MAKE) test CFG=000

regress: $(foreach c,$(CFGS),build/cfg$(c)/Vtb_top)
	@set -eo pipefail; for c in $(CFGS); do \
	  echo "== CFG $$c"; \
	  build/cfg$$c/Vtb_top +TEST=all +SEED=$(SEED) +NRAND=$(NRAND) | grep -E "^(PASS  random|FAIL|ALL|%)"; \
	done

bench: $(foreach c,$(CFGS),build/cfg$(c)/Vtb_top)
	mkdir -p results
	echo "config,opt_store_early,opt_fast_store_ready,opt_mul_pipelined,benchmark,instructions,cycles,ipc,rob_full_stall,add_rs_full_stall,mul_rs_full_stall,lsq_full_stall,cdb_contention,add_busy_pct,mul_busy_pct,lsu_busy_pct" > results/benchmark.csv
	@set -eo pipefail; for c in $(CFGS); do \
	  build/cfg$$c/Vtb_top +TEST=bench +CSV=results/benchmark.csv > /dev/null; \
	  build/cfg$$c/Vtb_top +TEST=random +SEED=1 +NRAND=1000 +CSV=results/benchmark.csv > /dev/null; \
	done
	python3 scripts/ablation.py results/benchmark.csv > results/ablation.md
	cat results/ablation.md

modelsim:
	vsim -c -do scripts/run_modelsim.do

clean:
	rm -rf build work transcript vsim.wlf
