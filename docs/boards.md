# Running on the boards

Build first, as in the [README](../README.md#build). Both procedures replay
the SPY day from [a real trading day](../README.md#a-real-trading-day).

## XUPV5

The board sends snapshots to a fixed host MAC and answers no ARP, so the
bitstream is built for your host's network card (`HOST_MAC`). Fixed
addresses: the board is `192.168.10.2`, port 26400, MAC `02:00:00:00:00:01`;
it sends to `192.168.10.1`, port 26401.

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

| `recv.py` says | Do this |
|---|---|
| nothing, it keeps waiting | no snapshot came back: check the LEDs, the link speed (`ethtool eth0`) and the neighbour entry |
| `snapshots missing` | lower `--pps`; if it also says `host dropped`, raise `net.core.rmem_max` |
| `book tainted` | a bad frame reached the board; press SW14 and rerun |
| mismatch at `snap_seq N` | check that `LOCATE` and `BASE` match the golden run |

## ZedBoard

There is no cable: `frames.bin` on the SD card stands in for the feed (see
[design.md](design.md#zedboard)).

1. **SD card:** format a microSD card as FAT32 and copy `frames.bin` to its
   root:

   ```bash
   python3 host/mold_to_frames.py golden/sample/SPY.mold frames.bin
   ```

2. **Jumpers:** MIO2 to MIO6 all on GND for JTAG boot. To boot from the SD
   card instead, put MIO4 and MIO5 on 3V3 and copy
   `sw/zed/build/BOOT.BIN` to the card.
3. **Cables:** power, USB to PROG (J17) for JTAG, USB to UART (J14). Insert the
   SD card before power-on.
4. **Console:** `picocom -b 115200 /dev/ttyACM0`
5. **Run:**

   ```bash
   make -C sw/zed run
   ```

   This programs the FPGA, starts the ARM and runs the program. It prints the
   number of frames sent, the bytes captured and the five status flags, then
   `DONE`. Every flag should be 0.
6. **Check:** move the card to the PC, copy `OUT.BIN` off it, then:

   ```bash
   python3 host/recv.py --file out.bin --golden golden/sample/SPY.snapshot.bin
   ```

   It prints `PASS` and the latency spread from `t_arrive` and `t_commit`.
7. **Fault injection (optional):** make a `frames.bin` with two corrupted FCS
   fields and run it the same way:

   ```bash
   python3 host/mold_to_frames.py golden/sample/SPY.mold frames.bin --bad-fcs 100 --bad-fcs 2000
   ```

   The console should show `book_tainted=1`, and `recv.py` should report
   `book tainted from snap_seq 4525` with every later snapshot differing from
   golden only in its status byte. That is the expected result, so `recv.py`
   says `FAIL`.

The program sends each frame with a gap of 8,000 cycles (64 us) after it, so
the output never overflows.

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
