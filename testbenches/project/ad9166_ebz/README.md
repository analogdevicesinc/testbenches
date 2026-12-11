AD9166-FMC-EBZ testbench

The block design under test is `projects/ad9166_ebz/common/ad9166_ebz_bd.tcl`
from the HDL repository: TX DMA, data offload, util_upack2, JESD204B TX
transport and link layers, and util_adxcvr (GTH, `TX_LANE_INVERT = 0xF0`),
configured with the ZCU102 transceiver settings from
`projects/ad9166_ebz/zcu102/system_bd.tcl`.

The AD9166 is modelled by a testbench-only JESD204B RX chain (util_adxcvr,
axi_jesd204_rx, RX transport layer, util_cpack2, RX DMA). `system_tb.sv` swaps
P/N on lanes 4-7 as on the EVAL-AD9166 PCB, so the data only checks out if the
TX lane inversion is correct.

Lane rate: cfg1_mode08 runs at the hardware rate, 12.5 Gbps with a 312.5 MHz
reference. ref_clk and SYSREF (ref_clk / (F*K/4) = 39.0625 MHz) are generated
in system_tb.sv rather than with the Xilinx clock VIP, which only generates
integer ns periods.

Tests (tests/test_program.sv):

 * DDS: TX transport layer DDS, link brought up and checked on both ends
 * DMA: ramp from DDR, through the data offload (stored and replayed) and the
   JESD204B link, captured by the RX DMA and compared

The data offload bypass mode is not tested: the link needs 8 x 12.5 Gbps x 8/10
= 80 Gbps, more than the TX DMA can stream (128 bit at
the DMA clock), so the bypass FIFO underflows by design.

Usage :

Run all tests in batch mode:

	make


Run all tests in GUI mode:

	make MODE=gui


Run specific test on a specific configuration in gui mode:

	make CFG=<name of cfg> TST=<name of test> MODE=gui


Run all test from a configuration:

	make <name of cfg>


Where:

 * <name of cfg> is a file from the cfgs directory without the tcl extension of format cfg\*
 * <name of test> is a file from the tests directory without the tcl extension
