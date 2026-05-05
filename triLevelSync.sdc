# triLevelSync.sdc

# Create a 27 MHz clock on the input pin 'clk_27MHz'
create_clock -name {clk_27MHz} -period 37.037 [get_ports {clk_27MHz}]

# If your design has other derived clocks or needs more constraints, add them here.
