#------------------------------------------------------------------------------
# async_fifo_cdc_gray.xdc
# Include ONLY when the Gray style is elaborated:
#   DEPTH is a power of 2, DEPTH >= 4, FORCE_HANDSHAKE = 0
# Gray buses need a latency bound AND a bus-skew bound.
#------------------------------------------------------------------------------
set wclk_period [get_property PERIOD [get_clocks wclk]]
set rclk_period [get_property PERIOD [get_clocks rclk]]
set min_period  [expr {min($wclk_period, $rclk_period)}]

# Write pointer: wclk -> rclk
set w2r_dst [get_cells -hier -regexp {.*u_sync_w2r/sync_reg_reg\[0\]\[\d+\]$}]
set w2r_src [all_fanin -flat -startpoints_only -only_cells \
                [get_pins -of_objects $w2r_dst -filter {REF_PIN_NAME == D}]]
set_max_delay -datapath_only $wclk_period -from $w2r_src -to $w2r_dst
set_bus_skew  -from $w2r_src -to $w2r_dst $min_period

# Read pointer: rclk -> wclk
set r2w_dst [get_cells -hier -regexp {.*u_sync_r2w/sync_reg_reg\[0\]\[\d+\]$}]
set r2w_src [all_fanin -flat -startpoints_only -only_cells \
                [get_pins -of_objects $r2w_dst -filter {REF_PIN_NAME == D}]]
set_max_delay -datapath_only $rclk_period -from $r2w_src -to $r2w_dst
set_bus_skew  -from $r2w_src -to $r2w_dst $min_period
