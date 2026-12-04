# ModelSim / Questa batch run. From superscalar-out-of-order-core/:
#   vsim -c -do scripts/run_modelsim.do
# Options (set before the do file):
#   vsim -c -do "set TEST mixed_drain; do scripts/run_modelsim.do"
#   vsim -c -do "set CFG 000; do scripts/run_modelsim.do"
# CFG bits: OPT_STORE_EARLY, OPT_FAST_STORE_READY, OPT_MUL_PIPELINED

if {![info exists TEST]}  {set TEST all}
if {![info exists SEED]}  {set SEED 1}
if {![info exists NRAND]} {set NRAND 1000}
if {![info exists CFG]}   {set CFG 111}

set GEN "-gOPT_STORE_EARLY=[string index $CFG 0] -gOPT_FAST_STORE_READY=[string index $CFG 1] -gOPT_MUL_PIPELINED=[string index $CFG 2]"

if {[file exists work]} {vdel -lib work -all}
vlib work
vlog -sv -f scripts/files.f tb/tb_top.sv
eval vsim -c -voptargs=+acc work.tb_top $GEN +TEST=$TEST +SEED=$SEED +NRAND=$NRAND
run -all
quit -f
