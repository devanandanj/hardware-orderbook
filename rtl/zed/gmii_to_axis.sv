/*
 *
 *   GMII transmit to AXI-Stream
 *   github/devanandanj
 *
 *
 */

`default_nettype none

module gmii_to_axis #(
    parameter int DEPTH = 8192
) (
    input wire logic clk,
    input wire logic rst,

    input wire logic [7:0] gmii_txd,
    input wire logic       gmii_tx_en,
    input wire logic       gmii_tx_er,

    output logic      [7:0] m_tdata,
    output logic            m_tvalid,
    input  wire logic       m_tready,
    output logic            m_tlast,

    input  wire logic flush,
    output logic      overflow
);

  localparam int A = $clog2(DEPTH);
  localparam int LEN_DEPTH = DEPTH / 64;
  localparam int LA = $clog2(LEN_DEPTH);

  logic [7:0] mem[0:DEPTH-1];
  logic [15:0] len_mem[0:LEN_DEPTH-1];

  logic [A:0] wr_ptr, commit_ptr, rd_ptr;
  logic [LA:0] len_wr, len_rd;

  logic in_frame, dropping, frame_er;
  logic [14:0] frame_len;

  wire space = (wr_ptr - rd_ptr) != DEPTH[A:0];
  wire len_room = (len_wr - len_rd) != LEN_DEPTH[LA:0];
  wire store = gmii_tx_en && in_frame && !dropping && space;
  wire frame_end = !gmii_tx_en && in_frame;
  wire empty_frame = frame_end && frame_len == '0 && !dropping;
  wire commit = frame_end && !dropping && len_room && frame_len != '0;

  always_ff @(posedge clk) begin
    if (store) mem[wr_ptr[A-1:0]] <= gmii_txd;
    if (commit) len_mem[len_wr[LA-1:0]] <= {frame_er, frame_len};
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      wr_ptr     <= '0;
      commit_ptr <= '0;
      len_wr     <= '0;
      in_frame   <= 1'b0;
      dropping   <= 1'b0;
      frame_er   <= 1'b0;
      frame_len  <= '0;
      overflow   <= 1'b0;
    end else if (frame_end) begin
      in_frame <= 1'b0;
      if (commit) begin
        commit_ptr <= wr_ptr;
        len_wr     <= len_wr + 1'b1;
      end else if (!empty_frame) begin
        wr_ptr   <= commit_ptr;
        overflow <= 1'b1;
      end
    end else if (gmii_tx_en && !in_frame) begin
      if (gmii_txd == 8'hD5) begin
        in_frame  <= 1'b1;
        dropping  <= 1'b0;
        frame_er  <= 1'b0;
        frame_len <= '0;
      end
    end else if (gmii_tx_en) begin
      frame_er <= frame_er | gmii_tx_er;
      if (store) begin
        wr_ptr    <= wr_ptr + 1'b1;
        frame_len <= frame_len + 1'b1;
      end else dropping <= 1'b1;
    end
  end

  typedef enum logic [2:0] {
    R_IDLE,
    R_HI,
    R_LO,
    R_DATA,
    R_END_HI,
    R_END_LO,
    R_DONE
  } rstate_t;
  rstate_t rstate;

  logic [15:0] len_head;
  logic [14:0] to_read, to_send;
  logic [7:0] rd_q;
  logic q_valid;

  logic head_valid, head_last;
  logic [7:0] head_data;

  always_comb begin
    len_head   = len_mem[len_rd[LA-1:0]];
    head_valid = 1'b1;
    head_last  = 1'b0;
    head_data  = 8'h00;
    case (rstate)
      R_HI:     head_data = len_head[15:8];
      R_LO:     head_data = len_head[7:0];
      R_DATA: begin
        head_valid = q_valid;
        head_data  = rd_q;
      end
      R_END_HI: ;
      R_END_LO: head_last = 1'b1;
      default:  head_valid = 1'b0;
    endcase
  end

  wire out_free = !m_tvalid || m_tready;
  wire advance = head_valid && out_free;
  wire q_take = rstate == R_DATA && advance;
  wire rd_issue = to_read != '0 && (!q_valid || q_take);

  always_ff @(posedge clk) begin
    if (rd_issue) rd_q <= mem[rd_ptr[A-1:0]];
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      rstate   <= R_IDLE;
      rd_ptr   <= '0;
      len_rd   <= '0;
      to_read  <= '0;
      to_send  <= '0;
      q_valid  <= 1'b0;
      m_tvalid <= 1'b0;
      m_tlast  <= 1'b0;
      m_tdata  <= '0;
    end else begin
      if (rd_issue) begin
        rd_ptr  <= rd_ptr + 1'b1;
        to_read <= to_read - 1'b1;
        q_valid <= 1'b1;
      end else if (q_take) q_valid <= 1'b0;

      if (advance) begin
        m_tvalid <= 1'b1;
        m_tdata  <= head_data;
        m_tlast  <= head_last;
      end else if (out_free) m_tvalid <= 1'b0;

      case (rstate)
        R_IDLE: begin
          if (len_wr != len_rd) rstate <= R_HI;
          else if (flush) rstate <= R_END_HI;
        end
        R_HI:
        if (advance) begin
          to_read <= len_head[14:0];
          to_send <= len_head[14:0];
          rstate  <= R_LO;
        end
        R_LO:
        if (advance) begin
          len_rd <= len_rd + 1'b1;
          rstate <= to_send == '0 ? R_IDLE : R_DATA;
        end
        R_DATA:
        if (advance) begin
          to_send <= to_send - 1'b1;
          if (to_send == 15'd1) rstate <= R_IDLE;
        end
        R_END_HI: if (advance) rstate <= R_END_LO;
        R_END_LO: if (advance) rstate <= R_DONE;
        default:  ;
      endcase
    end
  end

endmodule

`default_nettype wire
