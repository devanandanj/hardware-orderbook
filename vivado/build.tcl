# vivado -mode batch -source build.tcl -tclargs <locate> <base_price> <out_dir>

lassign $argv locate base out
set_param general.maxThreads 4
set root [file normalize [file dirname [info script]]/..]
file mkdir $out
create_project -force zed $out/proj -part xc7z020clg484-1

set_property include_dirs [list $root/rtl $root/spec/generated] [current_fileset]
add_files [concat \
    [lmap f {book_pkg orderbook_top ingress book order_table price_slot price_book egress async_fifo} {set f $root/rtl/$f.sv}] \
    [glob $root/ethernet/rtl/*.sv] [glob $root/rtl/zed/*.sv] $root/rtl/zed/zed_top.v \
    $root/spec/generated/itch_defs.vh]
set_property is_global_include true [get_files itch_defs.vh]
add_files -fileset constrs_1 $root/vivado/zed.xdc
update_compile_order -fileset sources_1

create_bd_design zed

set ps [create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7 ps]
set_property -dict [list CONFIG.PCW_IMPORT_BOARD_PRESET {ZedBoard}] $ps
set_property -dict [list CONFIG.PCW_USE_S_AXI_HP0 {1} CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {100}] $ps
make_bd_intf_pins_external [get_bd_intf_pins ps/DDR] [get_bd_intf_pins ps/FIXED_IO]
set_property name DDR [get_bd_intf_ports DDR_0]
set_property name FIXED_IO [get_bd_intf_ports FIXED_IO_0]

set clk [create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz clk]
set_property -dict [list CONFIG.PRIM_IN_FREQ {100} CONFIG.USE_RESET {false} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {125} CONFIG.CLKOUT2_USED {true} CONFIG.CLKOUT2_REQUESTED_OUT_FREQ {125}] $clk

foreach r {rst_ps rst_rx rst_tx} { create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset $r }

set dma [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_dma dma]
set_property -dict [list CONFIG.c_include_sg {0} CONFIG.c_sg_length_width {26} \
    CONFIG.c_m_axi_mm2s_data_width {32} CONFIG.c_m_axis_mm2s_tdata_width {32} CONFIG.c_include_mm2s_dre {0} \
    CONFIG.c_m_axi_s2mm_data_width {32} CONFIG.c_s_axis_s2mm_tdata_width {32} CONFIG.c_include_s2mm_dre {0}] $dma

set gpio [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio gpio]
set_property -dict [list CONFIG.C_IS_DUAL {1} CONFIG.C_ALL_OUTPUTS {1} CONFIG.C_GPIO_WIDTH {32} \
    CONFIG.C_ALL_INPUTS_2 {1} CONFIG.C_GPIO2_WIDTH {32}] $gpio

set cc_in [create_bd_cell -type ip -vlnv xilinx.com:ip:axis_clock_converter cc_in]
set dw_in [create_bd_cell -type ip -vlnv xilinx.com:ip:axis_dwidth_converter dw_in]
set dw_out [create_bd_cell -type ip -vlnv xilinx.com:ip:axis_dwidth_converter dw_out]
set cc_out [create_bd_cell -type ip -vlnv xilinx.com:ip:axis_clock_converter cc_out]
set_property -dict [list CONFIG.TDATA_NUM_BYTES {4} CONFIG.HAS_TKEEP {1} CONFIG.HAS_TLAST {1} CONFIG.IS_ACLK_ASYNC {1}] $cc_in
set_property -dict [list CONFIG.S_TDATA_NUM_BYTES {4} CONFIG.M_TDATA_NUM_BYTES {1} CONFIG.HAS_TKEEP {1} CONFIG.HAS_TLAST {1}] $dw_in
set_property -dict [list CONFIG.S_TDATA_NUM_BYTES {1} CONFIG.M_TDATA_NUM_BYTES {4} CONFIG.HAS_TKEEP {1} CONFIG.HAS_TLAST {1}] $dw_out
set_property -dict [list CONFIG.TDATA_NUM_BYTES {4} CONFIG.HAS_TKEEP {1} CONFIG.HAS_TLAST {1} CONFIG.IS_ACLK_ASYNC {1}] $cc_out

set top [create_bd_cell -type module -reference zed_top top]
set_property -dict [list CONFIG.LOCATE $locate CONFIG.BASE_PRICE $base] $top

set gp [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect gp]
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {2}] $gp
set hp [create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect hp]
set_property -dict [list CONFIG.NUM_SI {2} CONFIG.NUM_MI {1}] $hp

set ps_clk [get_bd_pins ps/FCLK_CLK0]
set rx_clk [get_bd_pins clk/clk_out1]
set tx_clk [get_bd_pins clk/clk_out2]
connect_bd_net $ps_clk [get_bd_pins clk/clk_in1] [get_bd_pins ps/M_AXI_GP0_ACLK] [get_bd_pins ps/S_AXI_HP0_ACLK] \
    [get_bd_pins dma/s_axi_lite_aclk] [get_bd_pins dma/m_axi_mm2s_aclk] [get_bd_pins dma/m_axi_s2mm_aclk] \
    [get_bd_pins gpio/s_axi_aclk] [get_bd_pins gp/aclk] [get_bd_pins hp/aclk] \
    [get_bd_pins cc_in/s_axis_aclk] [get_bd_pins cc_out/m_axis_aclk] [get_bd_pins top/ps_clk] [get_bd_pins rst_ps/slowest_sync_clk]
connect_bd_net $rx_clk [get_bd_pins cc_in/m_axis_aclk] [get_bd_pins dw_in/aclk] [get_bd_pins top/rx_clk] [get_bd_pins rst_rx/slowest_sync_clk]
connect_bd_net $tx_clk [get_bd_pins dw_out/aclk] [get_bd_pins cc_out/s_axis_aclk] [get_bd_pins top/tx_clk] [get_bd_pins rst_tx/slowest_sync_clk]

connect_bd_net [get_bd_pins ps/FCLK_RESET0_N] [get_bd_pins rst_ps/ext_reset_in] [get_bd_pins rst_rx/ext_reset_in] [get_bd_pins rst_tx/ext_reset_in]
connect_bd_net [get_bd_pins clk/locked] [get_bd_pins rst_ps/dcm_locked] [get_bd_pins rst_rx/dcm_locked] [get_bd_pins rst_tx/dcm_locked]
connect_bd_net [get_bd_pins rst_ps/interconnect_aresetn] [get_bd_pins gp/aresetn] [get_bd_pins hp/aresetn]
connect_bd_net [get_bd_pins rst_ps/peripheral_aresetn] [get_bd_pins dma/axi_resetn] [get_bd_pins gpio/s_axi_aresetn] \
    [get_bd_pins cc_in/s_axis_aresetn] [get_bd_pins cc_out/m_axis_aresetn] [get_bd_pins top/ps_aresetn]
connect_bd_net [get_bd_pins rst_rx/peripheral_aresetn] [get_bd_pins cc_in/m_axis_aresetn] [get_bd_pins dw_in/aresetn]
connect_bd_net [get_bd_pins rst_tx/peripheral_aresetn] [get_bd_pins dw_out/aresetn] [get_bd_pins cc_out/s_axis_aresetn]

connect_bd_intf_net [get_bd_intf_pins ps/M_AXI_GP0] [get_bd_intf_pins gp/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins gp/M00_AXI] [get_bd_intf_pins dma/S_AXI_LITE]
connect_bd_intf_net [get_bd_intf_pins gp/M01_AXI] [get_bd_intf_pins gpio/S_AXI]
connect_bd_intf_net [get_bd_intf_pins dma/M_AXI_MM2S] [get_bd_intf_pins hp/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins dma/M_AXI_S2MM] [get_bd_intf_pins hp/S01_AXI]
connect_bd_intf_net [get_bd_intf_pins hp/M00_AXI] [get_bd_intf_pins ps/S_AXI_HP0]

connect_bd_intf_net [get_bd_intf_pins dma/M_AXIS_MM2S] [get_bd_intf_pins cc_in/S_AXIS]
connect_bd_intf_net [get_bd_intf_pins cc_in/M_AXIS] [get_bd_intf_pins dw_in/S_AXIS]
connect_bd_intf_net [get_bd_intf_pins dw_in/M_AXIS] [get_bd_intf_pins top/s_axis]
connect_bd_intf_net [get_bd_intf_pins top/m_axis] [get_bd_intf_pins dw_out/S_AXIS]
connect_bd_intf_net [get_bd_intf_pins dw_out/M_AXIS] [get_bd_intf_pins cc_out/S_AXIS]
connect_bd_intf_net [get_bd_intf_pins cc_out/M_AXIS] [get_bd_intf_pins dma/S_AXIS_S2MM]

connect_bd_net [get_bd_pins gpio/gpio_io_o] [get_bd_pins top/gpio_o]
connect_bd_net [get_bd_pins top/gpio_i] [get_bd_pins gpio/gpio2_io_i]

assign_bd_address
set_property offset 0x40400000 [get_bd_addr_segs ps/Data/SEG_dma_Reg]
set_property offset 0x41200000 [get_bd_addr_segs ps/Data/SEG_gpio_Reg]
validate_bd_design
save_bd_design

set bd [get_files zed.bd]
# one global synthesis instead of a run per IP: the per-IP runs in parallel exhaust 16 GB
set_property synth_checkpoint_mode None $bd
generate_target all $bd
add_files -norecurse [make_wrapper -files $bd -top]
set_property top zed_wrapper [current_fileset]
update_compile_order -fileset sources_1

launch_runs impl_1 -to_step write_bitstream -jobs 1
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} { error "implementation failed" }

open_run impl_1
report_timing_summary -file $out/timing.rpt
report_utilization -file $out/util.rpt
report_clock_interaction -file $out/clocks.rpt
report_methodology -file $out/methodology.rpt
report_cdc -details -file $out/cdc.rpt
set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
puts "WNS $wns ns, WHS $whs ns"
file copy -force [glob $out/proj/zed.runs/impl_1/*.bit] $out/zed.bit
write_hw_platform -fixed -include_bit -force $out/zed.xsa
if {$wns < 0 || $whs < 0} { error "timing not met: WNS $wns WHS $whs" }
