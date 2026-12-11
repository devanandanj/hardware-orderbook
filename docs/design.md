# Design notes

Background for the README: what the engine is, why it is built this way, and
how it is verified.

## What it is

An ITCH **book reconstruction** engine, not a matching engine. ITCH 5.0 is an
outbound market data feed. It reports fills as `E` messages, so the receiver
must not match orders itself; doing so would double-count the executions the
feed already reports.

Scope:

- one symbol, selected by its stock locate at build time;
- seven message types: `A`, `F`, `E`, `C`, `X`, `D`, `U`;
- the geometry in `spec/book.yaml`: an order table of 1024 sets x 3 ways plus
  a 16-entry overflow CAM, and 16,384 price levels per side;
- output: the best bid and offer, one 48-byte UDP packet per book message.

## Data path

```
GMII rx -> eth_stack (MAC, IPv4, UDP) -> ingress (MoldUDP64, ITCH parse)
        -> book (order table + price books) -> egress (snapshot frame) -> GMII tx
```

`eth_stack`, ingress and the book run on the PHY's 125 MHz receive clock.
Egress crosses to the 125 MHz transmit clock through `async_fifo`.

## ZedBoard

The ZedBoard's Ethernet PHY is wired to the ARM side of the Zynq, so the
fabric cannot reach a cable. The core stays the same and a file stands in for
the cable:

```
frames.bin (JTAG or SD) -> ARM (main.c) -> AXI DMA MM2S -> clock converter -> 32 to 8 bit
  -> axis_to_gmii -> orderbook_top -> gmii_to_axis
  -> 8 to 32 bit -> clock converter -> AXI DMA S2MM -> ARM -> out.bin (JTAG or SD)
```

- `host/mold_to_frames.py` turns a `.mold` file into whole Ethernet frames,
  FCS included, as `[u16 length][u16 0][frame][pad to 4]` records.
  `--bad-fcs N` corrupts frame N's FCS for fault injection.
- `axis_to_gmii` buffers 4 KB and starts a frame only once all of it is in,
  so GMII never stalls mid-frame. Between frames it waits `gap` cycles
  (software sets 8,000, about 64 us): one frame can carry dozens of
  messages, and each snapshot takes 114 cycles to send.
- `gmii_to_axis` strips the preamble and writes `[u16 length][frame]`
  records, with bit 15 of the length set if `tx_er` was seen. When software
  raises `flush` it writes an end record `00 00` with TLAST, which completes
  the single long S2MM transfer.
- `zed_top.v` is a Verilog-2001 wrapper, because Vivado's block design does
  not take a SystemVerilog module reference. It exposes the core to one AXI
  GPIO: `gap[15:0]`, `flush` (bit 16) and a core reset (bit 17) out, the five
  sticky status flags in.
- Clocks: the PS gives 100 MHz to the AXI side, and a clock wizard makes
  separate rx and tx clocks of 125 MHz each. rx and tx come from one MMCM and
  are timed as synchronous. The only crossings to the PS clock are the two
  AXI clock converters, which bring their own constraints, and `zed_top`'s
  reset, flush, status and gap, which `vivado/zed.xdc` names one by one.
- `sw/zed/main.c` is bare metal. It drives the DMA and GPIO registers
  directly, sends one MM2S transfer per frame, waits for the input buffer to
  play out, raises `flush`, and saves the capture. `sw/zed/run.tcl` loads
  the frames into DDR over JTAG and writes their size to a mailbox word; the
  program then skips the SD card and leaves the capture in DDR for `run.tcl`
  to read back. Without the mailbox it reads and writes the SD card.
  `host/recv.py --file` checks the frames (length, FCS, IP checksum, addresses) and diffs the
  snapshots against golden.
- Latency is not measured from outside on this board. Every snapshot
  carries `t_arrive` and `t_commit`, and `recv.py` reports their difference.
- `tb/zed` runs `zed_core` in Verilator with this exact file format, random
  stalls on both streams and slightly different rx and tx clock periods.

## Latency and throughput

- `t_arrive` is the cycle ingress takes the last byte of an ITCH message;
  `t_commit` is the cycle the book finishes it. The PHY, MAC and egress are
  not included.
- Book update: 10 to 19 cycles (A/F 10, E/C/X/D 15, U 19). Arrival to
  commit: at most 20 cycles (160 ns). Both are measured in simulation
  (`tb/book`, UVM, the SPY day), and the ZedBoard gives the same spread on
  the SPY day, cycle for cycle (10: 94,047, 11: 123,360, 16: 42,456, 20: 444).
- Messages are issued cut-through, before the frame's FCS is known. A frame
  that fails its FCS has already been applied: it still advances the Mold
  sequence, so a resend is not applied twice, and it sets the sticky
  `book_tainted` status bit (and the centre LED on the XUPV5) from the next
  packet on.
- The slowest command (`U`, 19 cycles) finishes before the shortest book
  message (`D`, 21 cycles with its length prefix) can finish arriving, and
  ingress holds one command while the next arrives, so the book keeps up with
  a line-rate feed.
- `formal/` proves a looser bound: every command finishes within the time its
  own message takes to arrive, and within 25 cycles. Proving 19 would need an
  invariant that no level's order count is near wrapping, which k-induction
  cannot get cheaply from the memories.
- Output is the bottleneck. Each snapshot frame takes 114 cycles on the wire,
  so one 1G link carries about 1.1M snapshots per second, while a full-rate
  feed delivers a message about every 32 cycles. The host sender is paced.
- Order table capacity: with random order numbers the CAM fills at about 900
  live orders (median 917 over 200 trials). The SPY day peaks at 270 live
  orders and never fills it.

## Decisions

| Decision | Choice | Why |
|---|---|---|
| RTL language | SystemVerilog, converted to Verilog with sv2v for ISE | The XC5VLX110T is supported only by ISE, and XST reads no SystemVerilog. The `.sv` files stay the source of truth. Formal properties sit under `` `ifdef FORMAL ``, which sv2v and ISE never see. Yosys limits the subset: memories are plain vectors, packed structs are assigned rather than cast, package names are qualified, functions assign to their name, packed arrays are one-dimensional |
| Order lookup | Set-associative hash table in BRAM, plus a small flop CAM | One BRAM bank per way reads a whole set in a cycle; the CAM catches set overflow. The golden model mirrors placement bit-exactly, so an order dropped in one is dropped in the other |
| Throughput | Multi-cycle FSM, not one message per cycle | The shortest book message takes about 21 cycles to arrive on an 8-bit datapath, which leaves room for several memory accesses |
| Egress | Fixed 48-byte big-endian UDP packet per book message | Full depth does not fit on the wire. UDP already gives framing, length and a checksum. A fixed size makes the serializer a register file plus a byte counter |
| Trace | The snapshot bytes are the verification trace | The golden model emits the same format, so the scoreboard is a byte diff with the timestamps masked |
| Wire formats | One YAML spec, generated into Verilog, C++ and Python | The project once had two incompatible hand-written snapshot formats. `gen.py` refuses fields that are not contiguous or do not sum to the declared length |

## Verification

| Bench | What it checks |
|---|---|
| `tb/order_table`, `tb/price_slot`, `tb/price_book` | Each block against the golden model's own code, directed corners plus random traffic; price to slot for every price in the window |
| `tb/book` | Every memory write and the per-type cycle budget against golden |
| `tb/ingress` | Parser against golden's parser; Mold sequence rules (gaps, retransmissions, bad FCS) |
| `tb/egress` | Snapshot bytes against golden's encoder, across unrelated clock ratios and a full FIFO |
| `tb/top` | Whole design, GMII frames in to GMII frames out, against golden; also replays a `.mold` file |
| `tb/axis_to_gmii`, `tb/gmii_to_axis` | The ZedBoard stream adapters: framing, gap, backpressure, overflow, flush |
| `tb/zed` | `zed_core` from a feed file to the captured output file, checked by `recv.py --file`; CI also runs it with a bad FCS |
| `tb/uvm` | `rtl/book.sv` on Vivado xsim with golden via DPI-C (below) |
| `formal/` | SymbiYosys proofs of the book FSM's control properties at a small geometry; see `formal/README.md` |
| `synth check` | The sv2v output rerun through the block and top benches |

The UVM bench (`tb/uvm/`, Vivado 2026.1, local only):

- **Agent:** the driver puts noise on the command inputs while valid is low.
  The monitor pairs each accepted command with its `done` and with every
  order-table, CAM and price-level write in between, taken from `book_wr_if`,
  which is bound into `book`.
- **Scoreboard:** applies each command to golden through DPI-C
  (`golden/include/golden_api.h`) and compares status bits, every memory
  write in order, the BBO, and the cycle count against the per-type budget.
- **Sequences:** a full set spilling into the CAM and then dropping, both
  ends of the price range, off-tick prices, partial/exact/oversize removes,
  unknown references, replace variants, rescans down to an empty book, then a
  random mix with forced hash collisions.
- **Coverage:** message type x outcome, CAM use, partial vs. full remove, BBO
  change. A test fails if CAM writes, drops, rejects or unknown references
  never happened.
- **SVA** in `book_if`: handshake, completion within 25 cycles (the formal
  bound), one status bit, empty sides read zero.

## Limits

- The XUPV5 build has not run on a board yet.
- One symbol per build; best bid and offer only.
- The XUPV5 build answers no ARP and sends to a fixed host MAC.
- The ZedBoard build uses no cable, so it cannot measure latency from
  outside the FPGA.
- A retransmission that overlaps the expected sequence is dropped whole (seq
  95 with 10 messages when 100 is expected loses 100-104); the next packet
  flags the gap. The golden model does the same.
- The gap flag is checked at the header, before the FCS, so a bad frame with
  a corrupted sequence can set it; that frame also sets `book_tainted`.
