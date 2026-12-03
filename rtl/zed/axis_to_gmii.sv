/*
 *
 *   AXI-Stream to GMII receive
 *   github/devanandanj
 *
 *
 */

`default_nettype none

module axis_to_gmii #(
    parameter int DEPTH = 4096
) (
    input wire logic clk,
    input wire logic rst,

    input  wire logic [7:0] s_tdata,
    input  wire logic       s_tvalid,
    output logic            s_tready,
    input  wire logic       s_tlast,

    input wire logic [15:0] gap,

    output logic [7:0] gmii_rxd,
    output logic       gmii_rx_dv,
    output logic       gmii_rx_er
);

  localparam int A = $clog2(DEPTH);
  localparam logic [15:0] MIN_GAP = 16'd12;

  logic [8:0] mem[0:DEPTH-1];
  logic [A:0] wr_ptr, rd_ptr, frames;
  logic [ 8:0] rd_q;
  logic [ 2:0] pre_cnt;
  logic [15:0] gap_cnt;

  typedef enum logic [1:0] {
    IDLE,
    PRE,
    DATA
  } state_t;
  state_t state;

  wire write = s_tvalid && s_tready;
  wire read = (state == PRE && pre_cnt == 3'd7) || (state == DATA && !rd_q[8]);
  wire done = state == DATA && rd_q[8];

  assign s_tready   = (wr_ptr - rd_ptr) != DEPTH[A:0];
  assign gmii_rx_er = 1'b0;

  always_ff @(posedge clk) begin
    if (write) mem[wr_ptr[A-1:0]] <= {s_tlast, s_tdata};
    if (read) rd_q <= mem[rd_ptr[A-1:0]];
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      wr_ptr     <= '0;
      rd_ptr     <= '0;
      frames     <= '0;
      state      <= IDLE;
      pre_cnt    <= '0;
      gap_cnt    <= '0;
      gmii_rxd   <= '0;
      gmii_rx_dv <= 1'b0;
    end else begin
      if (write) wr_ptr <= wr_ptr + 1'b1;
      if (read) rd_ptr <= rd_ptr + 1'b1;
      frames <= frames + {{A{1'b0}}, write && s_tlast} - {{A{1'b0}}, done};

      case (state)
        IDLE: begin
          gmii_rx_dv <= 1'b0;
          if (gap_cnt != 16'd0) gap_cnt <= gap_cnt - 16'd1;
          else if (frames != '0) begin
            state   <= PRE;
            pre_cnt <= '0;
          end
        end
        PRE: begin
          gmii_rx_dv <= 1'b1;
          gmii_rxd   <= pre_cnt == 3'd7 ? 8'hD5 : 8'h55;
          pre_cnt    <= pre_cnt + 3'd1;
          if (pre_cnt == 3'd7) state <= DATA;
        end
        DATA: begin
          gmii_rxd <= rd_q[7:0];
          if (rd_q[8]) begin
            state   <= IDLE;
            gap_cnt <= (gap < MIN_GAP ? MIN_GAP : gap) - 16'd1;
          end
        end
        default: state <= IDLE;
      endcase
    end
  end

endmodule

`default_nettype wire
