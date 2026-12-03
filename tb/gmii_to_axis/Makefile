# Verilator test of rtl/zed/gmii_to_axis.sv: every captured frame comes out whole and in
# order, overflow drops whole frames only, and flush ends the stream with one tlast.
#
#   make                     build and run, seed 1
#   make SEED=7 ROUNDS=40    other seed, longer run

ROOT   := $(abspath ../..)
BUILD  ?= ./build
RTL    ?= $(ROOT)/rtl/zed/gmii_to_axis.sv
SEED   ?= 1
ROUNDS ?= 12

.PHONY: run clean

run: $(BUILD)/Vgmii_to_axis
	$(BUILD)/Vgmii_to_axis $(SEED) $(ROUNDS)

$(BUILD)/Vgmii_to_axis: tb.cpp $(RTL)
	verilator --cc --exe --build -j 1 -O2 -Wno-fatal --Mdir $(BUILD) \
	    --top-module gmii_to_axis -CFLAGS "-std=c++20" \
	    $(RTL) $(abspath tb.cpp)

clean:
	rm -rf build
