# ZedBoard bitstream and hardware platform for Vitis. Needs Vivado's settings64.sh sourced.
#
#   make LOCATE=7397 BASE=3000000     build/7397-3000000/{zed.bit,zed.xsa,timing.rpt,util.rpt}

ROOT   := $(abspath ..)
LOCATE ?= 1
BASE   ?= 1000000
BUILD  ?= build/$(LOCATE)-$(BASE)
SRC    := $(wildcard $(ROOT)/rtl/*.sv $(ROOT)/rtl/zed/* $(ROOT)/ethernet/rtl/*.sv) build.tcl zed.xdc

.PHONY: all clean

all: $(BUILD)/zed.xsa

$(BUILD)/zed.xsa: $(SRC)
	mkdir -p $(BUILD)
	vivado -mode batch -nojournal -log $(BUILD)/vivado.log -source build.tcl -tclargs $(LOCATE) $(BASE) $(abspath $(BUILD))

clean:
	rm -rf build .Xil
