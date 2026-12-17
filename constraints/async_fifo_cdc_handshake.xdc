#------------------------------------------------------------------------------
# async_fifo_cdc_handshake.xdc
# Include ONLY when the handshake style is elaborated:
#   DEPTH not a power of 2, or DEPTH = 2, or FORCE_HANDSHAKE = 1
#
# The pointer bus is held stable while it is captured, so it needs a latency
# bound only (no bus skew). The req/ack toggles are single-bit crossings.
# Each bound = destination period: data settles within one destination cycle,
# while capture happens >= SYNC_STAGES destination cycles after launch.
#------------------------------------------------------------------------------
set wclk_period [get_property PERIOD [get_clocks wclk]]
set rclk_period [get_property PERIOD [get_clocks rclk]]

# Write pointer: wclk -> rclk
set_max_delay -datapath_only $rclk_period \
    -from [get_cells -hier -regexp {.*u_hs_w2r/hold_reg\[\d+\]$}] \
    -to   [get_cells -hier -regexp {.*u_hs_w2r/dst_ptr_reg\[\d+\]$}]
set_max_delay -datapath_only $rclk_period \
    -from [get_cells -hier -regexp {.*u_hs_w2r/req_reg$}] \
    -to   [get_cells -hier -regexp {.*u_hs_w2r/u_sync_req/sync_reg_reg\[0\]$}]
set_max_delay -datapath_only $wclk_period \
    -from [get_cells -hier -regexp {.*u_hs_w2r/ack_reg$}] \
    -to   [get_cells -hier -regexp {.*u_hs_w2r/u_sync_ack/sync_reg_reg\[0\]$}]

# Read pointer: rclk -> wclk
set_max_delay -datapath_only $wclk_period \
    -from [get_cells -hier -regexp {.*u_hs_r2w/hold_reg\[\d+\]$}] \
    -to   [get_cells -hier -regexp {.*u_hs_r2w/dst_ptr_reg\[\d+\]$}]
set_max_delay -datapath_only $wclk_period \
    -from [get_cells -hier -regexp {.*u_hs_r2w/req_reg$}] \
    -to   [get_cells -hier -regexp {.*u_hs_r2w/u_sync_req/sync_reg_reg\[0\]$}]
set_max_delay -datapath_only $rclk_period \
    -from [get_cells -hier -regexp {.*u_hs_r2w/ack_reg$}] \
    -to   [get_cells -hier -regexp {.*u_hs_r2w/u_sync_ack/sync_reg_reg\[0\]$}]
