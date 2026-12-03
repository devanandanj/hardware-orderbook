#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <random>
#include <vector>

#include "Vaxis_to_gmii.h"
#include "verilated.h"

static constexpr int MAX_FRAME = 1518;
static constexpr int MIN_GAP = 12;

static Vaxis_to_gmii* dut;
static std::mt19937_64 rng;
static uint64_t cycle;

static std::deque<std::vector<uint8_t>> toSend, expected;
static size_t sendPos;
static double validProb;
static bool sawFull;

static bool inFrame;
static std::vector<uint8_t> got;
static int idle;
static bool afterFrame;
static bool exactGap;
static uint64_t framesChecked, exactGaps;

[[noreturn]] static void Fail(const char* what) {
	std::printf("FAIL cycle %llu: %s\n", (unsigned long long)cycle, what);
	std::exit(1);
}

static void CheckFrame() {
	if (expected.empty()) Fail("frame out with nothing sent");
	const std::vector<uint8_t>& want = expected.front();
	if (got.size() != want.size() + 8) Fail("frame length");
	for (int k = 0; k < 7; k++)
		if (got[k] != 0x55) Fail("preamble");
	if (got[7] != 0xD5) Fail("SFD");
	if (!std::equal(want.begin(), want.end(), got.begin() + 8)) Fail("frame bytes");
	expected.pop_front();
	framesChecked++;
}

static void Tick() {
	const std::vector<uint8_t>* f = toSend.empty() ? nullptr : &toSend.front();
	bool valid = f && std::uniform_real_distribution<double>(0, 1)(rng) < validProb;
	dut->s_tvalid = valid;
	dut->s_tdata = valid ? (*f)[sendPos] : (uint8_t)rng();
	dut->s_tlast = valid && sendPos + 1 == f->size();
	dut->clk = 0;
	dut->eval();
	bool ready = dut->s_tready;
	if (!ready) sawFull = true;
	dut->clk = 1;
	dut->eval();
	cycle++;

	if (valid && ready && ++sendPos == f->size()) {
		expected.push_back(*f);
		toSend.pop_front();
		sendPos = 0;
	}

	if (dut->gmii_rx_er) Fail("rx_er");
	if (dut->gmii_rx_dv) {
		if (!inFrame) {
			if (afterFrame) {
				int want = std::max<int>(dut->gap, MIN_GAP);
				if (idle < want) Fail("gap too short");
				if (exactGap && idle != want) Fail("gap longer than set while the next frame was buffered");
				if (exactGap) exactGaps++;
			}
			inFrame = true;
			got.clear();
		}
		got.push_back(dut->gmii_rxd);
	} else {
		if (inFrame) {
			CheckFrame();
			inFrame = false;
			afterFrame = true;
			exactGap = !expected.empty();
			idle = 0;
		}
		idle++;
	}
}

static std::vector<uint8_t> RandomFrame() {
	int len;
	switch (rng() % 4) {
	case 0: len = 1 + rng() % 4; break;
	case 1: len = MAX_FRAME - rng() % 4; break;
	default: len = 60 + rng() % (MAX_FRAME - 59); break;
	}
	std::vector<uint8_t> f(len);
	for (uint8_t& b : f) b = (uint8_t)rng();
	return f;
}

static void Round(int frames, double prob, uint16_t gap, bool full = false) {
	dut->gap = gap;
	validProb = prob;
	afterFrame = false;
	for (int i = 0; i < frames; i++) {
		toSend.push_back(RandomFrame());
		if (full) toSend.back().resize(MAX_FRAME);
	}
	uint64_t limit = cycle + 20000000;
	while (!toSend.empty() || !expected.empty() || inFrame) {
		if (cycle > limit) Fail("timeout");
		Tick();
	}
	for (int i = 0; i < std::max<int>(gap, MIN_GAP) + 20; i++) Tick();
	if (!expected.empty()) Fail("frame never came out");
}

int main(int argc, char** argv) {
	const uint64_t seed = argc > 1 ? std::strtoull(argv[1], nullptr, 0) : 1;
	const int rounds = argc > 2 ? std::atoi(argv[2]) : 12;
	rng.seed(seed);
	Verilated::commandArgs(argc, argv);
	dut = new Vaxis_to_gmii;

	dut->rst = 1;
	for (int i = 0; i < 4; i++) Tick();
	dut->rst = 0;
	for (int i = 0; i < 20; i++) Tick();
	if (dut->gmii_rx_dv) Fail("rx_dv with nothing sent");

	const uint16_t gaps[] = {0, 5, 11, 12, 13, 100, 7000};
	const double probs[] = {1.0, 0.5, 0.05};
	Round(30, 1.0, 7000, true);
	for (int r = 0; r < rounds; r++)
		Round(1 + rng() % 30, probs[r % 3], gaps[rng() % 7]);

	if (!sawFull) Fail("buffer never filled");
	if (!exactGaps) Fail("no exact gap checked");
	std::printf("PASS seed %llu: %llu frames, %llu exact gaps, %llu cycles\n", (unsigned long long)seed,
	            (unsigned long long)framesChecked, (unsigned long long)exactGaps, (unsigned long long)cycle);
	delete dut;
	return 0;
}
