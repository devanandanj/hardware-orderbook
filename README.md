# hardware-orderbook

An FPGA order book for one symbol. It reads NASDAQ ITCH 5.0 messages, framed in
MoldUDP64, from 1G Ethernet. It rebuilds the order book in hardware and sends
back the best bid and offer as one 48-byte UDP packet per book message.

Two targets:

- **XUPV5** (Virtex-5 XC5VLX110T), built with ISE 14.7. Frames come in and go
  out over the board's Ethernet port.
- **ZedBoard** (Zynq XC7Z020), built with Vivado and Vitis 2026.1. The ARM core
  takes the frames from DDR (loaded over JTAG) or the SD card and feeds them
  to the core by DMA, then hands the snapshots back the same way.

**Status:** every block passes in simulation and both builds meet timing at
125 MHz. The ZedBoard runs a real trading day on hardware with every snapshot
matching the golden model. The XUPV5 has not run on a board yet.

![ZedBoard block diagram](docs/orderbook-zed.png)

The green box is the core; the XUPV5 build uses the same RTL, wired straight
to the board's Ethernet PHY.

| Result | Value |
|---|---|
| Book update | 10 to 19 cycles at 125 MHz (80 to 152 ns) |
| Last message byte to book commit | at most 20 cycles (160 ns), the same in simulation and on the ZedBoard |
| Real-day replay | SPY, 2019-07-30 NASDAQ BX, 260,752 messages, all 260,307 snapshots match golden in simulation and on the ZedBoard |
| Fault injection, ZedBoard | two frames with a bad FCS flag the book as tainted from snap_seq 4525, as in simulation |
| Timing, XUPV5 | worst paths 7.458 ns (rx) and 7.311 ns (tx) against an 8 ns clock |
| Timing, ZedBoard | worst setup slack 0.222 ns, hold slack 0.014 ns |
| Size, XUPV5 | 5,261 LUTs (7.6%), 5,321 registers, 65 of 148 block RAMs, 4 DSPs |
| Size, ZedBoard | 9,060 LUTs (17%), 11,806 registers, 69.5 of 140 block RAMs, with the DMA and AXI glue |

How it works and why: [docs/design.md](docs/design.md). Running on the
boards: [docs/boards.md](docs/boards.md).

## Layout

```
rtl/       SystemVerilog design (orderbook_top.sv is the core, xupv5_top.sv the XUPV5 board)
rtl/zed/   ZedBoard glue: AXI-Stream to GMII and back, zed_top.v for the block design
spec/      wire formats and book size in YAML; gen.py writes the constants for all languages
tb/        Verilator benches per block, tb/top and tb/zed for the whole design, tb/uvm (Vivado)
formal/    SymbiYosys proofs of the book state machine
synth/     sv2v conversion, ISE build, pin constraints (xupv5.ucf)
vivado/    ZedBoard block design and bitstream (build.tcl)
sw/zed/    bare-metal ARM program for the ZedBoard, Vitis build, JTAG run
host/      send.py replays a feed to the board, recv.py checks what comes back,
           mold_to_frames.py makes the ZedBoard's feed file
golden/    C++ golden model (submodule)
ethernet/  GMII MAC, IPv4 and UDP front end (submodule)
```

## Tools

| Tool | Tested version | Needed for |
|---|---|---|
| Python 3 + `pip install -r requirements.txt` | 3.11 | spec generator, host tools |
| g++ with C++20, CMake, Verilator | Verilator 5.020 | testbenches, golden model |
| sv2v, Icarus Verilog | sv2v 0.0.13 | `synth/` |
| [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) | | `formal/` |
| Xilinx ISE | 14.7 | XUPV5 bitstream |
| Xilinx Vivado, Vitis (with Zynq-7000) | 2026.1 | ZedBoard bitstream and ARM program, `tb/uvm` |

## Test

```bash
git clone --recursive https://github.com/devanandanj/hardware-orderbook.git
cd hardware-orderbook
python3 spec/gen.py --check && python3 spec/test_spec.py && python3 host/test_host.py
for t in order_table price_slot price_book book ingress egress top axis_to_gmii gmii_to_axis; do make -C tb/$t || break; done
make -C synth check
make -C formal prove cover    # after: source <oss-cad-suite>/environment
tb/uvm/run.sh                 # needs Vivado
```

This is what CI runs. Each bench prints `PASS`; benches take `SEED=` and
`ROUNDS=`.

## A real trading day

Download `20190730.BX_ITCH_50.gz` from NASDAQ's sample ITCH files
(emi.nasdaq.com/ITCH) into `golden/sample/`, then frame one symbol and run the
golden model on it:

```bash
python3 golden/tools/ob.py symbols                      # SPY is locate 7397
python3 golden/tools/ob.py run SPY --base-price 3000000
```

This writes `golden/sample/SPY.mold` (the feed) and `SPY.snapshot.bin` (the
expected output). The base price is the middle of the book's window
(base ± $81.92), in ITCH units (1 = $0.0001), and must be whole cents.

Replay it through the whole design, either core or ZedBoard wrapper:

```bash
make -C tb/top replay MOLD=$PWD/golden/sample/SPY.mold LOCATE=7397 BASE=3000000
make -C tb/zed MOLD=$PWD/golden/sample/SPY.mold GOLDEN=$PWD/golden/sample/SPY.snapshot.bin LOCATE=7397 BASE=3000000
```

## Build

**XUPV5**, for your host's NIC (`ip link`, without colons):

```bash
source /opt/Xilinx/14.7/ISE_DS/settings64.sh
make -C synth bit HOST_MAC=60cf84d09505 LOCATE=7397 BASE=3000000
```

If ISE fails to start, unset `LANG` and `QT_PLUGIN_PATH` first.

**ZedBoard**, from bash. Vivado takes about 6 minutes and 4.5 GB, and stops if
timing fails:

```bash
source ~/2026.1/Vivado/settings64.sh
make -C vivado LOCATE=7397 BASE=3000000    # vivado/build/7397-3000000/zed.{bit,xsa}
make -C sw/zed boot                         # app.elf and BOOT.BIN
```

For another `LOCATE` or `BASE`, pass that build's `XSA=` to `make -C sw/zed`.
Both scripts recreate their projects from scratch, so make lasting changes in
`vivado/build.tcl`, not in the Vivado GUI.

## License

BSD 3-Clause, see [LICENSE](LICENSE).
