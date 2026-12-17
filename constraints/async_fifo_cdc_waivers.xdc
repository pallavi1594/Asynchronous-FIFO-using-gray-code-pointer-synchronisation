#------------------------------------------------------------------------------
# async_fifo_cdc_waivers.xdc
# Gray style only (use together with async_fifo_cdc_gray.xdc).
# Implementation only: set USED_IN_SYNTHESIS false on this file.
#
# CDC-6 "Multi-bit synchronized with ASYNC_REG" is expected for the FIFO
# pointers: they are Gray coded (one bit changes per clock), and
# set_bus_skew in async_fifo_cdc_gray.xdc bounds the bit-to-bit skew.
#------------------------------------------------------------------------------
create_waiver -type CDC -id {CDC-6} \
  -from [get_pins -hier -regexp {.*u_(wptr_full|rptr_empty)/(w|r)ptr_gray_reg\[\d+\]/C}] \
  -to   [get_pins -hier -regexp {.*u_sync_(w2r|r2w)/sync_reg_reg\[0\]\[\d+\]/D}] \
  -description "Gray-coded FIFO pointer; skew bounded by set_bus_skew" -user kolli
