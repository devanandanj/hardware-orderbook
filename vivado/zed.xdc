# No PL pins: everything goes through the PS. rx and tx come from one MMCM and are timed
# as synchronous. The clock converters constrain their own crossings to the 100 MHz PS
# clock; the ones below are zed_top's: a reset, a flush flag, the status flags and the
# gap, which software sets before a run.
set top [get_cells -hier -filter {NAME =~ */top/inst}]
set_false_path -from [get_cells $top/rst_q_reg]
set_false_path -to [get_pins $top/flush_q_reg[0]/D]
set_false_path -to [get_pins $top/status_q0_reg[*]/D]
set_false_path -from [get_clocks -of_objects [get_pins -hier -filter {NAME =~ */ps/inst/FCLK_CLK0}]] \
    -to [get_cells $top/core/feed/gap_cnt_reg[*]]
