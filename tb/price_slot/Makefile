# Verilator test of rtl/price_slot.sv against golden's PriceToSlot.
#
#   make             build and run, seed 1

ROOT   ?= $(abspath ../..)
BUILD  ?= ./build
RTL    ?= $(ROOT)/rtl/price_slot.sv
SEED   ?= 1

.PHONY: run clean

run: $(BUILD)/Vprice_slot
	$(BUILD)/Vprice_slot $(SEED)

$(BUILD)/Vprice_slot: tb.cpp $(RTL) $(ROOT)/golden/src/pricebook.cpp
	verilator --cc --exe --build -j 1 -O2 -Wno-fatal --Mdir $(BUILD) \
	    --top-module price_slot -I$(ROOT)/spec/generated \
	    -CFLAGS "-std=c++20 -I$(ROOT)/golden/include" \
	    $(RTL) $(abspath tb.cpp) $(ROOT)/golden/src/pricebook.cpp

clean:
	rm -rf build
