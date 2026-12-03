/*
 *
 *   ZedBoard block-design top
 *   github/devanandanj
 *
 *
 */

`default_nettype none

module zed_top #(
    parameter [15:0] LOCATE     = 16'd1,
    parameter [31:0] BASE_PRICE = 32'd1_000_000
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 ps_clk CLK" *)
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_RESET ps_aresetn" *)
    input  wire        ps_clk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 ps_aresetn RST" *)
    (* X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input  wire        ps_aresetn,
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF s_axis" *)
    input  wire        rx_clk,
    (* X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF m_axis" *)
    input  wire        tx_clk,

    input  wire [31:0] gpio_o,
    output wire [31:0] gpio_i,

    input  wire [ 7:0] s_axis_tdata,
    input  wire        s_axis_tvalid,
    output wire        s_axis_tready,
    input  wire        s_axis_tlast,

    output wire [ 7:0] m_axis_tdata,
    output wire        m_axis_tvalid,
    input  wire        m_axis_tready,
    output wire        m_axis_tlast
);

  reg rst_q;
  always @(posedge ps_clk) rst_q <= !ps_aresetn || gpio_o[17];

  (* ASYNC_REG = "TRUE" *) reg [1:0] flush_q;
  always @(posedge tx_clk) flush_q <= {flush_q[0], gpio_o[16]};

  wire [4:0] status;
  (* ASYNC_REG = "TRUE" *) reg [4:0] status_q0, status_q1;
  always @(posedge ps_clk) begin
    status_q0 <= status;
    status_q1 <= status_q0;
  end
  assign gpio_i = {27'd0, status_q1};

  zed_core #(
      .LOCATE    (LOCATE),
      .BASE_PRICE(BASE_PRICE)
  ) core (
      .rx_clk       (rx_clk),
      .tx_clk       (tx_clk),
      .rst_async    (rst_q),
      .s_tdata      (s_axis_tdata),
      .s_tvalid     (s_axis_tvalid),
      .s_tready     (s_axis_tready),
      .s_tlast      (s_axis_tlast),
      .gap          (gpio_o[15:0]),
      .m_tdata      (m_axis_tdata),
      .m_tvalid     (m_axis_tvalid),
      .m_tready     (m_axis_tready),
      .m_tlast      (m_axis_tlast),
      .flush        (flush_q[1]),
      .mold_gap_seen(status[0]),
      .book_tainted (status[1]),
      .cmd_overrun  (status[2]),
      .snap_overflow(status[3]),
      .tx_overflow  (status[4])
  );

endmodule

`default_nettype wire
