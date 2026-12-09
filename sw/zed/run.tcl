lassign $argv hw elf frames out
set mbox 0x0FFFF000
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
if {$frames eq ""} {
  con
  disconnect
  return
}

set size [file size $frames]
puts "loading $frames ($size bytes) over JTAG"
dow -data $frames 0x10000000
mwr [expr {$mbox + 4}] $size
mwr $mbox 0x4A544147
con

set t0 [clock seconds]
after 3000
while 1 {
  stop
  set magic [mrd -value $mbox]
  if {$magic == 0x444F4E45 || $magic == 0x4641494C} break
  if {[clock seconds] - $t0 > 120} { error "no result after 120 s, see the console" }
  con
  after 1000
}
if {$magic == 0x4641494C} { error "the program failed, see the console" }

set n [mrd -value [expr {$mbox + 8}]]
set st [mrd -value [expr {$mbox + 12}]]
set flags {}
foreach k {0 1 2 3 4} name {mold_gap_seen book_tainted cmd_overrun snap_overflow tx_overflow} {
  lappend flags "$name=[expr {($st >> $k) & 1}]"
}
puts "status: [join $flags]"
puts "reading $n bytes back over JTAG"
mrd -bin -file $out 0x14000000 [expr {($n + 3) / 4}]
set f [open $out r+]
chan truncate $f $n
close $f
puts "wrote $out"
disconnect
