#include <cstdio>
#include <cstdlib>
#include <deque>
#include <random>
#include <vector>

#include "Vgmii_to_axis.h"
#include "verilated.h"

static constexpr int MAX_FRAME = 1518;

struct Frame {
	std::vector<uint8_t> bytes;
	bool er;
};

static Vgmii_to_axis* dut;
static std::mt19937_64 rng;
static uint64_t cycle;

static std::deque<std::pair<uint8_t, std::pair<bool, bool>>> wire;  // txd, tx_en, tx_er
static std::deque<Frame> sent;
static double readyProb;
static bool stallLong;

static std::vector<uint8_t> rec;
static bool endSeen;
static uint64_t framesOut, dropped, endRecords;

[[noreturn]] static void Fail(const char* what) {
	std::printf("FAIL cycle %llu: %s\n", (unsigned long long)cycle, what);
	std::exit(1);
}

static void Queue(const Frame& f, int preamble, int gapCycles) {
	for (int k = 0; k < preamble; k++) wire.push_back({0x55, {true, false}});
	wire.push_back({0xD5, {true, false}});
	size_t erAt = f.er ? rng() % f.bytes.size() : f.bytes.size();
	for (size_t k = 0; k < f.bytes.size(); k++) wire.push_back({f.bytes[k], {true, k == erAt}});
	for (int k = 0; k < gapCycles; k++) wire.push_back({(uint8_t)rng(), {false, false}});
	if (!f.bytes.empty()) sent.push_back(f);
}

static void Record() {
	size_t len = (rec[0] & 0x7F) << 8 | rec[1];
	bool er = rec[0] & 0x80;
	if (len == 0 && !er) {
		endSeen = true;
		return;
	}
	for (;;) {
		if (sent.empty()) Fail("record matches no sent frame");
		const Frame f = sent.front();
		sent.pop_front();
		if (f.bytes.size() == len && f.er == er && std::equal(f.bytes.begin(), f.bytes.end(), rec.begin() + 2)) break;
		if (!dut->overflow) Fail("frame missing or wrong without overflow");
		dropped++;
	}
	framesOut++;
}

static void Tick(bool flush) {
	bool ready = stallLong ? false : std::uniform_real_distribution<double>(0, 1)(rng) < readyProb;
	dut->m_tready = ready;
	dut->flush = flush;
	if (!wire.empty()) {
		dut->gmii_txd = wire.front().first;
		dut->gmii_tx_en = wire.front().second.first;
		dut->gmii_tx_er = wire.front().second.second;
		wire.pop_front();
	} else {
		dut->gmii_txd = (uint8_t)rng();
		dut->gmii_tx_en = 0;
		dut->gmii_tx_er = 0;
	}
	dut->clk = 0;
	dut->eval();
	bool take = dut->m_tvalid && ready;
	uint8_t data = dut->m_tdata;
	bool last = dut->m_tlast;
	dut->clk = 1;
	dut->eval();
	cycle++;

	if (!take) return;
	if (endSeen) Fail("data after the end record");
	rec.push_back(data);
	if (rec.size() >= 2) {
		size_t len = (rec[0] & 0x7F) << 8 | rec[1];
		if (rec.size() == len + 2) {
			bool end = len == 0 && !(rec[0] & 0x80);
			if (last != end) Fail(end ? "end record without tlast" : "tlast inside the stream");
			if (end) endRecords++;
			Record();
			rec.clear();
			return;
		}
	}
	if (last) Fail("tlast inside a record");
}

static Frame RandomFrame() {
	int len;
	switch (rng() % 5) {
	case 0: len = rng() % 4; break;
	case 1: len = MAX_FRAME; break;
	case 2: len = 64 + rng() % 40; break;
	default: len = 1 + rng() % MAX_FRAME; break;
	}
	Frame f{std::vector<uint8_t>(len), len > 0 && rng() % 8 == 0};
	for (uint8_t& b : f.bytes) b = (uint8_t)rng();
	return f;
}

static void Round(int frames, double prob, bool stall) {
	dut->rst = 1;
	stallLong = false;
	readyProb = 1.0;
	for (int i = 0; i < 4; i++) Tick(false);
	dut->rst = 0;
	if (dut->overflow) Fail("overflow after reset");
	rec.clear();
	sent.clear();
	endSeen = false;
	const uint64_t droppedBefore = dropped;

	readyProb = prob;
	stallLong = stall;
	for (int i = 0; i < frames; i++) Queue(RandomFrame(), 1 + rng() % 7, 1 + rng() % 20);
	while (!wire.empty()) Tick(false);
	stallLong = false;
	for (int i = 0; i < 64; i++) Tick(false);
	uint64_t limit = cycle + 10000000;
	while (!endSeen) {
		if (cycle > limit) Fail("end record never came");
		Tick(true);
	}
	for (int i = 0; i < 200; i++) Tick(true);
	if (!sent.empty()) {
		if (!dut->overflow) Fail("frames missing at the end without overflow");
		dropped += sent.size();
	}
	if (prob == 1.0 && !stall && dropped != droppedBefore) Fail("dropped a frame while always ready");
	if (stall && dropped == droppedBefore) Fail("long stall dropped nothing");
}

int main(int argc, char** argv) {
	const uint64_t seed = argc > 1 ? std::strtoull(argv[1], nullptr, 0) : 1;
	const int rounds = argc > 2 ? std::atoi(argv[2]) : 12;
	rng.seed(seed);
	Verilated::commandArgs(argc, argv);
	dut = new Vgmii_to_axis;

	Round(40, 1.0, true);
	const double probs[] = {1.0, 0.5, 0.05};
	for (int r = 0; r < rounds; r++) Round(1 + rng() % 40, probs[r % 3], false);

	std::printf("PASS seed %llu: %llu frames out, %llu dropped on overflow, %llu end records, %llu cycles\n",
	            (unsigned long long)seed, (unsigned long long)framesOut, (unsigned long long)dropped,
	            (unsigned long long)endRecords, (unsigned long long)cycle);
	delete dut;
	return 0;
}
