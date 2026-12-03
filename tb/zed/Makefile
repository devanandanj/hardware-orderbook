# Verilator run of rtl/zed/zed_core.sv as the board will run it: frames.bin in through
# axis_to_gmii, the order book, gmii_to_axis out to out.bin, checked by recv.py --file.
#
#   make MOLD=feed.mold LOCATE=7397 BASE=3000000 GOLDEN=snapshot.bin
#   make ... BAD_FCS="100 2000"    flip the FCS of those frames; recv.py must report book_tainted
#
# GAP is the idle between input frames: a frame of 70 small messages makes 70 snapshots of
# 114 GMII cycles each, so a smaller gap can overflow the snapshot FIFO.

ROOT    := $(abspath ../..)
MOLD    ?=
GOLDEN  ?=
LOCATE  ?= 1
BASE    ?= 1000000
SEED    ?= 1
RX_PS   ?= 8000
TX_PS   ?= 7900
GAP     ?= 8000
BAD_FCS ?=
RTL     ?= $(addprefix $(ROOT)/rtl/,book_pkg.sv orderbook_top.sv ingress.sv book.sv order_table.sv price_slot.sv price_book.sv egress.sv async_fifo.sv) \
           $(wildcard $(ROOT)/ethernet/rtl/*.sv) $(wildcard $(ROOT)/rtl/zed/*.sv)
BUILD   ?= ./build/$(LOCATE)-$(BASE)

.PHONY: run clean

run: $(BUILD)/Vzed_core
	test -n "$(MOLD)" || { echo "set MOLD=path/to/feed.mold"; exit 2; }
	python3 $(ROOT)/host/mold_to_frames.py $(MOLD) $(BUILD)/frames.bin $(addprefix --bad-fcs ,$(BAD_FCS))
	$(BUILD)/Vzed_core $(BUILD)/frames.bin $(BUILD)/out.bin $(SEED) $(RX_PS) $(TX_PS) $(GAP)
	python3 $(ROOT)/host/recv.py --file $(BUILD)/out.bin $(if $(GOLDEN),--golden $(GOLDEN))

$(BUILD)/Vzed_core: tb.cpp $(RTL)
	mkdir -p $(BUILD)
	verilator --cc --exe --build -j 4 -O2 -Wno-fatal --Mdir $(BUILD) \
	    --top-module zed_core -GLOCATE=$(LOCATE) -GBASE_PRICE=$(BASE) \
	    -I$(ROOT)/rtl -I$(ROOT)/spec/generated -CFLAGS "-std=c++20" \
	    $(RTL) $(abspath tb.cpp)

clean:
	rm -rf build
