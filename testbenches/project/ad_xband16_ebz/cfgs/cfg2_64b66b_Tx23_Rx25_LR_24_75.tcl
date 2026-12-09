global ad_project_params

set ad_project_params(RX_KS_PER_CHANNEL) 8
set ad_project_params(TX_KS_PER_CHANNEL) 8
set ad_project_params(RD_DATA_REGISTERED) 1
set ad_project_params(RD_FIFO_ADDRESS_WIDTH) 3
set ad_project_params(WR_DATA_REGISTERED) 1

set ad_project_params(JESD_MODE)  64B66B
set ad_project_params(RX_LANE_RATE)  24.75
set ad_project_params(TX_LANE_RATE)  24.75
set ad_project_params(RX_PLL_SEL)  1
set ad_project_params(TX_PLL_SEL)  1
set ad_project_params(REF_CLK_RATE)  250

set ad_project_params(RX_JESD_M)  4
set ad_project_params(RX_JESD_L)  4
set ad_project_params(RX_JESD_F)  3
set ad_project_params(RX_JESD_S)  2
set ad_project_params(RX_JESD_NP)  12
set ad_project_params(RX_JESD_K)  256
set ad_project_params(RX_NUM_LINKS)  4

set ad_project_params(TX_JESD_M)  4
set ad_project_params(TX_JESD_L)  4
set ad_project_params(TX_JESD_F)  3
set ad_project_params(TX_JESD_S)  2
set ad_project_params(TX_JESD_NP)  12
set ad_project_params(TX_JESD_K)  256
set ad_project_params(TX_NUM_LINKS)  4

set ad_project_params(JESD_DAC_INPUT_PIPE) 1
set ad_project_params(JESD_ADC_INPUT_PIPE) 3
set ad_project_params(JESD_DAC_OUTPUT_PIPE) 1

set ad_project_params(JESD_DAC_TPL_PNGEN) 0
set ad_project_params(JESD_ADC_TPL_PNMON) 0
set ad_project_params(JESD_ADC_TPL_PIPE) 1

set ad_project_params(DAC_TPL_XBAR_ENABLE)  0

set ad_project_params(HSCI_BYPASS) 1

set ad_project_params(FPGA_BOARD) "vcu118"
