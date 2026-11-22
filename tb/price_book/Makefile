# Verilator test of rtl/price_book.sv against golden's price book, one build
# per side.
#
#   make                     build and run both sides, seed 1
#   make SEED=7 ROUNDS=100   other seed, longer run

ROOT   ?= $(abspath ../..)
BUILD  ?= ./build
RTL    ?= $(ROOT)/rtl/price_book.sv
SEED   ?= 1
ROUNDS ?= 20

.PHONY: run clean

run: $(BUILD)/0/Vprice_book $(BUILD)/1/Vprice_book
	$(BUILD)/0/Vprice_book 0 $(SEED) $(ROUNDS)
	$(BUILD)/1/Vprice_book 1 $(SEED) $(ROUNDS)

$(BUILD)/%/Vprice_book: tb.cpp $(RTL) $(ROOT)/golden/src/pricebook.cpp
	mkdir -p $(BUILD)/$*
	verilator --cc --exe --build -j 1 -O2 -Wno-fatal --Mdir $(BUILD)/$* \
	    --top-module price_book -GSELL=$* -I$(ROOT)/spec/generated \
	    -CFLAGS "-std=c++20 -I$(ROOT)/golden/include" \
	    $(RTL) $(abspath tb.cpp) $(ROOT)/golden/src/pricebook.cpp

clean:
	rm -rf build
