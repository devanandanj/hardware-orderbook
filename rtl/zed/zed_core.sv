/*
 *
 *   ZedBoard core: DMA stream in, order book, DMA stream out
 *   github/devanandanj
 *
 *
 */

`default_nettype none

module zed_core #(
    parameter logic [47:0] MAC        = 48'h02_00_00_00_00_01,
    parameter logic [31:0] IP         = 32'hC0A8_0A02,
    parameter logic [15:0] PORT       = 16'd26400,
    parameter logic [47:0] HOST_MAC   = 48'h02_00_00_00_00_02,
    parameter logic [31:0] HOST_IP    = 32'hC0A8_0A01,
    parameter logic [15:0] HOST_PORT  = 16'd26401,
    parameter logic        FILTER_EN  = 1'b1,
    parameter logic [15:0] LOCATE     = 16'd1,
    parameter logic [31:0] BASE_PRICE = 32'd1_000_000
) (
    input wire logic rx_clk,
    input wire logic tx_clk,
    input wire logic rst_async,

    input  wire logic [ 7:0] s_tdata,
    input  wire logic        s_tvalid,
    output logic             s_tready,
    input  wire logic        s_tlast,
    input  wire logic [15:0] gap,

    output logic      [7:0] m_tdata,
    output logic            m_tvalid,
    input  wire logic       m_tready,
    output logic            m_tlast,
    input  wire logic       flush,

    output logic mold_gap_seen,
    output logic book_tainted,
    output logic cmd_overrun,
    output logic snap_overflow,
    output logic tx_overflow
);

  (* ASYNC_REG = "TRUE" *) logic [1:0] rx_rst_q, tx_rst_q;

  always_ff @(posedge rx_clk or posedge rst_async) begin
    if (rst_async) rx_rst_q <= 2'b11;
    else rx_rst_q <= {rx_rst_q[0], 1'b0};
  end

  always_ff @(posedge tx_clk or posedge rst_async) begin
    if (rst_async) tx_rst_q <= 2'b11;
    else tx_rst_q <= {tx_rst_q[0], 1'b0};
  end

  logic [7:0] rxd, txd;
  logic rx_dv, rx_er, tx_en, tx_er;

  axis_to_gmii feed (
      .clk       (rx_clk),
      .rst       (rx_rst_q[1]),
      .s_tdata   (s_tdata),
      .s_tvalid  (s_tvalid),
      .s_tready  (s_tready),
      .s_tlast   (s_tlast),
      .gap       (gap),
      .gmii_rxd  (rxd),
      .gmii_rx_dv(rx_dv),
      .gmii_rx_er(rx_er)
  );

  orderbook_top #(
      .MAC       (MAC),
      .IP        (IP),
      .PORT      (PORT),
      .HOST_MAC  (HOST_MAC),
      .HOST_IP   (HOST_IP),
      .HOST_PORT (HOST_PORT),
      .FILTER_EN (FILTER_EN),
      .LOCATE    (LOCATE),
      .BASE_PRICE(BASE_PRICE)
  ) core (
      .gmii_rx_clk  (rx_clk),
      .gtx_clk      (tx_clk),
      .rst_async    (rx_rst_q[1]),
      .gmii_rxd     (rxd),
      .gmii_rx_dv   (rx_dv),
      .gmii_rx_er   (rx_er),
      .gmii_txd     (txd),
      .gmii_tx_en   (tx_en),
      .gmii_tx_er   (tx_er),
      .mold_gap_seen(mold_gap_seen),
      .book_tainted (book_tainted),
      .cmd_overrun  (cmd_overrun),
      .snap_overflow(snap_overflow)
  );

  gmii_to_axis capture (
      .clk       (tx_clk),
      .rst       (tx_rst_q[1]),
      .gmii_txd  (txd),
      .gmii_tx_en(tx_en),
      .gmii_tx_er(tx_er),
      .m_tdata   (m_tdata),
      .m_tvalid  (m_tvalid),
      .m_tready  (m_tready),
      .m_tlast   (m_tlast),
      .flush     (flush),
      .overflow  (tx_overflow)
  );

endmodule

`default_nettype wire
