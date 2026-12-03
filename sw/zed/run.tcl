lassign $argv hw elf
connect
targets -set -filter {name =~ "APU*"}
rst -system
after 1000
fpga -file $hw/zed.bit
source $hw/ps7_init.tcl
ps7_init
ps7_post_config
targets -set -filter {name =~ "*A9*#0"}
dow $elf
con
disconnect
