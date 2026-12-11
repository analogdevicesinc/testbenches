# ***************************************************************************
# ***************************************************************************
# Copyright (C) 2026 Analog Devices, Inc. All rights reserved.
#
# In this HDL repository, there are many different and unique modules, consisting
# of various HDL (Verilog or VHDL) components. The individual modules are
# developed independently, and may be accompanied by separate and unique license
# terms.
#
# The user should read each of these license terms, and understand the
# freedoms and responsibilities that he or she has by using this source/core.
#
# This core is distributed in the hope that it will be useful, but WITHOUT ANY
# WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR
# A PARTICULAR PURPOSE.
#
# Redistribution and use of source or resulting binaries, with or without modification
# of this file, are permitted under one of the following two license terms:
#
#   1. The GNU General Public License version 2 as published by the
#      Free Software Foundation, which can be found in the top level directory
#      of this repository (LICENSE_GPL2), and also online at:
#      <https://www.gnu.org/licenses/old-licenses/gpl-2.0.html>
#
# OR
#
#   2. An ADI specific BSD license, which can be found in the top level directory
#      of this repository (LICENSE_ADIBSD), and also on-line at:
#      https://github.com/analogdevicesinc/hdl/blob/main/LICENSE_ADIBSD
#      This will allow to generate bit files and not release the source code,
#      as long as it attaches to an ADI device.
#
# ***************************************************************************
# ***************************************************************************


global ad_project_params

#
# Testbench for the AD9166-FMC-EBZ HDL project
#
#  DUT : projects/ad9166_ebz/common/ad9166_ebz_bd.tcl (TX only)
#        TX DMA -> data offload -> upack -> TPL -> JESD204B TX -> GTH TX
#  TB  : AD9166 model = JESD204B RX chain
#        GTH RX -> JESD204B RX -> TPL -> cpack -> RX DMA -> DDR
#

set NUM_OF_LANES      $ad_project_params(JESD_L)
set NUM_OF_CONVERTERS $ad_project_params(JESD_M)
set SAMPLES_PER_FRAME $ad_project_params(JESD_S)
set SAMPLE_WIDTH      $ad_project_params(JESD_NP)

# Same data offload settings as projects/ad9166_ebz/zcu102/system_bd.tcl
set dac_offload_type 0   ; ## BRAM
set dac_offload_size [expr $ad_project_params(NUM_LINKS)*$ad_project_params(JESD_L)*64*1024]

# ref_clk and SYSREF are generated in system_tb.sv (clk_vip only makes
# integer ns periods, 312.5 MHz needs 3.2 ns).

# GT CLK25_DIV = ceil(ref clk / 25 MHz)
set clk25_div  [expr int(ceil($ad_project_params(REF_CLK_RATE)/25.0))]

#
#  Block design under test
#
source $ad_hdl_dir/projects/ad9166_ebz/common/ad9166_ebz_bd.tcl

# Carrier specific settings, as in projects/ad9166_ebz/zcu102/system_bd.tcl
set zcu102_gth_qpll [list \
  QPLL_REFCLK_DIV 1 \
  QPLL_FBDIV      40 \
  QPLL_CFG0       0x331C \
  QPLL_CFG1       0xD038 \
  QPLL_CFG1_G3    0xD038 \
  QPLL_CFG2       0xFC1 \
  QPLL_CFG2_G3    0xFC1 \
  QPLL_CFG3       0x120 \
  QPLL_CFG4       0x4 \
  QPLL_CP         0xFF \
  QPLL_CP_G3      0xF \
  QPLL_LPF        0x37F \
]

foreach {param value} $zcu102_gth_qpll {
  ad_ip_parameter util_dac_jesd204_xcvr CONFIG.$param $value
}
ad_ip_parameter util_dac_jesd204_xcvr CONFIG.TX_OUT_DIV    1
ad_ip_parameter util_dac_jesd204_xcvr CONFIG.TXPI_CFG      0x0
ad_ip_parameter util_dac_jesd204_xcvr CONFIG.A_TXDIFFCTRL  0xC
ad_ip_parameter util_dac_jesd204_xcvr CONFIG.POR_CFG       0x0
ad_ip_parameter util_dac_jesd204_xcvr CONFIG.TX_CLK25_DIV  $clk25_div
ad_ip_parameter util_dac_jesd204_xcvr CONFIG.TX_PI_BIASSET 2
ad_ip_parameter util_dac_jesd204_xcvr CONFIG.PPF0_CFG      0x800
ad_ip_parameter util_dac_jesd204_xcvr CONFIG.PPF1_CFG      0x600

ad_ip_parameter dac_jesd204_link/tx CONFIG.SYSREF_IOB         false
ad_ip_parameter dac_dma             CONFIG.DMA_DATA_WIDTH_SRC 128

#
#  AD9166 model: JESD204B RX chain
#
set ADC_DATA_WIDTH [expr $NUM_OF_LANES * 32]
set SAMPLES_PER_CHANNEL [expr $ADC_DATA_WIDTH / $NUM_OF_CONVERTERS / $SAMPLE_WIDTH]

ad_ip_instance axi_adxcvr tb_rx_jesd204_xcvr [list \
  NUM_OF_LANES $NUM_OF_LANES \
  QPLL_ENABLE 1 \
  TX_OR_RX_N 0 \
]

adi_axi_jesd204_rx_create tb_rx_jesd204_link $NUM_OF_LANES
ad_ip_parameter tb_rx_jesd204_link/rx CONFIG.SYSREF_IOB false

adi_tpl_jesd204_rx_create tb_rx_jesd204_transport $NUM_OF_LANES \
                                                  $NUM_OF_CONVERTERS \
                                                  $SAMPLES_PER_FRAME \
                                                  $SAMPLE_WIDTH

ad_ip_instance util_cpack2 tb_rx_cpack [list \
  NUM_OF_CHANNELS $NUM_OF_CONVERTERS \
  SAMPLES_PER_CHANNEL $SAMPLES_PER_CHANNEL \
  SAMPLE_DATA_WIDTH $SAMPLE_WIDTH \
]

ad_ip_instance axi_dmac tb_rx_dma [list \
  DMA_TYPE_SRC 2 \
  DMA_TYPE_DEST 0 \
  CYCLIC 0 \
  SYNC_TRANSFER_START 1 \
  DMA_2D_TRANSFER 0 \
  MAX_BYTES_PER_BURST 4096 \
  AXI_SLICE_DEST 1 \
  AXI_SLICE_SRC 1 \
  DMA_DATA_WIDTH_DEST 128 \
  DMA_DATA_WIDTH_SRC $ADC_DATA_WIDTH \
]

ad_ip_instance util_adxcvr tb_util_rx_jesd204_xcvr [list \
  RX_NUM_OF_LANES $NUM_OF_LANES \
  TX_NUM_OF_LANES 0 \
  RX_OUT_DIV 1 \
  RX_CLK25_DIV $clk25_div \
]
foreach {param value} $zcu102_gth_qpll {
  ad_ip_parameter tb_util_rx_jesd204_xcvr CONFIG.$param $value
}

ad_connect $sys_cpu_resetn tb_util_rx_jesd204_xcvr/up_rstn
ad_connect $sys_cpu_clk    tb_util_rx_jesd204_xcvr/up_clk

create_bd_port -dir I rx_ref_clk_0
for {set i 0} {$i < $NUM_OF_LANES} {incr i} {
  if {$i % 4 == 0} {
    ad_xcvrpll rx_ref_clk_0 tb_util_rx_jesd204_xcvr/qpll_ref_clk_${i}
  }
  ad_xcvrpll rx_ref_clk_0 tb_util_rx_jesd204_xcvr/cpll_ref_clk_${i}
}
ad_xcvrpll tb_rx_jesd204_xcvr/up_pll_rst tb_util_rx_jesd204_xcvr/up_qpll_rst_*
ad_xcvrpll tb_rx_jesd204_xcvr/up_pll_rst tb_util_rx_jesd204_xcvr/up_cpll_rst_*

ad_xcvrcon tb_util_rx_jesd204_xcvr tb_rx_jesd204_xcvr tb_rx_jesd204_link

set tb_rx_link_clk tb_util_rx_jesd204_xcvr/rx_out_clk_0

ad_connect $tb_rx_link_clk tb_rx_jesd204_transport/link_clk
ad_connect tb_rx_jesd204_link/rx_sof tb_rx_jesd204_transport/link_sof
ad_connect tb_rx_jesd204_link/rx_data_tdata tb_rx_jesd204_transport/link_data
ad_connect tb_rx_jesd204_link/rx_data_tvalid tb_rx_jesd204_transport/link_valid

ad_connect $tb_rx_link_clk tb_rx_cpack/clk
ad_connect tb_rx_jesd204_transport/adc_tpl_core/adc_rst tb_rx_cpack/reset
ad_connect tb_rx_jesd204_transport/adc_valid_0 tb_rx_cpack/fifo_wr_en
ad_connect tb_rx_jesd204_transport/adc_dovf tb_rx_cpack/fifo_wr_overflow
for {set i 0} {$i < $NUM_OF_CONVERTERS} {incr i} {
  ad_connect tb_rx_jesd204_transport/adc_enable_$i tb_rx_cpack/enable_$i
  ad_connect tb_rx_jesd204_transport/adc_data_$i tb_rx_cpack/fifo_wr_data_$i
}

ad_connect $tb_rx_link_clk tb_rx_dma/fifo_wr_clk
ad_connect tb_rx_dma/fifo_wr tb_rx_cpack/packed_fifo_wr
ad_connect tb_rx_dma/sync tb_rx_cpack/packed_sync
ad_connect $sys_cpu_resetn tb_rx_dma/m_dest_axi_aresetn

ad_cpu_interconnect 0x44B60000 tb_rx_jesd204_xcvr
ad_cpu_interconnect 0x44B90000 tb_rx_jesd204_link
ad_cpu_interconnect 0x44B10000 tb_rx_jesd204_transport
ad_cpu_interconnect 0x7C440000 tb_rx_dma

ad_mem_hp2_interconnect $sys_cpu_clk sys_ps7/S_AXI_HP2
ad_mem_hp2_interconnect $sys_cpu_clk tb_rx_dma/m_dest_axi

ad_cpu_interrupt ps-11 mb-14 tb_rx_jesd204_link/irq
ad_cpu_interrupt ps-13 mb-12 tb_rx_dma/irq

#
#  Base addresses (DUT addresses are the ones from the HDL project)
#
set TX_XCVR 0x44A60000
set_property offset $TX_XCVR [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_dac_jesd204_xcvr}]
adi_sim_add_define "TX_XCVR_BA=[format "%d" ${TX_XCVR}]"

set DAC_TPL 0x44A04000
set_property offset $DAC_TPL [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_dac_jesd204_transport}]
adi_sim_add_define "DAC_TPL_BA=[format "%d" ${DAC_TPL}]"

set AXI_JESD_TX 0x44A90000
set_property offset $AXI_JESD_TX [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_dac_jesd204_link}]
adi_sim_add_define "AXI_JESD_TX_BA=[format "%d" ${AXI_JESD_TX}]"

set TX_DMA 0x7C420000
set_property offset $TX_DMA [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_dac_dma}]
adi_sim_add_define "TX_DMA_BA=[format "%d" ${TX_DMA}]"

set TX_OFFLOAD 0x7C430000
set_property offset $TX_OFFLOAD [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_dac_data_offload}]
adi_sim_add_define "TX_OFFLOAD_BA=[format "%d" ${TX_OFFLOAD}]"

set SPI_FMC 0x45300000
set_property offset $SPI_FMC [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_axi_spi_fmc}]
adi_sim_add_define "SPI_FMC_BA=[format "%d" ${SPI_FMC}]"

set RX_XCVR 0x44B60000
set_property offset $RX_XCVR [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_tb_rx_jesd204_xcvr}]
adi_sim_add_define "RX_XCVR_BA=[format "%d" ${RX_XCVR}]"

set AXI_JESD_RX 0x44B90000
set_property offset $AXI_JESD_RX [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_tb_rx_jesd204_link}]
adi_sim_add_define "AXI_JESD_RX_BA=[format "%d" ${AXI_JESD_RX}]"

set ADC_TPL 0x44B10000
set_property offset $ADC_TPL [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_tb_rx_jesd204_transport}]
adi_sim_add_define "ADC_TPL_BA=[format "%d" ${ADC_TPL}]"

set RX_DMA 0x7C440000
set_property offset $RX_DMA [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_tb_rx_dma}]
adi_sim_add_define "RX_DMA_BA=[format "%d" ${RX_DMA}]"
