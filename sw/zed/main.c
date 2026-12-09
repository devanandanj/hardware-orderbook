/*
 *
 *   ZedBoard run: frames.bin from SD or JTAG through the order book, captured to out.bin
 *   github/devanandanj
 *
 *
 */

#include "ff.h"
#include "sleep.h"
#include "xaxidma_hw.h"
#include "xgpio_l.h"
#include "xil_cache.h"
#include "xil_printf.h"
#include "xiltimer.h"
#include "xparameters.h"

#define DMA_BASE XPAR_XAXIDMA_0_BASEADDR
#define GPIO_BASE XPAR_XGPIO_0_BASEADDR

#define GAP 8000u
#define FLUSH (1u << 16)
#define CORE_RESET (1u << 17)

#define IN_MAX (48u << 20)
#define OUT_MAX ((1u << 26) - 1)
#define MAX_FRAME 1518u

// fixed DDR addresses, shared with run.tcl
static u8 *const in = (u8 *)0x10000000;
static u8 *const out = (u8 *)0x14000000;
static volatile u32 *const mbox = (volatile u32 *)0x0FFFF000;
#define MBOX_JTAG 0x4A544147u
#define MBOX_DONE 0x444F4E45u
#define MBOX_FAIL 0x4641494Cu
enum { M_MAGIC, M_IN_SIZE, M_OUT_SIZE, M_STATUS };

static FATFS fs;

static const char *const status_names[] = {"mold_gap_seen", "book_tainted", "cmd_overrun", "snap_overflow",
                                           "tx_overflow"};

static u32 us_since(XTime t0) {
	XTime t;
	XTime_GetTime(&t);
	return (u32)((t - t0) / (COUNTS_PER_SECOND / 1000000));
}

static u32 dma_sr(u32 ch) { return XAxiDma_ReadReg(DMA_BASE + ch, XAXIDMA_SR_OFFSET); }

static int dma_wait(u32 ch, const char *what, u32 timeout_us) {
	XTime t0;
	XTime_GetTime(&t0);
	for (;;) {
		u32 sr = dma_sr(ch);
		if (sr & XAXIDMA_ERR_ALL_MASK) {
			xil_printf("FAIL: %s DMA error, status 0x%08x\r\n", what, sr);
			return -1;
		}
		if (sr & XAXIDMA_IRQ_IOC_MASK) {
			XAxiDma_WriteReg(DMA_BASE + ch, XAXIDMA_SR_OFFSET, XAXIDMA_IRQ_IOC_MASK);
			return 0;
		}
		if (us_since(t0) > timeout_us) {
			xil_printf("FAIL: %s timed out, status 0x%08x\r\n", what, sr);
			return -1;
		}
	}
}

static int load(const char *name, u32 *size) {
	FIL f;
	UINT got;
	if (f_open(&f, name, FA_READ) != FR_OK) {
		xil_printf("FAIL: cannot open %s\r\n", name);
		return -1;
	}
	*size = f_size(&f);
	if (*size > IN_MAX) {
		xil_printf("FAIL: %s is %u bytes, max %u\r\n", name, *size, IN_MAX);
		f_close(&f);
		return -1;
	}
	FRESULT r = f_read(&f, in, *size, &got);
	f_close(&f);
	if (r != FR_OK || got != *size) {
		xil_printf("FAIL: read %u of %u bytes of %s\r\n", got, *size, name);
		return -1;
	}
	return 0;
}

static int save(const char *name, u32 size) {
	FIL f;
	UINT put;
	if (f_open(&f, name, FA_CREATE_ALWAYS | FA_WRITE) != FR_OK) {
		xil_printf("FAIL: cannot create %s\r\n", name);
		return -1;
	}
	FRESULT r = f_write(&f, out, size, &put);
	f_close(&f);
	if (r != FR_OK || put != size) {
		xil_printf("FAIL: wrote %u of %u bytes of %s\r\n", put, size, name);
		return -1;
	}
	return 0;
}

static void post(u32 magic) {
	mbox[M_MAGIC] = magic;
	Xil_DCacheFlushRange((UINTPTR)mbox, 16);
}

static int run(int jtag) {
	u32 size;
	if (jtag) {
		size = mbox[M_IN_SIZE];
		if (size > IN_MAX) {
			xil_printf("FAIL: JTAG loaded %u bytes, max %u\r\n", size, IN_MAX);
			return 1;
		}
		xil_printf("frames.bin over JTAG: %u bytes\r\n", size);
	} else {
		if (f_mount(&fs, "0:/", 1) != FR_OK) {
			xil_printf("FAIL: no FAT SD card\r\n");
			return 1;
		}
		if (load("frames.bin", &size)) return 1;
		xil_printf("frames.bin: %u bytes\r\n", size);
	}

	XAxiDma_WriteReg(DMA_BASE, XAXIDMA_CR_OFFSET, XAXIDMA_CR_RESET_MASK);
	while (XAxiDma_ReadReg(DMA_BASE, XAXIDMA_CR_OFFSET) & XAXIDMA_CR_RESET_MASK);
	XGpio_WriteReg(GPIO_BASE, XGPIO_DATA_OFFSET, GAP | CORE_RESET);
	usleep(10);
	XGpio_WriteReg(GPIO_BASE, XGPIO_DATA_OFFSET, GAP);
	usleep(1000);  // the order table clears its 16k slots after reset

	Xil_DCacheFlushRange((UINTPTR)in, size);
	Xil_DCacheInvalidateRange((UINTPTR)out, OUT_MAX + 1);

	XAxiDma_WriteReg(DMA_BASE + XAXIDMA_RX_OFFSET, XAXIDMA_CR_OFFSET, XAXIDMA_CR_RUNSTOP_MASK);
	XAxiDma_WriteReg(DMA_BASE + XAXIDMA_RX_OFFSET, XAXIDMA_DESTADDR_OFFSET, (u32)(UINTPTR)out);
	XAxiDma_WriteReg(DMA_BASE + XAXIDMA_RX_OFFSET, XAXIDMA_BUFFLEN_OFFSET, OUT_MAX);
	XAxiDma_WriteReg(DMA_BASE + XAXIDMA_TX_OFFSET, XAXIDMA_CR_OFFSET, XAXIDMA_CR_RUNSTOP_MASK);

	XTime t0;
	XTime_GetTime(&t0);
	u32 pos = 0, frames = 0;
	while (pos < size) {
		u32 len = (u32)in[pos] << 8 | in[pos + 1];
		if (len == 0 || len > MAX_FRAME || pos + 4 + len > size) {
			xil_printf("FAIL: bad record at byte %u, length %u\r\n", pos, len);
			return 1;
		}
		XAxiDma_WriteReg(DMA_BASE + XAXIDMA_TX_OFFSET, XAXIDMA_SRCADDR_OFFSET, (u32)(UINTPTR)(in + pos + 4));
		XAxiDma_WriteReg(DMA_BASE + XAXIDMA_TX_OFFSET, XAXIDMA_BUFFLEN_OFFSET, len);
		if (dma_wait(XAXIDMA_TX_OFFSET, "frame send", 1000000)) {
			xil_printf("at frame %u\r\n", frames);
			return 1;
		}
		pos += (4 + len + 3) & ~3u;
		frames++;
	}
	u32 send_us = us_since(t0);

	// axis_to_gmii may still hold 4096 bytes: up to 64 minimum frames, each followed by GAP cycles at 125 MHz
	usleep(2 * (4096 + 64 * (GAP + 8)) / 125 + 1000);
	XGpio_WriteReg(GPIO_BASE, XGPIO_DATA_OFFSET, GAP | FLUSH);
	if (dma_wait(XAXIDMA_RX_OFFSET, "capture end record", 2000000)) return 1;
	u32 got = XAxiDma_ReadReg(DMA_BASE + XAXIDMA_RX_OFFSET, XAXIDMA_BUFFLEN_OFFSET);
	u32 status = XGpio_ReadReg(GPIO_BASE, XGPIO_DATA2_OFFSET);
	XGpio_WriteReg(GPIO_BASE, XGPIO_DATA_OFFSET, GAP);
	Xil_DCacheInvalidateRange((UINTPTR)out, got);

	xil_printf("sent %u frames in %u us, captured %u bytes\r\n", frames, send_us, got);
	xil_printf("status:");
	for (u32 k = 0; k < 5; k++) xil_printf(" %s=%u", status_names[k], (status >> k) & 1);
	xil_printf("\r\n");
	if (got == OUT_MAX) xil_printf("WARNING: capture filled the whole buffer, out.bin is cut short\r\n");

	if (jtag) {
		mbox[M_OUT_SIZE] = got;
		mbox[M_STATUS] = status;
		xil_printf("capture left in DDR for run.tcl\r\nDONE\r\n");
		return 0;
	}
	if (save("out.bin", got)) return 1;
	xil_printf("wrote out.bin; check it with recv.py --file out.bin --golden <snapshot.bin>\r\nDONE\r\n");
	return 0;
}

int main(void) {
	xil_printf("\r\nhardware-orderbook on ZedBoard\r\n");
	int jtag = mbox[M_MAGIC] == MBOX_JTAG;
	if (jtag) post(0);
	int r = run(jtag);
	if (jtag) post(r ? MBOX_FAIL : MBOX_DONE);
	return r;
}
