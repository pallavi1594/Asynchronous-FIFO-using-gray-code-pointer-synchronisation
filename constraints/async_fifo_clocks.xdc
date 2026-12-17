#------------------------------------------------------------------------------
# async_fifo_clocks.xdc  -- ALWAYS include this file
# Target : xc7s50csga324-1
# Set the periods to the real board clocks. For a meaningful CDC test, wclk
# and rclk must come from independent sources.
# Do NOT add set_clock_groups / blanket set_false_path between wclk and rclk.
#------------------------------------------------------------------------------
create_clock -name wclk -period 10.000 [get_ports wclk]
create_clock -name rclk -period 20.000 [get_ports rclk]

# Synchronizer flops (pointer, handshake and reset synchronizers):
# keep each chain packed together, no optimisation
set_property ASYNC_REG TRUE \
    [get_cells -hier -regexp {.*u_(sync_(w2r|r2w)|sync_req|sync_ack|wrst_sync|rrst_sync)/sync_reg_reg.*}]

# Memory read path: LUTRAM written on wclk, read asynchronously into rclk
# logic. Matches nothing while rdata goes straight to output ports.
set_max_delay -datapath_only [get_property PERIOD [get_clocks rclk]] \
    -from [get_cells -hier -filter {NAME =~ *u_fifomem/mem_reg* && IS_PRIMITIVE}] \
    -to   [get_clocks rclk]
