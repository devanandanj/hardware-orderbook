# Verilator test of rtl/zed/axis_to_gmii.sv: whole frames out with preamble, no pause
# inside a frame, and the set inter-frame gap, under random stream stalls.
#
#   make                     build and run, seed 1
#   make SEED=7 ROUNDS=40    other seed, longer run

ROOT   := $(abspath ../..)
BUILD  ?= ./build
RTL    ?= $(ROOT)/rtl/zed/axis_to_gmii.sv
SEED   ?= 1
ROUNDS ?= 12

.PHONY: run clean

run: $(BUILD)/Vaxis_to_gmii
	$(BUILD)/Vaxis_to_gmii $(SEED) $(ROUNDS)

$(BUILD)/Vaxis_to_gmii: tb.cpp $(RTL)
	verilator --cc --exe --build -j 1 -O2 -Wno-fatal --Mdir $(BUILD) \
	    --top-module axis_to_gmii -CFLAGS "-std=c++20" \
	    $(RTL) $(abspath tb.cpp)

clean:
	rm -rf build
