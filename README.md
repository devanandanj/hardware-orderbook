# hardware-orderbook

An FPGA order book for one symbol. It reads NASDAQ ITCH 5.0 messages, framed in
MoldUDP64, from 1G Ethernet. It rebuilds the order book in hardware and sends
back the best bid and offer as one 48-byte UDP packet per book message.

Two targets:

- **XUPV5** (Virtex-5 XC5VLX110T), built with ISE 14.7. Frames come in and go
  out over the board's Ethernet port.
- **ZedBoard** (Zynq XC7Z020), built with Vivado and Vitis 2026.1. The ARM core
  reads the frames from the SD card and feeds them to the core by DMA, then
  writes the snapshots back to the card.

**Status:** every block passes in simulation,
both builds meet timing at 125 MHz. Neither
has run on a board yet.

| Result | Value |
|---|---|
| Book update | 10 to 19 cycles at 125 MHz (80 to 152 ns) |
| Last message byte to book commit | at most 20 cycles (160 ns), measured in simulation |
| Real-day replay | SPY, 2019-07-30 NASDAQ BX, 260,752 messages, every snapshot matches golden |
| Timing, XUPV5 | worst paths 7.458 ns (rx) and 7.311 ns (tx) against an 8 ns clock |
| Timing, ZedBoard | worst setup slack 0.222 ns, hold slack 0.014 ns |
| Size, XUPV5 | 5,261 LUTs (7.6%), 5,321 registers, 65 of 148 block RAMs, 4 DSPs |
| Size, ZedBoard | 9,060 LUTs (17%), 11,806 registers, 69.5 of 140 block RAMs, with the DMA and AXI glue |

How it works and why: [docs/design.md](docs/design.md).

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
           mold_to_frames.py makes the ZedBoard's SD card file
golden/    C++ golden model (submodule)
ethernet/  GMII MAC, IPv4 and UDP front end (submodule)
```

## 1. Install the tools

| Tool | Tested version | Needed for |
|---|---|---|
| Python 3 + `pip install -r requirements.txt` | 3.11 | spec generator, host tools |
| g++ with C++20, CMake | | testbenches, golden model |
| Verilator | 5.020 | all `tb/` benches |
| sv2v | 0.0.13 | `synth/` |
| Icarus Verilog | | `make -C synth check` |
| [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) (SymbiYosys, bitwuzla) | | `formal/` |
| Xilinx ISE | 14.7 | XUPV5 bitstream |
| Xilinx Vivado | 2026.1 | ZedBoard bitstream, `tb/uvm` |
| Xilinx Vitis (with Zynq-7000) | 2026.1 | ZedBoard ARM program |

On Ubuntu:

```bash
sudo apt-get install -y verilator iverilog g++ cmake python3-pip
pip install -r requirements.txt
```

sv2v and OSS CAD Suite come as release downloads; put them on `PATH`.

## 2. Clone

```bash
git clone --recursive https://github.com/devanandanj/hardware-orderbook.git
cd hardware-orderbook
```

After a plain clone, run `git submodule update --init --recursive`.

## 3. Run the tests

Run everything from the repo root. Each bench prints `PASS` and exits 0.

```bash
python3 spec/gen.py --check
python3 spec/test_spec.py
python3 host/test_host.py
make -C tb/order_table
make -C tb/price_slot
make -C tb/price_book
make -C tb/book
make -C tb/ingress
make -C tb/egress
make -C tb/top
make -C tb/axis_to_gmii
make -C tb/gmii_to_axis
make -C synth check
make -C formal prove cover    # after: source <oss-cad-suite>/environment
```

This is what CI runs. Benches take `SEED=` and `ROUNDS=`, for example
`make -C tb/book SEED=7 ROUNDS=40`.

The UVM bench needs Vivado (it reads `~/2026.1/Vivado/settings64.sh`; set
`VIVADO=` to point elsewhere):

```bash
tb/uvm/run.sh
```

## 4. Get a real trading day

1. Download `20190730.BX_ITCH_50.gz` from NASDAQ's sample ITCH files
   (emi.nasdaq.com/ITCH) into `golden/sample/`.
2. Find the symbol's stock locate:

   ```bash
   python3 golden/tools/ob.py symbols
   ```

   SPY on this day is locate 7397.
3. Frame the symbol into MoldUDP64 and run the golden model on it. The base
   price is the middle of the book's price window (it covers base ± $81.92) and
   must be a whole number of cents, in ITCH units (1 = $0.0001):

   ```bash
   python3 golden/tools/ob.py run SPY --base-price 3000000
   ```

   This writes `golden/sample/SPY.mold` (the feed) and
   `golden/sample/SPY.snapshot.bin` (the expected output).
4. Optional: replay it through the whole design in simulation:

   ```bash
   make -C tb/top replay MOLD=$PWD/golden/sample/SPY.mold LOCATE=7397 BASE=3000000
   ```

   or through the ZedBoard design, DMA side included:

   ```bash
   make -C tb/zed MOLD=$PWD/golden/sample/SPY.mold GOLDEN=$PWD/golden/sample/SPY.snapshot.bin LOCATE=7397 BASE=3000000
   ```

## 5. XUPV5: build the bitstream

The board sends snapshots to a fixed host MAC and answers no ARP, so build for
your host's network card and your symbol:

```bash
source /opt/Xilinx/14.7/ISE_DS/settings64.sh
make -C synth bit HOST_MAC=60cf84d09505 LOCATE=7397 BASE=3000000
```

`HOST_MAC` is your NIC's address without colons (`ip link`). The bitstream is
`synth/build/ise/xupv5_top.bit`. If ISE fails to start, unset `LANG` and
`QT_PLUGIN_PATH` first.

Fixed addresses: the board is `192.168.10.2`, port 26400, MAC
`02:00:00:00:00:01`; it sends to `192.168.10.1`, port 26401.

## 6. XUPV5: run on the board

1. **Jumpers:** set the PHY to GMII. J22 and J23 on pins 1-2, J24 open (UG347,
   Table 1-15).
2. **Cable:** connect the board's Ethernet port straight to the host.
3. **Host network** (replace `eth0` with your interface). The link must come up
   at 1000 Mb/s; at 100 Mb/s the PHY clock is 25 MHz and nothing works:

   ```bash
   sudo ip addr add 192.168.10.1/24 dev eth0
   sudo ip neigh add 192.168.10.2 lladdr 02:00:00:00:00:01 dev eth0
   sudo ethtool -s eth0 advertise 0x020
   ```

4. **Load** `synth/build/ise/xupv5_top.bit` over JTAG with iMPACT.
5. **Check the LEDs:** GPIO LED 0 (PLL locked) and LED 1 (PHY ready) are on,
   and LED 2 blinks at about 2 Hz (gigabit link).
6. **Reset the core:** press SW14, the centre button, before every run. It
   clears the book and the counters but keeps the link up.
7. **Receive, then send,** in two terminals:

   ```bash
   python3 host/recv.py --golden golden/sample/SPY.snapshot.bin
   ```

   ```bash
   python3 host/send.py golden/sample/SPY.mold
   ```

   `recv.py` stops after 2 quiet seconds and prints `PASS` when every snapshot
   arrived and matched golden. Otherwise it prints `FAIL` and the first
   difference.

`send.py` sends 15,000 packets a second by default. Much faster than about
18,000 overflows the board's output (each snapshot takes 912 ns on the wire).

### LEDs

| LED | On means |
|---|---|
| 0 | PLL locked |
| 1 | PHY out of reset |
| 2 | blinks with the receive clock: about 2 Hz at 1 Gb/s, 0.4 Hz at 100 Mb/s |
| 3 | lit for about 0.5 s after each received frame |
| 4 | lit for about 0.5 s after each sent frame |
| 5 | a MoldUDP64 sequence gap was seen |
| 6 | a book message was lost because the book was busy (should never light) |
| 7 | a snapshot was dropped because the output was full: send slower |
| centre | a frame that failed its checksum was applied: press SW14 and rerun |

### If it fails

| `recv.py` says | Do this |
|---|---|
| nothing, it keeps waiting | no snapshot came back: check the LEDs, the link speed (`ethtool eth0`) and the neighbour entry |
| `snapshots missing` | lower `--pps`; if it also says `host dropped`, raise `net.core.rmem_max` |
| `book tainted` | a bad frame reached the board; press SW14 and rerun |
| mismatch at `snap_seq N` | check that `LOCATE` and `BASE` match the golden run |

## 7. ZedBoard: build

The commands below are for bash; from fish, run `bash` first.

1. **Bitstream and hardware platform.** This takes about 6 minutes and peaks
   at about 4.5 GB of memory:

   ```bash
   source ~/2026.1/Vivado/settings64.sh
   make -C vivado LOCATE=7397 BASE=3000000
   ```

   The output is in `vivado/build/7397-3000000/`: `zed.bit`, `zed.xsa`,
   `timing.rpt` and `util.rpt`. The build stops with an error if timing fails.
2. **ARM program.** This builds the Vitis platform, the first-stage boot loader
   and `app.elf`, and makes `BOOT.BIN` for booting from the SD card:

   ```bash
   make -C sw/zed boot
   ```

   For another `LOCATE` or `BASE`, pass `XSA=` with the path of that build's
   `zed.xsa`.
3. **SD card.** Format a microSD card as FAT32 and copy `frames.bin` to its
   root:

   ```bash
   python3 host/mold_to_frames.py golden/sample/SPY.mold frames.bin
   ```

`vivado/build.tcl` and `sw/zed/build.py` recreate their projects from scratch
on every run. You can open `vivado/build/*/proj/zed.xpr` in the Vivado GUI to
look at the design, but put lasting changes into `build.tcl`.

## 8. ZedBoard: run on the board

1. **Jumpers:** MIO2 to MIO6 all on GND for JTAG boot. To boot from the SD
   card instead, put MIO4 and MIO5 on 3V3 and copy
   `sw/zed/build/BOOT.BIN` to the card.
2. **Cables:** power, USB to PROG (J17) for JTAG, USB to UART (J14). Insert the
   SD card before power-on.
3. **Console:** `picocom -b 115200 /dev/ttyACM0`
4. **Run:**

   ```bash
   make -C sw/zed run
   ```

   This programs the FPGA, starts the ARM and runs the program. It prints the
   number of frames sent, the bytes captured and the five status flags, then
   `DONE`. Every flag should be 0.
5. **Check:** move the card to the PC, copy `OUT.BIN` off it, then:

   ```bash
   python3 host/recv.py --file out.bin --golden golden/sample/SPY.snapshot.bin
   ```

   It prints `PASS` and the latency spread from `t_arrive` and `t_commit`.
6. **Fault injection (optional):** make a `frames.bin` with two corrupted FCS
   fields and run it the same way:

   ```bash
   python3 host/mold_to_frames.py golden/sample/SPY.mold frames.bin --bad-fcs 100 --bad-fcs 2000
   ```

   The console should show `book_tainted=1`, and `recv.py` should report
   `book tainted from snap_seq 4525` with every later snapshot differing from
   golden only in its status byte. That is the expected result, so `recv.py`
   says `FAIL`.

The program sends each frame with a gap of 8,000 cycles (64 us) after it,
so the output never overflows. Latency is measured inside the FPGA, not by the
PC.

| Status flag | 1 means |
|---|---|
| `mold_gap_seen` | a MoldUDP64 sequence gap was seen |
| `book_tainted` | a frame that failed its checksum was applied |
| `cmd_overrun` | a book message was lost because the book was busy |
| `snap_overflow` | a snapshot was dropped inside the core |
| `tx_overflow` | a frame was dropped on the way out |

| The console says | Do this |
|---|---|
| nothing | try `/dev/ttyACM1`; check the boot jumpers |
| `FAIL: no FAT SD card` | reformat as FAT32; insert the card before power-on |
| `FAIL: cannot open frames.bin` | put `frames.bin` in the card's root folder |
| `... timed out` or `DMA error` | note the status value it prints and the frame number |

## License

BSD 3-Clause, see [LICENSE](LICENSE).
