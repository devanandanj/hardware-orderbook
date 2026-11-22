# hardware-orderbook

An FPGA order book engine that consumes NASDAQ ITCH 5.0 messages framed in
MoldUDP64 over Ethernet, reconstructs a bounded order book in hardware, and
streams book snapshots back to the host over UDP.

## What this is, precisely

An ITCH **book reconstruction** engine, not a matching engine. ITCH 5.0 is an
outbound market data feed: it reports fills as `E` messages rather than
expecting the receiver to match. Nothing is matched locally — doing so would
double-count against the executions the feed already reports.

Scope is deliberately bounded: one selected symbol, seven message types (`A`,
`F`, `E`, `C`, `X`, `D`, `U`), and the geometry in `spec/book.yaml`: a hashed
order table of 1024 sets x 3 ways plus a 16-entry overflow CAM, and 16384 price
levels per side. Host output is the best bid and offer, not full depth.

## Status

All blocks are written and pass against the golden model in simulation, end to
end from GMII frames in to snapshot frames out. ISE closes timing at 125 MHz on
the XUPV5. The design has not yet run on the board.

A real trading day, SPY from the 2019-07-30 NASDAQ BX feed (260,752 messages),
replays through the whole design in simulation with every snapshot matching
golden byte for byte.

- Book update in 10 to 19 cycles at 125 MHz (80 to 152 ns); arrival to commit
  is at most 20 cycles. Both are measured inside the FPGA: `t_arrive` is the
  cycle ingress takes the last byte of the ITCH message, `t_commit` the cycle
  the book finishes it. The PHY, MAC and snapshot egress are not included.
- The book keeps up with a line-rate feed in simulation. Its slowest command
  (`U`, 19 cycles) finishes before the shortest book message (`D`, 21 cycles
  with its length prefix) has finished arriving, and ingress holds one command
  while the next arrives, so `cmd_overrun` never fires. The 19 is measured
  (`tb/book`, UVM, the SPY day). `formal/` proves a looser bound: every command
  finishes within the time its own message takes to arrive, and within 25
  cycles. Proving 19 needs an invariant that no level's order count is near
  wrapping, which k-induction cannot get from the memories cheaply.
- 5,261 LUTs (7.6%), 5,321 registers, 65 of 148 block RAMs, 4 DSPs.
- 1024 x 3-way order table plus a 16-entry CAM; 16,384 price levels per side.

| Block | State |
|---|---|
| `spec/`, `golden/` | v3 |
| `ethernet/` | Done, simulation only |
| `rtl/order_table.sv` | Done, tested against golden in `tb/order_table/` |
| `rtl/price_slot.sv`, `rtl/price_book.sv` | Done, tested against golden in `tb/price_slot/` and `tb/price_book/` |
| `rtl/book.sv` (book FSM) | Done, tested against golden in `tb/book/`; control properties proved in `formal/` |
| `rtl/ingress.sv` (Mold/ITCH ingress) | Done, tested against golden's parser and the spec's sequence rules in `tb/ingress/`. Messages are issued cut-through, before the frame's FCS is known, so a bad frame cannot be undone: it still advances the sequence (a resend is not applied twice) and sets the sticky `book_tainted` status bit and the centre LED |
| `rtl/egress.sv`, `rtl/async_fifo.sv` (snapshot egress) | Done, tested against golden's snapshot encoder in `tb/egress/` across unrelated clock ratios and a full FIFO |
| `rtl/orderbook_top.sv` (full system) | Done, `eth_stack` to ingress to book to egress; tested end to end in `tb/top/` against golden, GMII frames in and out |
| `rtl/xupv5_top.sv`, `synth/xupv5.ucf` (board) | Builds in ISE, never run on the board: PLL, PHY reset, GMII I/O registers, status LEDs, a core-only reset on SW14. Pins and bank voltages from the ML505 user guide (UG347) |
| Synthesis | ISE 14.7 meets every constraint at 125 MHz, GMII TX outputs included. `make -C synth bit` places and routes at high effort with both 125 MHz clocks tightened to 7.5 ns and writes the bitstream from that run, so the bitstream itself has at least 0.5 ns of slack: worst paths 7.458 ns receive, 7.311 ns transmit. ISE stops improving a placement once its constraint is met, so building against 8 ns would leave about 35 ps. 5,261 LUTs, 5,321 registers, 65 block RAMs, 4 DSPs. Generated Verilog tested in simulation; `make -C synth timing` runs place and route at standard effort against 8 ns |
| `formal/` | Proves the book FSM's control properties at a small geometry |
| `tb/uvm/` | UVM testbench for `rtl/book.sv` on Vivado xsim, golden model via DPI-C; local only, not in CI |

## Layout

```
spec/        wire-format single source of truth + code generator
  *.yaml       ITCH, MoldUDP64, book-snapshot layouts, and book geometry
  gen.py       emits Verilog / C++ / Python constants
  generated/   DO NOT EDIT -- regenerate with `python spec/gen.py`
rtl/         SystemVerilog RTL
synth/       SystemVerilog to Verilog conversion for ISE
host/        board sender and snapshot receiver/checker
tb/order_table/, tb/price_slot/, tb/price_book/, tb/book/, tb/ingress/, tb/egress/
             Verilator tests of each block against the golden model
tb/top/      Verilator test of the whole design, GMII in to GMII out, against golden
tb/uvm/      UVM testbench (Vivado xsim), golden model linked via DPI-C
formal/      SymbiYosys proof of the book FSM, at a small geometry
golden/      C++ golden model (git submodule, pinned)
ethernet/    GMII to UDP payload front end and MAC TX (git submodule, pinned)
```

`golden/` and `ethernet/` are git submodules pointing at
<https://github.com/devanandanj/Orderbook-cpp> and
<https://github.com/devanandanj/low-latency-1g-ethernet>. Clone with
`git clone --recursive` (or run `git submodule update --init --recursive`
after a plain clone) to fetch them.

Python tooling needs `pip install -r requirements.txt`.


## On the board

`host/send.py` replays a `.mold` file to the board, one MoldUDP64 packet per
datagram. `host/recv.py` collects the snapshots, checks magic, version and
`snap_seq` continuity, prints the `t_commit - t_arrive` histogram, and with
`--golden` diffs every snapshot against the golden model's, timestamps masked.
Standard library only; `python3 host/test_host.py` checks both over loopback.

Set the PHY for GMII before powering up: J22 and J23 over pins 1-2, no
jumper on J24 (UG347, Table 1-15). The whole core runs on the PHY's receive
clock, so the link must come up at 1000 Mb/s; at 100 Mb/s that clock is
25 MHz and GMII carries nothing. LED 2 (`rx_beat`) blinks at about 1.9 Hz on
a gigabit link and about 0.4 Hz at 100 Mb/s.

The board answers no ARP and sends to a fixed MAC, so build it for the host's
NIC and the symbol, and give the host a static neighbour entry once:

```bash
make -C synth bit HOST_MAC=60cf84d09505 LOCATE=7397 BASE=3000000
sudo ip addr add 192.168.10.1/24 dev eth0
sudo ip neigh add 192.168.10.2 lladdr 02:00:00:00:00:01 dev eth0
sudo ethtool -s eth0 advertise 0x020    # 1000BASE-T full duplex only
```

Press SW14, the centre button, before each run. It resets the core only, so
`snap_seq` starts at 0 and the centre LED clears while the PHY keeps its link.
CPU_RESET also resets the PLL and the PHY and costs a link renegotiation.
Then:

```bash
python3 host/recv.py --golden SPY.snapshot.bin    # first, in its own terminal
python3 host/send.py SPY.mold
```

`send.py` paces itself to 15,000 packets a second by default. Each snapshot
takes 114 cycles (912 ns) on the wire, so a packet of up to 60 messages needs
about 55 us to drain, while a full-rate feed delivers a message about every 32
cycles. Faster than about 18,000 packets a second overflows the snapshot FIFO
(`snap_seq` gaps and the `snap_overflow` LED). `recv.py` fails on any `snap_seq` gap and reports
host-side socket drops separately; if it reports any, raise `net.core.rmem_max` or lower `--pps`.
`send.py` refuses a `.mold` packet over 1472 bytes, which Linux would fragment and the board drop.

## spec/ is the contract

Every byte offset, field width, and endianness decision lives in `spec/*.yaml`
and is generated into all three languages. Nothing hand-writes a wire format.

This exists because the project previously had two mutually incompatible
book-snapshot formats — one little-endian with 17-byte level records, one
big-endian with 16-byte records — because each was written by hand in a
different repository.

```bash
python spec/gen.py            # regenerate
python spec/gen.py --check    # fail if generated files are stale (CI)
python spec/test_spec.py      # validate, and cross-check against the golden model
```

`gen.py` refuses to emit anything unless every message's fields are contiguous
and sum to its declared length, so a mistyped offset fails at generation time
rather than as a scoreboard mismatch hundreds of messages into a run.
`test_spec.py` additionally verifies that the generated constants agree with
the hand-written ones in the golden model.

## Key design decisions

| Decision | Choice | Why |
|---|---|---|
| RTL language | SystemVerilog, restricted subset, converted with sv2v for ISE | Matches the Ethernet front end, the testbench and the assertions; properties sit in the RTL under `` `ifdef FORMAL ``, which sv2v and ISE never see. The target is a Virtex-5 XC5VLX110T on the XUPV5, which only ISE supports, and XST reads no SystemVerilog, so `make -C synth` generates plain Verilog; the `.sv` files stay the source of truth. Yosys limits the subset: memories stay plain vectors (it silently drops an array of structs), packed structs are assigned directly rather than cast, package names are qualified rather than wildcard-imported, functions assign to their name instead of using `return`, packed arrays stay one-dimensional, and structs stay out of generate blocks and function arguments |
| Order lookup | Set-associative hash table in BRAM, plus a small flop CAM | Thousands of resting orders rule out a parallel compare over every order. One BRAM bank per way reads a whole set in a cycle, and the CAM catches set overflow. The golden model mirrors the placement bit-exactly, so an order dropped in one is dropped in the other |
| Throughput | Multi-cycle FSM, not one message per cycle | The shortest book message, `D`, takes about 21 cycles to arrive on an 8-bit datapath including its length prefix, which leaves room for several memory accesses per message |
| Egress | Fixed-size 48-byte big-endian UDP packet, one per book message | Full depth no longer fits on the wire at this book size, so the packet carries the best bid and offer. UDP already supplies framing, length, and a checksum, so no SYNC word, no length field, no CRC. Fixed size means the serializer is a register file plus a byte counter |
| Trace | The snapshot bytes **are** the verification trace | The golden model emits the identical format, so the scoreboard is a byte diff |

## Verification

The plan is for the RTL and the golden model to consume the same `.mold`
binary stimulus files and emit the same snapshot packets, one per book message.
The scoreboard is a byte diff with the hardware cycle counters (`t_arrive`,
`t_commit`) masked out. Deep-book state, which the wire no longer carries, is
compared memory by memory in simulation.

The order table and price book blocks are checked against the golden model's
own code with Verilator, using directed corner cases and random traffic. Price
to slot is checked for every price in the window:

```bash
make -C tb/order_table                  # seed 1
make -C tb/order_table SEED=7 ROUNDS=200
make -C tb/price_slot
make -C tb/price_book
make -C tb/book
make -C tb/ingress
make -C tb/egress
make -C tb/top
make -C tb/ingress replay MOLD=day.mold LOCATE=13   # a real day, via golden/tools/itch_to_mold.py
make -C tb/top replay MOLD=day.mold LOCATE=13 BASE=1000000
```

`tb/uvm/` is a UVM testbench for `rtl/book.sv` on Vivado xsim (tested with
2026.1). It needs Vivado, so it runs locally and not in CI:

- **Agent**: the driver puts noise on the command inputs whenever valid is low.
  The monitor pairs each accepted command with its `done`, and with every order
  table, CAM and price level write in between. Those writes come from
  `book_wr_if`, which is bound into `book`.
- **Scoreboard**: applies each command to the C++ golden model through DPI-C
  (`golden/include/golden_api.h`). It then compares the status bits, every
  memory write in order, the BBO, and the cycle count against the per-type
  budget.
- **Sequences**: the directed corners are a full set spilling into the CAM and
  then dropping, both ends of the price range, off-tick prices, partial, exact
  and oversize removes, unknown references, replace variants, and level rescans
  down to an empty book. A random mix follows, with hash collisions forced so
  the CAM fills.
- **Coverage**: type x outcome, CAM use, partial vs. full remove, BBO change.
  A test fails if CAM writes, drops, rejects or unknown references never
  happened.
- **SVA** in `book_if`: handshake, completion within 42 cycles, one status bit,
  empty sides read zero.

```bash
tb/uvm/run.sh                          # book_random_test, seed 1
tb/uvm/run.sh book_corner_test 7       # named test and seed
COUNT=100000 tb/uvm/run.sh             # longer random run
```

SymbiYosys under `formal/` proves the book FSM's control properties (handshake,
latency budget, memory access rules, status) at a small geometry -- see
`formal/README.md`. Data correctness rests on `tb/book/`.


## License

BSD 3-Clause, see LICENSE.
