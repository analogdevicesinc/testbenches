// ***************************************************************************
// ***************************************************************************
// Copyright (C) 2026 Analog Devices, Inc. All rights reserved.
//
// In this HDL repository, there are many different and unique modules, consisting
// of various HDL (Verilog or VHDL) components. The individual modules are
// developed independently, and may be accompanied by separate and unique license
// terms.
//
// The user should read each of these license terms, and understand the
// freedoms and responsibilities that he or she has by using this source/core.
//
// This core is distributed in the hope that it will be useful, but WITHOUT ANY
// WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR
// A PARTICULAR PURPOSE.
//
// Redistribution and use of source or resulting binaries, with or without modification
// of this file, are permitted under one of the following two license terms:
//
//   1. The GNU General Public License version 2 as published by the
//      Free Software Foundation, which can be found in the top level directory
//      of this repository (LICENSE_GPL2), and also online at:
//      <https://www.gnu.org/licenses/old-licenses/gpl-2.0.html>
//
// OR
//
//   2. An ADI specific BSD license, which can be found in the top level directory
//      of this repository (LICENSE_ADIBSD), and also on-line at:
//      https://github.com/analogdevicesinc/hdl/blob/main/LICENSE_ADIBSD
//      This will allow to generate bit files and not release the source code,
//      as long as it attaches to an ADI device.
//
// ***************************************************************************
// ***************************************************************************

`include "utils.svh"

module system_tb();

  timeunit 1ns;
  timeprecision 1ps;

  // ref_clk and SYSREF are generated here, not with clk_vip: clk_vip only
  // makes integer ns periods (312.5 MHz needs 3.2 ns).
  // SYSREF = ref_clk / (F*K/4): aligned to the LMFC, like the HMC7044 on the
  // board, which derives both clocks from the same VCO.
  localparam real REF_CLK_HALF_NS = 1000.0 / `REF_CLK_RATE / 2.0; // 1.6 ns @ 312.5 MHz
  localparam int  SYSREF_DIV      = `JESD_F * `JESD_K / 4;        // 8

  reg ref_clk = 1'b0;
  reg sysref  = 1'b0;
  int sysref_cnt = 0;

  always #(REF_CLK_HALF_NS) ref_clk = ~ref_clk;

  always @(posedge ref_clk) begin
    if (sysref_cnt == SYSREF_DIV/2 - 1) begin
      sysref_cnt <= 0;
      sysref     <= ~sysref;
    end else begin
      sysref_cnt <= sysref_cnt + 1;
    end
  end

  wire        sync;
  wire [7:0]  tx_data_p;
  wire [7:0]  tx_data_n;
  wire [7:0]  rx_data_p;
  wire [7:0]  rx_data_n;

  // EVAL-AD9166 PCB (schematic 02-049306-01-h, sheet 9):
  //   FPGA lanes 0-3 -> SERDIN0-3 P/N straight
  //   FPGA lanes 4-7 -> SERDIN4-7 P/N swapped (TXP -> SERDINx_N)
  // The DUT re-inverts lanes 4-7 with TX_LANE_INVERT = 0xF0.
  assign rx_data_p[3:0] = tx_data_p[3:0];
  assign rx_data_n[3:0] = tx_data_n[3:0];
  assign rx_data_p[7:4] = tx_data_n[7:4];
  assign rx_data_n[7:4] = tx_data_p[7:4];

  `TEST_PROGRAM test();

  test_harness `TH (
    // DUT - AD9166-FMC-EBZ TX path
    .tx_ref_clk_0   (ref_clk),         //-dir I
    .tx_ref_clk_4   (ref_clk),         //-dir I
    .tx_sysref_0    (sysref),          //-dir I
    .tx_sync_0      (sync),            //-dir I
    .tx_data_0_n    (tx_data_n[0]),    //-dir O
    .tx_data_0_p    (tx_data_p[0]),    //-dir O
    .tx_data_1_n    (tx_data_n[1]),    //-dir O
    .tx_data_1_p    (tx_data_p[1]),    //-dir O
    .tx_data_2_n    (tx_data_n[2]),    //-dir O
    .tx_data_2_p    (tx_data_p[2]),    //-dir O
    .tx_data_3_n    (tx_data_n[3]),    //-dir O
    .tx_data_3_p    (tx_data_p[3]),    //-dir O
    .tx_data_4_n    (tx_data_n[4]),    //-dir O
    .tx_data_4_p    (tx_data_p[4]),    //-dir O
    .tx_data_5_n    (tx_data_n[5]),    //-dir O
    .tx_data_5_p    (tx_data_p[5]),    //-dir O
    .tx_data_6_n    (tx_data_n[6]),    //-dir O
    .tx_data_6_p    (tx_data_p[6]),    //-dir O
    .tx_data_7_n    (tx_data_n[7]),    //-dir O
    .tx_data_7_p    (tx_data_p[7]),    //-dir O

    // DUT - FMC SPI (not exercised, inputs tied off)
    .spi_fmc_csn_i  (4'hf),            //-dir I
    .spi_fmc_csn_o  (),                //-dir O
    .spi_fmc_clk_i  (1'b0),            //-dir I
    .spi_fmc_clk_o  (),                //-dir O
    .spi_fmc_sdo_i  (1'b0),            //-dir I
    .spi_fmc_sdo_o  (),                //-dir O
    .spi_fmc_sdi_i  (1'b0),            //-dir I

    // AD9166 model - JESD204B RX
    .rx_ref_clk_0   (ref_clk),         //-dir I
    .rx_sysref_1_0  (sysref),          //-dir I
    .rx_sync_1_0    (sync),            //-dir O
    .rx_data_1_0_n  (rx_data_n[0]),    //-dir I
    .rx_data_1_0_p  (rx_data_p[0]),    //-dir I
    .rx_data_1_1_n  (rx_data_n[1]),    //-dir I
    .rx_data_1_1_p  (rx_data_p[1]),    //-dir I
    .rx_data_1_2_n  (rx_data_n[2]),    //-dir I
    .rx_data_1_2_p  (rx_data_p[2]),    //-dir I
    .rx_data_1_3_n  (rx_data_n[3]),    //-dir I
    .rx_data_1_3_p  (rx_data_p[3]),    //-dir I
    .rx_data_1_4_n  (rx_data_n[4]),    //-dir I
    .rx_data_1_4_p  (rx_data_p[4]),    //-dir I
    .rx_data_1_5_n  (rx_data_n[5]),    //-dir I
    .rx_data_1_5_p  (rx_data_p[5]),    //-dir I
    .rx_data_1_6_n  (rx_data_n[6]),    //-dir I
    .rx_data_1_6_p  (rx_data_p[6]),    //-dir I
    .rx_data_1_7_n  (rx_data_n[7]),    //-dir I
    .rx_data_1_7_p  (rx_data_p[7])     //-dir I
  );

endmodule
