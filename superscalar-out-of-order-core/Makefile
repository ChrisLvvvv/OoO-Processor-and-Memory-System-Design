# Verilator flow (default). ModelSim: scripts/run_modelsim.do
#   make                 build and run all tests (optimized config)
#   make baseline        same, with all optimizations off
#   make test TEST=<name> [SEED=n NRAND=n RAND_ID=n]
#   make clean

TEST  ?= all
SEED  ?= 1
NRAND ?= 1000
ARGS  ?=

RTL := $(shell cat scripts/files.f)
TB  := tb/tb_top.sv
VFLAGS := --binary --timing -j 0 --top-module tb_top

OPT  := build/opt/Vtb_top
BASE := build/base/Vtb_top

.PHONY: all test baseline modelsim clean

all: test

$(OPT): $(RTL) $(TB)
	mkdir -p build/opt
	verilator $(VFLAGS) --Mdir build/opt $(RTL) $(TB)

$(BASE): $(RTL) $(TB)
	mkdir -p build/base
	verilator $(VFLAGS) --Mdir build/base \
	  -GOPT_STORE_EARLY=0 -GOPT_FAST_STORE_READY=0 -GOPT_MUL_PIPELINED=0 $(RTL) $(TB)

test: $(OPT)
	$(OPT) +TEST=$(TEST) +SEED=$(SEED) +NRAND=$(NRAND) $(ARGS)

baseline: $(BASE)
	$(BASE) +TEST=$(TEST) +SEED=$(SEED) +NRAND=$(NRAND) $(ARGS)

clean:
	rm -rf build work transcript vsim.wlf

modelsim:
	vsim -c -do scripts/run_modelsim.do
