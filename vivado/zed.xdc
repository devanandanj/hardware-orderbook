# No PL pins: everything goes through the PS. The core treats rx, tx and the 100 MHz
# control clock as unrelated, so its crossings are all synchronizers or gray-code FIFOs.
set_clock_groups -asynchronous \
    -group [get_clocks -of_objects [get_pins -hier -filter {NAME =~ */ps/inst/FCLK_CLK0}]] \
    -group [get_clocks -of_objects [get_pins -hier -filter {NAME =~ */clk/inst/clk_out1}]] \
    -group [get_clocks -of_objects [get_pins -hier -filter {NAME =~ */clk/inst/clk_out2}]]
