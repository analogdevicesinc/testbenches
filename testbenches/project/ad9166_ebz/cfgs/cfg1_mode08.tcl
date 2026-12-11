global ad_project_params

# AD9166 JESD204B mode 08 (projects/ad9166_ebz/common/config.tcl)
# M=2 (complex I/Q), L=8, S=2, F=1, NP=16, single link

set ad_project_params(JESD_MODE) 8B10B

# Same as the hardware: 12.5 Gbps, 312.5 MHz reference (lane rate/40)
set ad_project_params(LANE_RATE)    12.5  ;# Gbps
set ad_project_params(REF_CLK_RATE) 312.5 ;# MHz

set ad_project_params(NUM_LINKS) 1
set ad_project_params(JESD_M)    2
set ad_project_params(JESD_L)    8
set ad_project_params(JESD_S)    2
set ad_project_params(JESD_NP)   16
set ad_project_params(JESD_F)    1
set ad_project_params(JESD_K)    32

set ad_project_params(FPGA_BOARD) "zcu102"
