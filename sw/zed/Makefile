SHELL := bash
VITIS ?= $(HOME)/2026.1/Vitis
XSA ?= ../../vivado/build/7397-3000000/zed.xsa
FRAMES ?= $(abspath ../../sd/frames.bin)
OUT ?= $(abspath ../../sd/out.bin)
ENV := source $(VITIS)/settings64.sh &&

HW := build/zed_pfm/export/zed_pfm/hw/sdt
ELF := build/app/build/app.elf
FSBL := build/zed_pfm/export/zed_pfm/sw/boot/fsbl.elf

all: $(ELF)

$(ELF): main.c build.py $(XSA)
	$(ENV) vitis -s build.py $(XSA)

boot: build/BOOT.BIN

build/BOOT.BIN: $(ELF)
	printf 'all:\n{\n [bootloader] %s\n %s\n %s\n}\n' $(FSBL) $(HW)/zed.bit $(ELF) > build/boot.bif
	$(ENV) bootgen -arch zynq -image build/boot.bif -o $@ -w on

run: $(ELF)
	$(ENV) xsdb run.tcl $(HW) $(ELF) "$(FRAMES)" $(OUT)

clean:
	rm -rf build

.PHONY: all boot run clean
