###############################################################################
## Copyright (C) 2018-2026 Analog Devices, Inc. All rights reserved.
## Short identifier: ADIBSD
##
## Redistribution and use in source and binary forms, with or without modification,
## are permitted provided that the following conditions are met:
##     - Redistributions of source code must retain the above copyright
##       notice, this list of conditions and the following disclaimer.
##     - Redistributions in binary form must reproduce the above copyright
##       notice, this list of conditions and the following disclaimer in
##       the documentation and/or other materials provided with the
##       distribution.
##     - Neither the name of Analog Devices, Inc. nor the names of its
##       contributors may be used to endorse or promote products derived
##       from this software without specific prior written permission.
##     - The use of this software may or may not infringe the patent rights
##       of one or more patent holders. This license does not release you
##       from the requirement that you obtain separate licenses from these
##       patent holders to use this software.
##     - Use of the software either in source or binary form, must be run
##       on or directly connected to an Analog Devices Inc. component.
##
## THIS SOFTWARE IS PROVIDED BY ANALOG DEVICES "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES,
## INCLUDING, BUT NOT LIMITED TO, NON-INFRINGEMENT, MERCHANTABILITY AND FITNESS FOR A
## PARTICULAR PURPOSE ARE DISCLAIMED.
##
## IN NO EVENT SHALL ANALOG DEVICES BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
## EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, INTELLECTUAL PROPERTY
## RIGHTS, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR
## BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT,
## STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF
## THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
###############################################################################

global ad_project_params

source $ad_hdl_dir/library/jesd204/scripts/jesd204.tcl

set JESD_F $ad_project_params(JESD_F)
# For F=3,6,12 use dual clock
if {$JESD_F % 3 == 0} {
  set LL_OUT_BYTES [expr max($JESD_F,12)]
} else {
  set LL_OUT_BYTES 8
}

set DMA_SAMPLE_WIDTH $ad_project_params(JESD_NP)
if {$DMA_SAMPLE_WIDTH == 12} {
  set DMA_SAMPLE_WIDTH 16
}

set ENCODER_SEL 2; # 1 - 8B10B ; 2 - 64B66B
set NUM_OF_LINKS 1

adi_sim_add_define LL_OUT_BYTES=$LL_OUT_BYTES
set NUM_OF_CONVERTERS $ad_project_params(JESD_M)
set NUM_OF_LANES $ad_project_params(JESD_L)
set SAMPLES_PER_FRAME $ad_project_params(JESD_S)
set SAMPLE_WIDTH $ad_project_params(JESD_NP)
set JESD_DAC_INPUT_PIPE $ad_project_params(JESD_DAC_INPUT_PIPE)
set JESD_ADC_INPUT_PIPE $ad_project_params(JESD_ADC_INPUT_PIPE)
set JESD_DAC_OUTPUT_PIPE $ad_project_params(JESD_DAC_OUTPUT_PIPE)
set JESD_DAC_TPL_PNGEN $ad_project_params(JESD_DAC_TPL_PNGEN)
set JESD_ADC_TPL_PNMON $ad_project_params(JESD_ADC_TPL_PNMON)
set JESD_ADC_TPL_PIPE $ad_project_params(JESD_ADC_TPL_PIPE)

set DAC_DATA_WIDTH [expr $NUM_OF_LANES * $LL_OUT_BYTES * 8]
set SAMPLES_PER_CHANNEL [expr $DAC_DATA_WIDTH / $NUM_OF_CONVERTERS / $SAMPLE_WIDTH]

set MAX_CONVERTERS 16
set MAX_LANES 8

# DRP clk for 204C phy
ad_ip_instance clk_vip drp_clk_vip [ list \
  INTERFACE_MODE {MASTER} \
  FREQ_HZ 50000000 \
]
adi_sim_add_define "DRP_CLK=drp_clk_vip"
create_bd_port -dir O drp_clk_out
ad_connect  drp_clk_vip/clk_out drp_clk_out

# Ref clk
ad_ip_instance clk_vip ref_clk_vip [ list \
  INTERFACE_MODE {MASTER} \
  FREQ_HZ 250000000 \
]
adi_sim_add_define "REF_CLK=ref_clk_vip"
create_bd_port -dir O ref_clk_out
ad_connect ref_clk_out ref_clk_vip/clk_out

# Device clk
ad_ip_instance clk_vip device_clk_vip [ list \
  INTERFACE_MODE {MASTER} \
  FREQ_HZ 250000000 \
]
adi_sim_add_define "DEVICE_CLK=device_clk_vip"
create_bd_port -dir O device_clk_out
ad_connect device_clk_out device_clk_vip/clk_out

# SYSREF clk
ad_ip_instance clk_vip sysref_clk_vip [ list \
  INTERFACE_MODE {MASTER} \
  FREQ_HZ 5000000 \
]
adi_sim_add_define "SYSREF_CLK=sysref_clk_vip"
create_bd_port -dir O sysref_clk_out
ad_connect sysref_clk_out sysref_clk_vip/clk_out

#
#  Block design under test
#

create_bd_port -dir I -type clk ref_clk
create_bd_port -dir I -type clk drp_clk
create_bd_port -dir I -type clk device_clk
create_bd_port -dir I -type clk sysref

set_property CONFIG.FREQ_HZ 250000000 [get_bd_ports device_clk]

# TX JESD204 PHY layer peripheral

for {set i 0} {$i < $MAX_LANES} {incr i} {
create_bd_port -dir I rx_data_${i}_n
create_bd_port -dir I rx_data_${i}_p
create_bd_port -dir O tx_data_${i}_n
create_bd_port -dir O tx_data_${i}_p
}

# reset generator
ad_ip_instance proc_sys_reset device_clk_rstgen
ad_connect  device_clk device_clk_rstgen/slowest_sync_clk
ad_connect  $sys_cpu_resetn device_clk_rstgen/ext_reset_in

# Common PHYs
# Use two instances since they are located on different SLRS
set lane_rate $ad_project_params(LANE_RATE)
set ref_clk_rate $ad_project_params(REF_CLK_RATE)

# RX & TX JESD204 PHY layer peripheral
ad_ip_instance jesd204_phy jesd204_phy [list \
  C_LANES $MAX_LANES \
  GT_Line_Rate $lane_rate \
  GT_REFCLK_FREQ $ref_clk_rate \
  DRPCLK_FREQ {50} \
  C_PLL_SELECTION $ad_project_params(PLL_SEL) \
  RX_GT_Line_Rate $lane_rate \
  RX_GT_REFCLK_FREQ $ref_clk_rate \
  RX_PLL_SELECTION $ad_project_params(PLL_SEL) \
  GT_Location {X0Y8} \
  Tx_JesdVersion {1} \
  Rx_JesdVersion {1} \
  Tx_use_64b {1} \
  Rx_use_64b {1} \
  Min_Line_Rate $lane_rate \
  Max_Line_Rate $lane_rate \
  Axi_Lite {true} \
]

# TX JESD204 link layer peripheral
adi_axi_jesd204_tx_create dac_jesd204_link $NUM_OF_LANES $NUM_OF_LINKS $ENCODER_SEL
ad_ip_parameter dac_jesd204_link/tx CONFIG.TPL_DATA_PATH_WIDTH $LL_OUT_BYTES
ad_ip_parameter dac_jesd204_link/tx CONFIG.NUM_INPUT_PIPELINE $JESD_DAC_INPUT_PIPE
ad_ip_parameter dac_jesd204_link/tx CONFIG.NUM_OUTPUT_PIPELINE $JESD_DAC_OUTPUT_PIPE

# TX JESD204 transport layer peripheral
adi_tpl_jesd204_tx_create dac_jesd204_transport $NUM_OF_LANES \
                                                $NUM_OF_CONVERTERS \
                                                $SAMPLES_PER_FRAME \
                                                $SAMPLE_WIDTH \
                                                $LL_OUT_BYTES \
                                                $DMA_SAMPLE_WIDTH

ad_ip_parameter dac_jesd204_transport/dac_tpl_core CONFIG.PNGEN_ENABLE $JESD_DAC_TPL_PNGEN

# RX JESD204 link layer peripheral
adi_axi_jesd204_rx_create adc_jesd204_link $NUM_OF_LANES $NUM_OF_LINKS $ENCODER_SEL
ad_ip_parameter adc_jesd204_link/rx CONFIG.TPL_DATA_PATH_WIDTH $LL_OUT_BYTES
ad_ip_parameter adc_jesd204_link/rx CONFIG.NUM_INPUT_PIPELINE $JESD_ADC_INPUT_PIPE

# RX JESD204 transport layer peripheral
adi_tpl_jesd204_rx_create adc_jesd204_transport $NUM_OF_LANES \
                                                $NUM_OF_CONVERTERS \
                                                $SAMPLES_PER_FRAME \
                                                $SAMPLE_WIDTH \
                                                $LL_OUT_BYTES \
                                                $DMA_SAMPLE_WIDTH

ad_ip_parameter adc_jesd204_transport/adc_tpl_core CONFIG.PNMON_ENABLE $JESD_ADC_TPL_PNMON
ad_ip_parameter adc_jesd204_transport/adc_tpl_core CONFIG.NUM_PIPELINE_STAGES $JESD_ADC_TPL_PIPE

# loopback serial lanes to PHY

ad_connect  jesd204_phy/txn_out  jesd204_phy/rxn_in
ad_connect  jesd204_phy/txp_out  jesd204_phy/rxp_in

# Tx connect PHY to Link Layer
for {set j 0}  {$j < $NUM_OF_LANES} {incr j} {
  ad_connect  dac_jesd204_link/tx_phy$j  jesd204_phy/gt${j}_tx
  ad_connect  adc_jesd204_link/rx_phy$j  jesd204_phy/gt${j}_rx
}

ad_connect  sysref  dac_jesd204_link/sysref
ad_connect  sysref  adc_jesd204_link/sysref

# connect link layer to transport layer
ad_connect  dac_jesd204_link/tx_data dac_jesd204_transport/link

ad_connect  adc_jesd204_link/rx_sof adc_jesd204_transport/link_sof
ad_connect  adc_jesd204_link/rx_data_tdata adc_jesd204_transport/link_data
ad_connect  adc_jesd204_link/rx_data_tvalid adc_jesd204_transport/link_valid

# reference clocks & resets

ad_connect  ref_clk jesd204_phy/cpll_refclk
ad_connect  ref_clk jesd204_phy/qpll0_refclk
ad_connect  ref_clk jesd204_phy/qpll1_refclk

ad_connect  drp_clk jesd204_phy/drpclk

ad_connect  jesd204_phy/rxoutclk jesd204_phy/rx_core_clk
ad_connect  jesd204_phy/txoutclk jesd204_phy/tx_core_clk

ad_connect  jesd204_phy/txoutclk dac_jesd204_link/link_clk
ad_connect  jesd204_phy/rxoutclk adc_jesd204_link/link_clk

ad_connect  device_clk dac_jesd204_link/device_clk
ad_connect  device_clk adc_jesd204_link/device_clk

ad_connect  device_clk dac_jesd204_transport/link_clk
ad_connect  device_clk adc_jesd204_transport/link_clk

# resets
ad_connect  device_clk_rstgen/peripheral_reset jesd204_phy/tx_sys_reset
ad_connect  device_clk_rstgen/peripheral_reset jesd204_phy/rx_sys_reset

ad_connect  dac_jesd204_link/tx_axi/device_reset jesd204_phy/tx_reset_gt
ad_connect  adc_jesd204_link/rx_axi/device_reset jesd204_phy/rx_reset_gt

ad_cpu_interconnect 0x44a60000 jesd204_phy
ad_cpu_interconnect 0x44a90000 adc_jesd204_link
ad_cpu_interconnect 0x44b90000 dac_jesd204_link
ad_cpu_interconnect 0x44a10000 adc_jesd204_transport
ad_cpu_interconnect 0x44b10000 dac_jesd204_transport

for {set i 0} {$i < $NUM_OF_CONVERTERS} {incr i} {
  create_bd_port -dir I -from [expr $SAMPLES_PER_CHANNEL*$DMA_SAMPLE_WIDTH-1] -to 0 dac_data_$i
  ad_connect dac_data_$i dac_jesd204_transport/dac_data_$i
}

# Create dummy input channels
for {set i $NUM_OF_CONVERTERS} {$i < $MAX_CONVERTERS} {incr i} {
  create_bd_port -dir I -from [expr $SAMPLES_PER_CHANNEL*$DMA_SAMPLE_WIDTH-1] -to 0 dac_data_$i
}

make_bd_pins_external  [get_bd_pins /dac_jesd204_transport/dac_dunf]
make_bd_pins_external  [get_bd_pins /adc_jesd204_transport/adc_dovf]

set JESD_PHY 0x44A60000
set_property offset $JESD_PHY [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_jesd204_phy}]
adi_sim_add_define "JESD_PHY_BA=[format "%d" ${JESD_PHY}]"

set AXI_JESD_RX 0x44A90000
set_property offset $AXI_JESD_RX [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_adc_jesd204_link}]
adi_sim_add_define "AXI_JESD_RX_BA=[format "%d" ${AXI_JESD_RX}]"

set AXI_JESD_TX 0x44B90000
set_property offset $AXI_JESD_TX [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_dac_jesd204_link}]
adi_sim_add_define "AXI_JESD_TX_BA=[format "%d" ${AXI_JESD_TX}]"

set ADC_TPL 0x44A10000
set_property offset $ADC_TPL [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_adc_jesd204_transport}]
adi_sim_add_define "ADC_TPL_BA=[format "%d" ${ADC_TPL}]"

set DAC_TPL 0x44B10000
set_property offset $DAC_TPL [get_bd_addr_segs {mng_axi_vip/Master_AXI/SEG_data_dac_jesd204_transport}]
adi_sim_add_define "DAC_TPL_BA=[format "%d" ${DAC_TPL}]"