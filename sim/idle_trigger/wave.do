onerror {resume}
quietly WaveActivateNextPane {} 0
add wave -noupdate -label clk    -radix binary /testbench/clk
add wave -noupdate -label resetn -radix binary /testbench/resetn
add wave -noupdate -divider {UART line (HELLO + gap)}
add wave -noupdate -label {letter on line} -radix ascii /testbench/on_line
add wave -noupdate -label line   -radix binary /testbench/line
add wave -noupdate -divider {PLAIN: any falling edge}
add wave -noupdate -label {re-arm}    -radix binary /testbench/plain_start
add wave -noupdate -label armed       -radix binary /testbench/PLAIN/armed
add wave -noupdate -label trig        -radix binary /testbench/plain_trig
add wave -noupdate -label recording   -radix binary /testbench/plain_rec
add wave -noupdate -label full        -radix binary /testbench/plain_full
add wave -noupdate -divider {IDLE: falling edge after IDLE_MIN idle}
add wave -noupdate -label {re-arm}    -radix binary   /testbench/idle_start
add wave -noupdate -label high_cnt    -radix unsigned /testbench/IDLE/high_cnt
add wave -noupdate -label idle_ok     -radix binary   /testbench/IDLE/idle_ok
add wave -noupdate -label armed       -radix binary   /testbench/IDLE/armed
add wave -noupdate -label trig        -radix binary   /testbench/idle_trig
add wave -noupdate -label recording   -radix binary   /testbench/idle_rec
add wave -noupdate -label full        -radix binary   /testbench/idle_full
TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 180
configure wave -valuecolwidth 60
configure wave -timelineunits us
update
