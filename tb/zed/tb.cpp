#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iterator>
#include <random>
#include <vector>

#include "Vzed_core.h"
#include "verilated.h"

static constexpr uint64_t QUIET = 20000;
static constexpr uint64_t INIT = 20000;  // the order table clears its slots after reset

static std::vector<std::vector<uint8_t>> ReadFrames(const char* path) {
	std::ifstream in(path, std::ios::binary);
	std::vector<uint8_t> buf((std::istreambuf_iterator<char>(in)), {});
	std::vector<std::vector<uint8_t>> frames;
	size_t pos = 0;
	while (pos + 4 <= buf.size()) {
		size_t len = buf[pos] << 8 | buf[pos + 1];
		if (len == 0 || pos + 4 + len > buf.size()) break;
		frames.emplace_back(buf.begin() + pos + 4, buf.begin() + pos + 4 + len);
		pos += (4 + len + 3) & ~size_t(3);
	}
	if (!in || pos != buf.size()) {
		std::printf("FAIL: %s is not a frames.bin from mold_to_frames.py\n", path);
		std::exit(1);
	}
	return frames;
}

int main(int argc, char** argv) {
	if (argc < 3) {
		std::printf("usage: %s frames.bin out.bin [seed] [rx_ps] [tx_ps] [gap]\n", argv[0]);
		return 2;
	}
	const auto frames = ReadFrames(argv[1]);
	const uint64_t seed = argc > 3 ? std::strtoull(argv[3], nullptr, 0) : 1;
	const uint64_t rxHalf = (argc > 4 ? std::strtoull(argv[4], nullptr, 0) : 8000) / 2;
	const uint64_t txHalf = (argc > 5 ? std::strtoull(argv[5], nullptr, 0) : 7900) / 2;
	std::mt19937_64 rng(seed);
	std::uniform_real_distribution<double> coin(0, 1);
	Verilated::commandArgs(argc, argv);
	auto* dut = new Vzed_core;

	dut->gap = argc > 6 ? std::atoi(argv[6]) : 12;
	// axis_to_gmii can still hold 4096 bytes after the last push: up to 64 minimum frames, each with its gap
	const uint64_t play = 4096 + 64 * (std::max<uint64_t>(dut->gap, 12) + 8);

	size_t frame = 0, pos = 0;
	std::vector<uint8_t> out;
	uint64_t rxCycles = 0, txCycles = 0, lastBeat = 0, lastPush = 0, t = 0, tRx = rxHalf, tTx = txHalf;
	bool done = false;
	while (!done) {
		t = std::min(tRx, tTx);
		const bool rxRise = tRx == t && !dut->rx_clk, txRise = tTx == t && !dut->tx_clk;
		bool push = false, pull = false;
		if (rxRise) {
			dut->s_tvalid = rxCycles >= INIT && frame < frames.size() && coin(rng) < 0.7;
			dut->s_tdata = dut->s_tvalid ? frames[frame][pos] : (uint8_t)rng();
			dut->s_tlast = dut->s_tvalid && pos + 1 == frames[frame].size();
			push = dut->s_tvalid && dut->s_tready;
		}
		if (txRise) {
			dut->m_tready = coin(rng) < 0.9;
			dut->flush = frame == frames.size() && rxCycles - lastPush > play && txCycles - lastBeat > QUIET;
			pull = dut->m_tvalid && dut->m_tready;
			if (pull) {
				out.push_back(dut->m_tdata);
				lastBeat = txCycles;
				done = dut->m_tlast;
			}
		}
		dut->rst_async = rxCycles < 8;
		if (tRx == t) dut->rx_clk = !dut->rx_clk, tRx += rxHalf;
		if (tTx == t) dut->tx_clk = !dut->tx_clk, tTx += txHalf;
		dut->eval();
		if (rxRise) rxCycles++;
		if (txRise) txCycles++;
		if (push) lastPush = rxCycles;
		if (push && ++pos == frames[frame].size()) frame++, pos = 0;
		if (txCycles - lastBeat > 2 * play + 100 * QUIET) {
			std::printf("FAIL: no end record\n");
			return 1;
		}
	}

	std::ofstream(argv[2], std::ios::binary).write((const char*)out.data(), out.size());
	std::printf("%zu frames in, %zu bytes out to %s, %llu rx cycles, %llu tx cycles\n", frames.size(), out.size(),
	            argv[2], (unsigned long long)rxCycles, (unsigned long long)txCycles);
	std::printf("mold_gap_seen %d book_tainted %d cmd_overrun %d snap_overflow %d tx_overflow %d\n",
	            dut->mold_gap_seen, dut->book_tainted, dut->cmd_overrun, dut->snap_overflow, dut->tx_overflow);
	delete dut;
	return 0;
}
