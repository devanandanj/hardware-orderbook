# SystemVerilog to Verilog for ISE, whose XST reads no SystemVerilog and is
# the only synthesizer for Virtex-5. The .sv files stay the source of truth;
# build/ is generated.
#
#   make          convert into build/
#   make check    convert, then rerun the block tests on the generated Verilog
#   make bit HOST_MAC=60cf84d09505 LOCATE=7397 BASE=3000000
#                 board build for a host NIC and symbol; unset ones keep xupv5_top's defaults
#   make timing PERIOD=7.5
#                 place and route with the 125 MHz clocks tightened; bit does this, so the
#                 bitstream itself carries 0.5 ns of slack (PAR stops improving once a constraint is met)
#
# Needs sv2v and, for check, iverilog and verilator.

ROOT   := $(abspath ..)
SV2V   ?= sv2v
BOOK   := $(addprefix $(ROOT)/rtl/,orderbook_top.sv ingress.sv egress.sv async_fifo.sv book.sv order_table.sv price_slot.sv price_book.sv)
ETH    := $(wildcard $(ROOT)/ethernet/rtl/*.sv)
BOARD  := $(ROOT)/rtl/xupv5_top.sv
PART   := xc5vlx110t-ff1136-1
EFFORT ?= std
PERIOD ?= 8
GENERICS := $(strip $(if $(HOST_MAC),HOST_MAC=48'h$(HOST_MAC)) $(if $(LOCATE),LOCATE=$(LOCATE)) $(if $(BASE),BASE_PRICE=$(BASE)))
INC    := $(ROOT)/rtl/book_pkg.sv $(ROOT)/spec/generated/itch_defs.vh

.PHONY: all check timing bit clean

all: build/.stamp

build/.stamp: $(BOOK) $(ETH) $(BOARD) $(INC)
	mkdir -p build/board
	$(SV2V) -I$(ROOT)/rtl -I$(ROOT)/spec/generated $(BOOK) -w build
	$(SV2V) $(ETH) -w build
	$(SV2V) $(BOARD) -w build/board
	python3 xst_fix.py build/*.v build/board/*.v
	touch $@

check: all
	iverilog -g2001 -t null build/*.v
	for t in ingress order_table price_slot price_book; do \
	    $(MAKE) -C $(ROOT)/tb/$$t clean && \
	    $(MAKE) -C $(ROOT)/tb/$$t RTL=$(CURDIR)/build/$$t.v || exit 1; \
	    $(MAKE) -C $(ROOT)/tb/$$t clean; \
	done
	$(MAKE) -C $(ROOT)/tb/egress clean
	$(MAKE) -C $(ROOT)/tb/egress RTL="$(addprefix $(CURDIR)/build/,egress.v async_fifo.v)"
	$(MAKE) -C $(ROOT)/tb/egress clean
	$(MAKE) -C $(ROOT)/tb/top clean
	$(MAKE) -C $(ROOT)/tb/top RTL="$(wildcard $(CURDIR)/build/*.v)"
	$(MAKE) -C $(ROOT)/tb/top clean
	$(MAKE) -C $(ROOT)/tb/book clean
	$(MAKE) -C $(ROOT)/tb/book \
	    RTL="$(addprefix $(CURDIR)/build/,book.v order_table.v price_slot.v price_book.v)"
	$(MAKE) -C $(ROOT)/tb/book clean

timing: all
	mkdir -p build/ise
	cd build/ise && ls $(CURDIR)/build/*.v $(CURDIR)/build/board/*.v | sed 's/^/verilog work /' > top.prj
	cd build/ise && echo "run -ifn top.prj -ifmt mixed -top xupv5_top -p $(PART) -ofn xupv5_top.ngc -opt_mode speed $(if $(GENERICS),-generics {$(GENERICS)})" > top.xst
	cd build/ise && xst -ifn top.xst
	sed 's/PERIOD "rx_clk" 8 ns/PERIOD "rx_clk" $(PERIOD) ns/' xupv5.ucf > build/ise/top.ucf
	printf 'NET "pll_clk" TNM_NET = "pll_clk";\nTIMESPEC "TS_pll_clk" = PERIOD "pll_clk" $(PERIOD) ns HIGH 50%%;\n' >> build/ise/top.ucf
	cd build/ise && ngdbuild -uc top.ucf -p $(PART) xupv5_top.ngc
	cd build/ise && map -w -p $(PART) -pr b -ol $(EFFORT) -o map.ncd xupv5_top.ngd
	cd build/ise && par -w -ol $(EFFORT) map.ncd par.ncd
	cd build/ise && trce -v 10 -u 10 par.ncd map.pcf -o timing.twr

bit: EFFORT = high
bit: PERIOD = 7.5
bit: timing
	cd build/ise && bitgen -w par.ncd xupv5_top.bit

clean:
	rm -rf build
