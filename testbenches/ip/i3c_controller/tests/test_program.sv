// ***************************************************************************
// ***************************************************************************
// Copyright (C) 2024-2026 Analog Devices, Inc. All rights reserved.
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
//
//

`include "utils.svh"
`include "i3c_controller_regmap.vh"
`include "i3c_controller_word.vh"

import axi_vip_pkg::*;
import axi4stream_vip_pkg::*;
import logger_pkg::*;
import watchdog_pkg::*;
import test_harness_env_pkg::*;
import adi_axi_agent_pkg::*;
import i3c_controller_api_pkg::*;
import adi_datatypes_pkg::*;

import `PKGIFY(test_harness, mng_axi_vip)::*;
import `PKGIFY(test_harness, ddr_axi_vip)::*;

//---------------------------------------------------------------------------
// Wait statement with timeout
//---------------------------------------------------------------------------
`define WAIT(CONDITION, TIMEOUT) \
  begin \
    automatic watchdog wait_watchdog = new("Wait", TIMEOUT, "Wait statement expired."); \
    wait_watchdog.start(); \
    wait (CONDITION); \
    wait_watchdog.stop(); \
  end

//---------------------------------------------------------------------------
// Aliases
//---------------------------------------------------------------------------
`define DUT_I3C_CORE $root.system_tb.test_harness.i3c.core.inst
`define DUT_I3C_HOST $root.system_tb.test_harness.i3c.host_interface.inst
`define DUT_I3C_WORD    `DUT_I3C_CORE.i_i3c_controller_word
`define DUT_I3C_BIT_MOD `DUT_I3C_CORE.i_i3c_controller_bit_mod
`define DUT_I3C_FRAMING `DUT_I3C_CORE.i_i3c_controller_framing
`define DUT_I3C_REGMAP  `DUT_I3C_HOST.i_i3c_controller_regmap
`define STOP `DUT_I3C_WORD.st == `CMDW_STOP_OD | `DUT_I3C_WORD.st == `CMDW_STOP_PP

//---------------------------------------------------------------------------
// I3C sanity definitions
//---------------------------------------------------------------------------
localparam I3C_VERSION_CHECK   = 32'h0000_0100;
localparam I3C_DEVICE_ID_CHECK = 32'h0000_0000;
localparam I3C_SCRATCH_CHECK   = 32'hDEAD_BEEF;

//---------------------------------------------------------------------------
// I3C Peripheral first address
//---------------------------------------------------------------------------
// Start DA address, DAA DA stack will be
// START_DA ... START_DA+15
// Being the first the controller addr.
// This info is used to yield known and unknown addrs in the bus.
localparam START_DA   = 3;
localparam DEVICE_DA1 = START_DA+1; // I3C
localparam DEVICE_DA2 = START_DA+2; // I3C
localparam DEVICE_SA1 = START_DA+7; // I2C
localparam DEVICE_SA2 = START_DA+8; // I2C
localparam DEVICE_PID_BCR_DCR = 64'h02ee007c0000DEAD;

//---------------------------------------------------------------------------
// I3C Controller instructions
//---------------------------------------------------------------------------
localparam I3C_CCC_RSTDAA = 32'h6;
localparam I3C_CCC_ENTDAA = 32'h7;
localparam I3C_CCC_DISEC  = 32'h1;
localparam I3C_CCC_DISEC_DIRECT = 32'h81;
localparam I3C_CCC_GETPID = 32'h8d;
localparam I3C_CCC_GETDCR = 32'h8f;
localparam I3C_CCC_RSTACT_BCAST  = 32'h2a;
localparam I3C_CCC_RSTACT_DIRECT = 32'h9a;
//                               { Flags,Length, Addr,  Rnw}
// CCC, length 0
localparam  I3C_CCC_CMD_RSTDAA = {3'b100, 12'd0, 7'b0, 1'b0};
// CCC, length tx 1
localparam  I3C_CCC_CMD_DISEC  = {3'b100, 12'd1, 7'b0, 1'b0};
// CCC, length 0
localparam I3C_CCC_CMD_ENTDAA  = {3'b100, 12'd0, 7'b0, 1'b0};
// Bus pattern, command 1 selects the pattern type
localparam I3C_CMD_CCC_DEF      = 1'b1;
localparam I3C_CMD_PATTERN      = {1'b1, 23'd0};
localparam I3C_PATTERN_TRP      = 32'd0;
localparam I3C_PATTERN_HDR_EXIT = 32'd1;
// Wrong DA, CCC read 6 bytes
localparam I3C_CMD_GETPID_UDA  = {3'b100, 12'd6,   START_DA[6:0], 1'b1};
// CCC read 6 bytes
localparam I3C_CMD_GETPID      = {3'b100, 12'd6, DEVICE_DA1[6:0], 1'b1};
// CCC read 1 byte
localparam I3C_CMD_GETDCR      = {3'b100, 12'd1, DEVICE_DA1[6:0], 1'b1};
// Write 2 bytes
localparam I3C_CMD_1           = {3'b010, 12'd2, DEVICE_DA1[6:0], 1'b0};
// Write 6 bytes
localparam I3C_CMD_2           = {3'b011, 12'd6, DEVICE_DA1[6:0], 1'b0};
// Read 5 bytes
localparam I3C_CMD_3           = {3'b010, 12'd5, DEVICE_DA2[6:0], 1'b1};
// Wrong DA, write 2 bytes
localparam I3C_CMD_4           = {3'b010, 12'd2,   START_DA[6:0], 1'b0};
// Read 1 byte, no bcast address
localparam I3C_CMD_5           = {3'b000, 12'd1, DEVICE_DA2[6:0], 1'b1};
// Write 1 bytes with SR
localparam I2C_CMD_1           = {3'b001, 12'd1, DEVICE_SA1[6:0], 1'b0};
// Read 5 bytes
localparam I2C_CMD_2           = {3'b000, 12'd5, DEVICE_SA2[6:0], 1'b1};
// Write 6 bytes
localparam I2C_CMD_3           = {3'b000, 12'd6, DEVICE_SA1[6:0], 1'b0};
// Write 1 byte
localparam I2C_CMD_4           = {3'b000, 12'd1, DEVICE_SA1[6:0], 1'b0};

program test_program (
  input  i3c_irq,
  input  i3c_clk,
  input  i3c_scl,
  inout  i3c_sda,
  input  offload_sdi_valid,
  output offload_sdi_ready,
  output offload_trigger);

  timeunit 1ns;
  timeprecision 1ps;

test_harness_env base_env;

  adi_axi_master_agent #(`AXI_VIP_PARAMS(test_harness, mng_axi_vip)) mng;
  adi_axi_slave_mem_agent #(`AXI_VIP_PARAMS(test_harness, ddr_axi_vip)) ddr;
i3c_controller_api i3c_controller;

//---------------------------------------------------------------------------
// Port drivers
//---------------------------------------------------------------------------
// Register to drive i3c_sda, mocks a device on the bus
reg i3c_dev_sda = 1'bZ;
assign i3c_sda = i3c_dev_sda;
// Logic to drive the offload trigger
logic offload_trigger_l = 1'b0;
assign offload_trigger = offload_trigger_l;
// Always ready to receive offload data
assign offload_sdi_ready = 1'b1;

//---------------------------------------------------------------------------
// Write a DA to the SDA lane, for IBI request mock
//---------------------------------------------------------------------------
task write_ibi_da(input int da);
  i3c_dev_sda <= 1'b0;
  wait (`DUT_I3C_WORD.st == `CMDW_BCAST_7E_W0);
  for (int i = 6; i >= 0; i--) begin
    @(negedge i3c_scl)
    i3c_dev_sda <= da[i] ? 1'bZ : 1'b0;
  end
  @(negedge i3c_scl)
  i3c_dev_sda <= 1'bZ;
endtask

//---------------------------------------------------------------------------
// Write a PID BCR DCR to the SDA lane, for DAA request mock
//---------------------------------------------------------------------------
task write_daa(input longint daa);
  `WAIT (`DUT_I3C_WORD.st == `CMDW_DAA_DEV_CHAR, 1000000);
  @(negedge i3c_scl);
  set_auto_ack(0);
  for (int i = 63; i >= 0; i--) begin
     `INFO(("[%t] writing %b", $time, daa[i]), ADI_VERBOSITY_MEDIUM);
     i3c_dev_sda <= daa[i] ? 1'bZ : 1'b0;
     @(negedge i3c_scl);
  end
  i3c_dev_sda <= 1'bZ;
  set_auto_ack(1);
endtask

//---------------------------------------------------------------------------
// Information
//---------------------------------------------------------------------------
task print_cmdr (input int data);
  `INFO(("[%t] Got CMDR error %d, length %d, sync %d", $time, data[23:20], data[19:8], data[7:0]), ADI_VERBOSITY_LOW);
endtask

task print_ibi(input int data);
  `INFO(("[%t] Got IBI DA %b, MDB %b, Sync %d.", $time, data[23:17], data[15:08], data[7:0]), ADI_VERBOSITY_LOW);
endtask

//---------------------------------------------------------------------------
// Enable/disable auto acknowledge
//---------------------------------------------------------------------------
logic auto_ack = 1'b1;
task set_auto_ack(input bit enable);
  auto_ack <= enable;
  if (!enable) begin
    i3c_dev_sda <= 1'bZ;
  end
endtask

//---------------------------------------------------------------------------
// Peripheral ACK & Stop RX
//---------------------------------------------------------------------------
// Mock acknowledge by the peripheral without having to make a method call for
// every byte transferred.
logic do_ack = 1'b1;
logic do_rx_t = 1'b1;
logic dev_char_state = 1'b1;
initial begin
  while (1) begin
    @(posedge i3c_clk);
    if (auto_ack) begin
      if (`DUT_I3C_WORD.do_ack && do_ack) begin
        i3c_dev_sda <= 1'b0;
      end else if (`DUT_I3C_WORD.do_rx_t && ~do_rx_t) begin
        i3c_dev_sda <= 1'b0;
      end else if (`DUT_I3C_WORD.do_rx_t && ~do_rx_t) begin
        i3c_dev_sda <= 1'b0;
      end else begin
        if (`DUT_I3C_WORD.st == `CMDW_DAA_DEV_CHAR) begin
          i3c_dev_sda <= dev_char_state;
        end else begin
          i3c_dev_sda <= 1'bZ;
        end
      end
    end
  end
end

//---------------------------------------------------------------------------
// Main procedure
//---------------------------------------------------------------------------
initial begin

  // Creating environment
  base_env = new(
    .name("Base Environment"),
    .sys_clk_vip_if(`TH.`SYS_CLK.inst.IF),
    .dma_clk_vip_if(`TH.`DMA_CLK.inst.IF),
    .ddr_clk_vip_if(`TH.`DDR_CLK.inst.IF),
    .sys_rst_vip_if(`TH.`SYS_RST.inst.IF),
    .irq_base_address(`IRQ_C_BA),
    .irq_vip_if(`TH.`IRQ.inst.inst.IF.vif));

  mng = new("", `TH.`MNG_AXI.inst.IF);
  ddr = new("", `TH.`DDR_AXI.inst.IF);

  `LINK(mng, base_env, mng)
  `LINK(ddr, base_env, ddr)

  i3c_controller = new(
    "I3C Controller API",
    base_env.mng.master_sequencer,
    `I3C_CONTROLLER_BA);

  setLoggerVerbosity(ADI_VERBOSITY_NONE);

  base_env.simulation_watchdog.update_timer(2_000_000);
  base_env.start();
  base_env.sys_reset();

  sanity_test();

  // Enable I3C Controller
  i3c_controller.enable_controller();
  // Set speed grade to 3.12 MHz
  i3c_controller.set_ops(
    .status_nop(1'b0),
    .speed_grade(2'b01),
    .offload_length(4'd0),
    .mode(1'b0));

  // Must occur before any other task, since the written data is later used
  dev_char_i3c_test();

  daa_i3c_test();

  ccc_i3c_test();

  direct_rstact_sr_test(1'b0);
  direct_rstact_sr_test(1'b1);

  pattern_i3c_test();

  priv_i3c_test();

  priv_i3c_multi_test();

  chain_i3c_test();

  priv_i2c_test();

  offload_i3c_test();

  ibi_i3c_test();

  base_env.stop();

  `INFO(("Test Done"), ADI_VERBOSITY_NONE);
  $finish();

end

//---------------------------------------------------------------------------
// IRQ callback
//---------------------------------------------------------------------------
reg [`I3C_REGMAP_IRQ_WIDTH:0] irq_pending = 0;
initial begin
  while (1) begin
    @(posedge i3c_irq);
    // read pending IRQs
    i3c_controller.get_irq_pending(irq_pending);

    if (irq_pending & (1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING)) begin
      `INFO(("[%t] NOTE: Got CMDR IRQ", $time), ADI_VERBOSITY_LOW);
    end else if (irq_pending & (1'b1 << `I3C_REGMAP_IRQ_IBI_PENDING)) begin
      `INFO(("[%t] NOTE: Got IBI IRQ", $time), ADI_VERBOSITY_LOW);
    end else if (irq_pending & (1'b1 << `I3C_REGMAP_IRQ_DAA_PENDING)) begin
      `INFO(("[%t] NOTE: Got DAA IRQ", $time), ADI_VERBOSITY_LOW);
    end else begin
      `INFO(("[%t] NOTE: Got IRQ %h", $time, irq_pending), ADI_VERBOSITY_LOW);
    end
  end
end

//---------------------------------------------------------------------------
// Sanity test reg interface
//---------------------------------------------------------------------------
task sanity_test();
  i3c_controller.sanity_test();
endtask

//---------------------------------------------------------------------------
// CCC I3C Test
//---------------------------------------------------------------------------
bit   [31:0]  cmdr_fifo_data = 0;
bit   [31:0]  sdi_fifo_data = 0;

task ccc_i3c_test;
  `INFO(("CCC I3C Started"), ADI_VERBOSITY_LOW);

  set_auto_ack(1);

  // Disable IBI
  i3c_controller.configure_ibi(
    .listen(1'b0),
    .enable(1'b0));

  // Unmask CMDR interrupt
  i3c_controller.set_irq_mask(
    .daa_pending(1'b0),
    .ibi_pending(1'b0),
    .cmdr_pending(1'b1),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));

  // Test #1, CCC without payload
  `INFO(("CCC I3C Test #1"), ADI_VERBOSITY_LOW);
  i3c_controller.set_cmd_fifo(I3C_CCC_CMD_RSTDAA); // CCC, length 0
  i3c_controller.set_cmd_fifo(I3C_CCC_RSTDAA);
  @(posedge i3c_irq);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);
  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[19:8] != 0) begin
    `FATAL(("CMD -> CMDR read length test FAILED"));
  end

  // Test #1b, RSTACT CCC followed by the Target Reset Pattern.
  `INFO(("CCC I3C Test #1b"), ADI_VERBOSITY_LOW);
  if (i3c_scl !== 1'b1 || `DUT_I3C_BIT_MOD.t !== 1'b1) begin
    `FATAL(("RSTACT must begin from the released bus state"));
  end

  queue_rstact(7'd0, 1'b0);
  `WAIT (`DUT_I3C_WORD.st == `CMDW_MSG_TX, 100000);
  if (`DUT_I3C_WORD.cmdw_body !== 8'h01) begin
    `FATAL(("RSTACT Defining Byte was not transmitted"));
  end
  pattern(1'b0, 1'b0, 1);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);

  // Test #1c, Direct Write RSTACT targets one attached I3C device.
  `INFO(("CCC I3C Test #1c"), ADI_VERBOSITY_LOW);
  // The Defining Byte is sent before the Sr, and no data after the address.
  queue_rstact(DEVICE_DA1, 1'b0);
  `WAIT (`DUT_I3C_WORD.st == `CMDW_MSG_TX, 100000);
  if (`DUT_I3C_WORD.cmdw_body !== 8'h01) begin
    `FATAL(("Direct RSTACT Defining Byte was not transmitted"));
  end
  `WAIT (`DUT_I3C_WORD.st != `CMDW_MSG_TX, 100000);
  if (`DUT_I3C_WORD.st !== `CMDW_MSG_SR) begin
    `FATAL(("Direct RSTACT Defining Byte was not followed by a Sr"));
  end
  `WAIT (`DUT_I3C_WORD.st != `CMDW_MSG_SR, 100000);
  if (`DUT_I3C_WORD.st !== `CMDW_TARGET_ADDR_PP ||
      `DUT_I3C_WORD.cmdw_body !== {DEVICE_DA1[6:0], 1'b0}) begin
    `FATAL(("Direct RSTACT targeted the wrong device"));
  end
  `WAIT (`DUT_I3C_WORD.st != `CMDW_TARGET_ADDR_PP, 100000);
  if (`DUT_I3C_WORD.st !== `CMDW_STOP_PP) begin
    `FATAL(("Direct RSTACT address was not followed by a STOP"));
  end
  pattern(1'b0, 1'b0, 1);

  // Test #1d, Direct Read RSTACT, Defining Byte then 1 byte read.
  `INFO(("CCC I3C Test #1d"), ADI_VERBOSITY_LOW);
  i3c_controller.write_sdo_fifo_data_32_bit(32'h0000_0081);
  i3c_controller.set_cmd_fifo({I3C_CMD_CCC_DEF, 1'b0, 1'b1, 2'b00, 12'd1, DEVICE_DA1[6:0], 1'b1});
  i3c_controller.set_cmd_fifo(I3C_CCC_RSTACT_DIRECT);
  `WAIT (`DUT_I3C_WORD.st == `CMDW_MSG_TX, 100000);
  if (`DUT_I3C_WORD.cmdw_body !== 8'h81) begin
    `FATAL(("Direct Read RSTACT Defining Byte was not transmitted"));
  end
  `WAIT (`DUT_I3C_WORD.st == `CMDW_TARGET_ADDR_PP, 100000);
  if (`DUT_I3C_WORD.cmdw_body !== {DEVICE_DA1[6:0], 1'b1}) begin
    `FATAL(("Direct Read RSTACT targeted the wrong device"));
  end
  `WAIT (`DUT_I3C_WORD.st == `CMDW_MSG_RX, 100000);
  set_auto_ack(0);
  i3c_dev_sda <= 1'b0;
  `WAIT (`STOP, 100000);
  i3c_dev_sda <= 1'bZ;
  set_auto_ack(1);
  `WAIT (i3c_irq, 100000);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);
  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[23:20] !== 0 || cmdr_fifo_data[19:8] !== 1) begin
    `FATAL(("Direct Read RSTACT receipt FAILED"));
  end
  `WAIT (`DUT_I3C_REGMAP.i_sdi_fifo.m_axis_level != 0, 100000);
  i3c_controller.read_sdi_fifo(sdi_fifo_data);
  if (sdi_fifo_data[31:24] !== 8'h00) begin
    `FATAL(("Direct Read RSTACT received 0x%02h, expected 0x00", sdi_fifo_data[31:24]));
  end

  // Test #1e, Direct Read RSTACT to an unknown DA, the Defining Byte is
  // discarded and does not leak into the next transfer (test #2).
  `INFO(("CCC I3C Test #1e"), ADI_VERBOSITY_LOW);
  i3c_controller.write_sdo_fifo_data_32_bit(32'h0000_0081);
  i3c_controller.set_cmd_fifo({I3C_CMD_CCC_DEF, 1'b0, 1'b1, 2'b00, 12'd1, START_DA[6:0], 1'b1});
  i3c_controller.set_cmd_fifo(I3C_CCC_RSTACT_DIRECT);
  `WAIT (i3c_irq, 100000);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);
  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[23:20] !== 8) begin
    `FATAL(("Direct Read RSTACT UDA_ERROR assertion FAILED"));
  end
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);

  // Test #1f, Direct Write RSTACT NACKed at the address, the SDO of the next
  // transfer (test #2), already queued, is kept.
  `INFO(("CCC I3C Test #1f"), ADI_VERBOSITY_LOW);
  queue_rstact(DEVICE_DA1, 1'b0);
  i3c_controller.write_sdo_fifo_data_32_bit(32'h0000000b); // See DISEC spec. for +info
  `WAIT (`DUT_I3C_WORD.st == `CMDW_TARGET_ADDR_PP, 100000);
  do_ack = 1'b0;
  `WAIT (i3c_irq, 100000);
  do_ack = 1'b1;
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);
  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[23:20] !== 6) begin
    `FATAL(("Direct RSTACT NACK_RESP assertion FAILED"));
  end

  // Test #2, CCC with length 1 write payload
  `INFO(("CCC I3C Test #2"), ADI_VERBOSITY_LOW);
  i3c_controller.set_cmd_fifo(I3C_CCC_CMD_DISEC); // CCC, length tx 1
  i3c_controller.set_cmd_fifo(I3C_CCC_DISEC);
  `WAIT (`DUT_I3C_WORD.st == `CMDW_MSG_TX, 100000);
  if (`DUT_I3C_WORD.cmdw_body !== 8'h0b) begin
    `FATAL(("DISEC payload is wrong"));
  end
  @(posedge i3c_irq);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);
  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[19:8] != 1) begin
    `FATAL(("CMD -> CMDR write length test FAILED"));
  end

  // Test #3, CCC with length 6 read payload but DA is unknown
  `INFO(("CCC I3C Test #3"), ADI_VERBOSITY_LOW);
  i3c_controller.set_cmd_fifo(I3C_CMD_GETPID_UDA); // CCC, length rx 6
  i3c_controller.set_cmd_fifo(I3C_CCC_GETPID);
  wait (i3c_irq);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);
  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[23:20] != 8) begin
    `FATAL(("#4: CMD -> CMDR UDA_ERROR assertion FAILED"));
  end

  // Test #4, CCC with length 6 read payload, DA is known
  `INFO(("CCC I3C Test #4"), ADI_VERBOSITY_LOW);
  i3c_controller.set_cmd_fifo(I3C_CMD_GETPID); // CCC, length rx 6
  i3c_controller.set_cmd_fifo(I3C_CCC_GETPID);
  wait (`DUT_I3C_WORD.st == `CMDW_MSG_RX);
  set_auto_ack(0);
  i3c_dev_sda <= 1'bZ;
  repeat (6) @(posedge `DUT_I3C_WORD.sdi_valid);
  i3c_dev_sda <= 1'b0;
  wait (`STOP);
  i3c_dev_sda <= 1'bZ;
  set_auto_ack(1);
  @(posedge i3c_irq);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);
  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[19:8] != 6) begin
    `FATAL(("CMD -> CMDR read length test FAILED"));
  end

  // Test #5, CCC with length 1 read payload, DA is known
  `INFO(("CCC I3C Test #5"), ADI_VERBOSITY_LOW);
  i3c_controller.set_cmd_fifo(I3C_CMD_GETDCR); // CCC, length rx 1
  i3c_controller.set_cmd_fifo(I3C_CCC_GETDCR);
  wait (`DUT_I3C_WORD.st == `CMDW_MSG_RX);
  set_auto_ack(0);
  i3c_dev_sda <= 1'b0;
  wait (`STOP);
  i3c_dev_sda <= 1'bZ;
  set_auto_ack(1);
  @(posedge i3c_irq);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);
  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[19:8] != 1) begin
    `FATAL(("CMD -> CMDR read length test FAILED"));
  end
  // Mask CMDR interrupt
  i3c_controller.set_irq_mask(
    .daa_pending(1'b0),
    .ibi_pending(1'b0),
    .cmdr_pending(1'b0),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));

  `INFO(("CCC I3C Test Done"), ADI_VERBOSITY_LOW);
endtask

//---------------------------------------------------------------------------
// Bus Patterns I3C Test
//---------------------------------------------------------------------------
typedef struct {
  time t;
  bit  scl;
  bit  sda;
  bit  pp;
} pattern_level_t;

// Check the bus levels of the Target Reset Pattern (TRP) or the HDR Exit
// Pattern, started from a held or released bus.
task check_pattern(input bit hdr_exit, input bit held);
  pattern_level_t q[$];
  string name;
  int toggles;
  bit scl, sda;
  bit scl_e, sda_e;

  q.delete();
  name = hdr_exit ? "HDR Exit" : "TRP";
  // Levels while SCL is Low, the first is the SDA High setup.
  toggles = hdr_exit ? 8 : 15;

  `WAIT (`DUT_I3C_CORE.trp_hold == 1'b1, 1000000);
  if (`DUT_I3C_BIT_MOD.nop !== ~held) begin
    `FATAL(("%s did not start from a %s bus", name, held ? "held" : "released"));
  end
  while (1) begin
    #1ps;
    scl = i3c_scl;
    sda = i3c_sda !== 1'b0;
    if (!`DUT_I3C_CORE.trp_hold) begin
      break;
    end
    if (q.size() == 0 || q[$].scl != scl || q[$].sda != sda) begin
      q.push_back('{$time, scl, sda, `DUT_I3C_CORE.i3c_t === 1'b0});
    end
    @(i3c_scl, i3c_sda, `DUT_I3C_CORE.trp_hold);
  end
  if (!scl || !sda) begin
    `FATAL(("%s did not release the bus", name));
  end

  // TRP: Sr and STOP, HDR Exit: STOP (push-pull).
  if (q.size() != toggles + (hdr_exit ? 2 : 3)) begin
    `FATAL(("%s has %0d bus levels, expected %0d", name, q.size(),
            toggles + (hdr_exit ? 2 : 3)));
  end
  foreach (q[i]) begin
    scl_e = i >= toggles;
    sda_e = i < toggles ? i % 2 == 0 : (hdr_exit ? i != toggles : i != toggles + 1);
    if (q[i].scl != scl_e || q[i].sda != sda_e) begin
      `FATAL(("%s level %0d is SCL %b SDA %b", name, i, q[i].scl, q[i].sda));
    end
    if ((hdr_exit || i < toggles) && !q[i].pp) begin
      `FATAL(("%s level %0d is not push-pull", name, i));
    end
    // tDIG_H, the last level is cut by the release of the bus.
    if (i < q.size() - 1 && q[i+1].t - q[i].t < 32) begin
      `FATAL(("%s level %0d lasted %0t", name, i, q[i+1].t - q[i].t));
    end
  end
endtask

// Queue a zero-payload RSTACT descriptor, broadcast if da is 0.
task queue_rstact_cmd(input bit [6:0] da, input bit sr);
  // {Def. byte, Pattern, Is CCC, Bcast. header, Sr, Length, DA, RNW}
  i3c_controller.set_cmd_fifo({I3C_CMD_CCC_DEF, 1'b0, 1'b1, 1'b0, sr, 12'd0, da, 1'b0});
  i3c_controller.set_cmd_fifo(da ? I3C_CCC_RSTACT_DIRECT : I3C_CCC_RSTACT_BCAST);
endtask

task queue_rstact(input bit [6:0] da, input bit sr);
  i3c_controller.write_sdo_fifo_data_32_bit(32'h0000_0001);
  queue_rstact_cmd(da, sr);
endtask

task queue_rstact_continuation(input bit [6:0] da, input bit sr);
  // A private-format command 0 continues the existing CCC without its code.
  i3c_controller.set_cmd_fifo({2'b00, sr, 12'd0, da, 1'b0});
endtask

// Inspect only words accepted by the word engine, not its lookahead bus.
task check_rstact_sr_word(input logic [`CMDW_HEADER_WIDTH:0] header,
                          input logic [7:0] body = 8'hxx);
  `WAIT (`DUT_I3C_CORE.cmdw_ready && `DUT_I3C_CORE.cmdw_valid, 100000);
  if (`DUT_I3C_WORD.cmdw_header !== header ||
      (body !== 8'hxx && `DUT_I3C_CORE.cmdw[7:0] !== body)) begin
    `FATAL(("RSTACT Sr: expected word %0d/%h, got %0d/%h", header, body,
            `DUT_I3C_WORD.cmdw_header, `DUT_I3C_CORE.cmdw[7:0]));
  end
  @(posedge i3c_clk);
endtask

task direct_rstact_sr_test(input bit nack);
  bit [7:0] defining_byte;
  localparam [7:0] successor_data = 8'h5a;

  defining_byte = nack ? 8'h02 : 8'h01;

  `INFO(("Direct RSTACT Sr address %s test", nack ? "NACK" : "ACK"), ADI_VERBOSITY_LOW);
  `WAIT (`DUT_I3C_BIT_MOD.nop, 100000);
  // Withhold the Defining Byte so the target address cannot start until
  // both descriptors are queued. Execution does not need to be disabled.
  queue_rstact_cmd(DEVICE_DA1, 1'b1);
  if (nack) begin
    i3c_controller.set_cmd_fifo({3'b010, 12'd1, DEVICE_DA2[6:0], 1'b0});
  end else begin
    queue_rstact_continuation(DEVICE_DA2, 1'b0);
  end
  `WAIT (`DUT_I3C_CORE.sdo_ready, 100000);

  fork
    begin
      i3c_controller.write_sdo_fifo_data_32_bit({24'd0, defining_byte});
      if (nack) begin
        i3c_controller.write_sdo_fifo_data_32_bit({24'd0, successor_data});
      end
    end
    begin
      check_rstact_sr_word(`CMDW_MSG_TX, defining_byte);
      check_rstact_sr_word(`CMDW_MSG_SR);
      check_rstact_sr_word(`CMDW_TARGET_ADDR_PP, {DEVICE_DA1[6:0], 1'b0});
      if (`DUT_I3C_HOST.cmd_valid !== 1'b1) begin
        `FATAL(("RSTACT Sr: successor descriptor was not queued"));
      end
      // This target does not support the optional Defining Byte 0x02.
      do_ack = !nack;
      `WAIT ((`DUT_I3C_WORD.do_ack && `DUT_I3C_CORE.rx_valid) ||
             `DUT_I3C_HOST.cmdr_valid, 100000);
      if (`DUT_I3C_HOST.cmdr_valid !== 1'b0) begin
        `FATAL(("RSTACT Sr: receipt before target address response"));
      end

      if (nack) begin
        if (`DUT_I3C_HOST.sdo_valid !== 1'b1 || `DUT_I3C_HOST.sdo !== successor_data) begin
          `FATAL(("RSTACT Sr: successor SDO was not queued at the NACK"));
        end
        `WAIT (`STOP, 100000);
        do_ack = 1'b1;
        // After the forced STOP, the private write starts a fresh frame.
        check_rstact_sr_word(`CMDW_START);
        check_rstact_sr_word(`CMDW_BCAST_7E_W0);
      end
      // On ACK this Sr and address continue the same CCC without its header.
      check_rstact_sr_word(`CMDW_MSG_SR);
      check_rstact_sr_word(`CMDW_TARGET_ADDR_PP, {DEVICE_DA2[6:0], 1'b0});
      if (nack) begin
        check_rstact_sr_word(`CMDW_MSG_TX, successor_data);
      end
      check_rstact_sr_word(`CMDW_STOP_PP);
    end
  join

  for (int i = 0; i < 2; i++) begin
    `WAIT (`DUT_I3C_REGMAP.cmdr_fifo_valid, 100000);
    i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
    print_cmdr(cmdr_fifo_data);
    if (cmdr_fifo_data[23:20] !== ((nack && i == 0) ? 4'd6 : 4'd0) ||
        cmdr_fifo_data[19:8] !== ((nack && i == 1) ? 12'd1 : 12'd0)) begin
      `FATAL(("RSTACT Sr: receipt %0d has wrong error or length", i));
    end
  end
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);
endtask

// Queue the bus pattern instruction.
task queue_pattern(input bit hdr_exit);
  i3c_controller.set_cmd_fifo(I3C_CMD_PATTERN);
  i3c_controller.set_cmd_fifo(hdr_exit ? I3C_PATTERN_HDR_EXIT : I3C_PATTERN_TRP);
endtask

// Queue the pattern after the queued RSTACT CCCs, and check.
task pattern(input bit hdr_exit, input bit held, input int rstacts);
  fork
    check_pattern(hdr_exit, held);
    queue_pattern(hdr_exit);
  join
  for (int i = 0; i <= rstacts; i++) begin
    `WAIT (`DUT_I3C_REGMAP.cmdr_fifo_valid == 1'b1, 1000000);
    i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
    print_cmdr (cmdr_fifo_data);
    if (cmdr_fifo_data[23:20] !== 0 || cmdr_fifo_data[19:8] !== 0) begin
      `FATAL(("Pattern receipt %0d FAILED", i));
    end
  end
endtask

task pattern_i3c_test();
  `INFO(("Bus Patterns I3C Started"), ADI_VERBOSITY_LOW);

  set_auto_ack(1);

  // Test #1, standalone TRP, targets do the default reset action.
  `INFO(("Bus Patterns I3C Test #1"), ADI_VERBOSITY_LOW);
  pattern(1'b0, 1'b0, 0);

  // Test #2, TRP after direct RSTACTs to multiple targets, from a released bus.
  `INFO(("Bus Patterns I3C Test #2"), ADI_VERBOSITY_LOW);
  queue_rstact(DEVICE_DA1, 1'b1);
  queue_rstact_continuation(DEVICE_DA2, 1'b0);
  pattern(1'b0, 1'b0, 2);

  // Test #3, same, from the bus held by the last RSTACT with Sr.
  `INFO(("Bus Patterns I3C Test #3"), ADI_VERBOSITY_LOW);
  queue_rstact(DEVICE_DA1, 1'b1);
  queue_rstact_continuation(DEVICE_DA2, 1'b1);
  pattern(1'b0, 1'b1, 2);

  // Test #4, standalone HDR Exit Pattern.
  `INFO(("Bus Patterns I3C Test #4"), ADI_VERBOSITY_LOW);
  pattern(1'b1, 1'b0, 0);

  // Test #5, HDR Exit Pattern from the bus held by a CCC with Sr.
  `INFO(("Bus Patterns I3C Test #5"), ADI_VERBOSITY_LOW);
  queue_rstact(7'd0, 1'b1);
  pattern(1'b1, 1'b1, 1);

  // Test #6, the next transfer begins with a START (the Sr is cleared).
  `INFO(("Bus Patterns I3C Test #6"), ADI_VERBOSITY_LOW);
  i3c_controller.set_cmd_fifo(I3C_CCC_CMD_RSTDAA);
  i3c_controller.set_cmd_fifo(I3C_CCC_RSTDAA);
  `WAIT (`DUT_I3C_WORD.st != `CMDW_NOP, 1000000);
  if (`DUT_I3C_WORD.st !== `CMDW_START) begin
    `FATAL(("Transfer after the pattern did not begin with a START"));
  end
  `WAIT (`DUT_I3C_REGMAP.cmdr_fifo_valid == 1'b1, 1000000);
  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  if (cmdr_fifo_data[23:20] != 0) begin
    `FATAL(("Transfer after the pattern FAILED"));
  end

  `INFO(("Bus Patterns I3C Test Done"), ADI_VERBOSITY_LOW);
endtask

//---------------------------------------------------------------------------
// Private transfer I3C Test
//---------------------------------------------------------------------------
task priv_i3c_test();
  `INFO(("Private Transfer I3C Started"), ADI_VERBOSITY_LOW);

  // Disable IBI
  i3c_controller.configure_ibi(
    .listen(1'b0),
    .enable(1'b0));

  // Change speed grade to 12.5 MHz
  i3c_controller.set_ops(
    .status_nop(1'b0),
    .speed_grade(2'b11),
    .offload_length(4'd0),
    .mode(1'b0));

  // Unmask CMDR interrupt
  i3c_controller.set_irq_mask(
    .daa_pending(1'b0),
    .ibi_pending(1'b0),
    .cmdr_pending(1'b1),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));

  // Test #1, controller does private write transfer that is ACK
  `INFO(("PRIV I3C Test #1"), ADI_VERBOSITY_LOW);

  set_auto_ack(1);

  // Write SDO payload
  i3c_controller.write_sdo_fifo_data_32_bit(32'hDEAD_BEEF);

  // Write CMD instruction
  i3c_controller.set_cmd_fifo(I3C_CMD_1);
  wait (`DUT_I3C_BIT_MOD.nop == 0);
  `WAIT (`DUT_I3C_BIT_MOD.nop == 1, 100000);

  // Test #2, controller does private read transfer that is ACK
  `INFO(("PRIV I3C Test #2"), ADI_VERBOSITY_LOW);

  // Change speed grade to 6.25 MHz
  i3c_controller.set_ops(
    .status_nop(1'b0),
    .speed_grade(2'b10),
    .offload_length(4'd0),
    .mode(1'b0));
  // Write CMD instruction
  i3c_controller.set_cmd_fifo(I3C_CMD_3);

  // Dummy HIGH peripheral write + T_bit continue
  wait (`DUT_I3C_WORD.st == `CMDW_MSG_RX);
  set_auto_ack(0);
  i3c_dev_sda <= 1'bZ;
  wait (`STOP);
  set_auto_ack(1);
  wait (`DUT_I3C_BIT_MOD.nop == 0);
  wait (`DUT_I3C_BIT_MOD.nop == 1);

  // Test #3, controller does private read transfer that is cancelled
  // at the first T-Bit
  `INFO(("PRIV I3C Test #3"), ADI_VERBOSITY_LOW);

  // Write CMD instruction
  i3c_controller.set_cmd_fifo(I3C_CMD_3);

  // Dummy LOW peripheral write + T_bit stop
  wait (`DUT_I3C_WORD.st == `CMDW_MSG_RX);
  set_auto_ack(0);
  i3c_dev_sda <= 1'b0;
  wait (`STOP);
  i3c_dev_sda <= 1'bZ;
  set_auto_ack(1);
  wait (`DUT_I3C_BIT_MOD.nop == 0);
  wait (`DUT_I3C_BIT_MOD.nop == 1);

  // Test #4, controller does private write transfer to an unknown DA.
  // Expected result: return UDA_ERROR in receipt
  `INFO(("PRIV I3C Test #4"), ADI_VERBOSITY_LOW);

  // Write SDO payload
  i3c_controller.write_sdo_fifo_data_32_bit(32'hDEAD_BEEF);

  // Write CMD instruction
  i3c_controller.set_cmd_fifo(I3C_CMD_4);
  wait (`DUT_I3C_BIT_MOD.nop == 1);

  // Test #5, controller does private read transfer that is NACK
  `INFO(("PRIV I3C Test #5"), ADI_VERBOSITY_LOW);

  // Write SDO payload
  i3c_controller.write_sdo_fifo_data_32_bit(32'hDEAD_BEEF);

  // Write CMD instruction
  i3c_controller.set_cmd_fifo(I3C_CMD_1);
  wait (`DUT_I3C_BIT_MOD.nop == 0);
  set_auto_ack(0);
  wait (`DUT_I3C_BIT_MOD.nop == 1);
  set_auto_ack(1);

  // Test #6, controller does private read transfer that is ACK,
  // no broadcast address.
  `INFO(("PRIV I3C Test #6"), ADI_VERBOSITY_LOW);

  // Write CMD instruction
  i3c_controller.set_cmd_fifo(I3C_CMD_5);

  // Dummy HIGH peripheral write + T_bit continue
  wait (`DUT_I3C_WORD.st == `CMDW_MSG_RX);
  set_auto_ack(0);
  wait (`STOP);
  set_auto_ack(1);
  wait (`DUT_I3C_BIT_MOD.nop == 0);
  wait (`DUT_I3C_BIT_MOD.nop == 1);

  // Read Results

  if (~`DUT_I3C_REGMAP.up_irq_pending[`I3C_REGMAP_IRQ_CMDR_PENDING]) begin
    `FATAL(("#0: IRQ CMDR FAILED"));
  end
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);

  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[19:8] != I3C_CMD_1[19:8]) begin // Wrote all bytes
    `FATAL(("#1: CMD -> CMDR write length test FAILED"));
  end
  if (cmdr_fifo_data[23:20] != 0) begin
    `FATAL(("#1: CMD -> CMDR NO_ERROR assertion FAILED"));
  end

  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[19:8] != I3C_CMD_3[19:8]) begin // Read all bytes
    `FATAL(("#2: CMD -> CMDR read length test FAILED"));
  end
  if (cmdr_fifo_data[23:20] != 0) begin
    `FATAL(("#2: CMD -> CMDR NO_ERROR assertion FAILED"));
  end

  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[19:8] != 1) begin // Read one byte
    `FATAL(("#3: CMD -> CMDR read length test FAILED"));
  end
  if (cmdr_fifo_data[23:20] != 6) begin
    `FATAL(("#3: CMD -> CMDR NACK_RESP assertion FAILED"));
  end

  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[23:20] != 8) begin
    `FATAL(("#4: CMD -> CMDR UDA_ERROR assertion FAILED"));
  end

  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[19:8] != 0) begin // Wrote no bytes
    `FATAL(("#5: CMD -> CMDR write length test FAILED"));
  end
  if (cmdr_fifo_data[23:20] != 4) begin
    `FATAL(("#5: CMD -> CMDR CEO_ERROR assertion FAILED"));
  end

  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[19:8] != I3C_CMD_5[19:8]) begin // Read all bytes
    `FATAL(("#6: CMD -> CMDR read length test FAILED"));
  end
  if (cmdr_fifo_data[23:20] != 0) begin
    `FATAL(("#6: CMD -> CMDR NO_ERROR assertion FAILED"));
  end

  // Mask CMDR interrupt
  i3c_controller.set_irq_mask(
    .daa_pending(1'b0),
    .ibi_pending(1'b0),
    .cmdr_pending(1'b0),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));
  // Clear all pending IRQs
  i3c_controller.set_irq_pending(irq_pending);

  `INFO(("Private Transfer I3C Ended"), ADI_VERBOSITY_LOW);
endtask

// Record sdo stream.
logic [7:0] sdo_bytes[$];
initial begin
  forever begin
    @(posedge `DUT_I3C_HOST.s_axi_aclk);
    if (`DUT_I3C_HOST.sdo_valid & `DUT_I3C_HOST.sdo_ready) begin
      sdo_bytes.push_back(`DUT_I3C_HOST.sdo);
    end
  end
end

// Compare expected sdo stream with expected.
task check_sdo_bytes(input string name, input bit [7:0] expected[$]);
  if (sdo_bytes.size() != expected.size()) begin
    `FATAL(("%s: SDO bytes count mismatch, got %p", name, sdo_bytes));
  end
  foreach (expected[i]) begin
    // Case inequality, so that an X or Z recorded from the DUT is a mismatch.
    if (sdo_bytes[i] !== expected[i]) begin
      `FATAL(("%s: SDO bytes mismatch, got %p", name, sdo_bytes));
    end
  end
endtask

// Two back-to-back word-aligned writes.
task priv_i3c_multi_test();
  // Bytes expected at the SDO stream of this test.
  bit [7:0] sdo_expected[$] = '{8'h01, 8'h02, 8'h03, 8'h04,
                                8'h11, 8'h12, 8'h13, 8'h14};

  `INFO(("Private Multiple Transfer I3C Started"), ADI_VERBOSITY_LOW);

  sdo_bytes.delete();

  // Disable IBI
  i3c_controller.configure_ibi(
    .listen(1'b0),
    .enable(1'b0));

  // Change speed grade to 12.5 MHz
  i3c_controller.set_ops(
    .status_nop(1'b0),
    .speed_grade(2'b11),
    .offload_length(4'd0),
    .mode(1'b0));

  // Unmask CMDR interrupt
  i3c_controller.set_irq_mask(
    .daa_pending(1'b0),
    .ibi_pending(1'b0),
    .cmdr_pending(1'b1),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));

  set_auto_ack(1);

  // message A: 4 bytes
  i3c_controller.write_sdo_fifo_data_32_bit(32'h0403_0201);
  i3c_controller.set_cmd_fifo({3'b010, 12'd4, DEVICE_DA1[6:0], 1'b0});

  // message B: 4 bytes
  i3c_controller.write_sdo_fifo_data_32_bit(32'h1413_1211);
  i3c_controller.set_cmd_fifo({3'b010, 12'd4, DEVICE_DA1[6:0], 1'b0});

  `WAIT (`STOP, 2000000);
  wait (!(`STOP));
  `WAIT (`STOP, 100000);

  // Check receipts
  `WAIT (`DUT_I3C_REGMAP.up_irq_pending[`I3C_REGMAP_IRQ_CMDR_PENDING], 100000);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);

  repeat (2) begin
    i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
    print_cmdr (cmdr_fifo_data);
    if (cmdr_fifo_data[19:8] !== 12'd4) begin
      `FATAL(("MULTI: CMDR length FAILED"));
    end
    if (cmdr_fifo_data[23:20] !== 0) begin
      `FATAL(("MULTI: CMDR NO_ERROR FAILED"));
    end
  end

  // Check streamed sdo.
  check_sdo_bytes("MULTI", sdo_expected);

  // Mask CMDR interrupt
  i3c_controller.set_irq_mask(
    .daa_pending(1'b0),
    .ibi_pending(1'b0),
    .cmdr_pending(1'b0),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));
  i3c_controller.set_irq_pending(irq_pending);

  `INFO(("Private Multiple Transfer I3C Ended"), ADI_VERBOSITY_LOW);
endtask

// Expected word of the bus frame, a negative body means "do not check".
typedef struct {
  int st;
  int body;
} cmdw_exp_t;

adi_fifo #(logic [`CMDW_HEADER_WIDTH+8:0]) cmdw_log;
adi_fifo #(cmdw_exp_t) cmdw_exp;
adi_fifo #(int) cmdr_lengths;

// Record words accepted by the word engine to check the chained frames.
initial begin
  cmdw_log = new("cmdw_log", 0);
  cmdw_exp = new("cmdw_exp", 0);
  cmdr_lengths = new("cmdr_lengths", 0);

  forever begin
    @(posedge `DUT_I3C_FRAMING.clk);
    if (`DUT_I3C_FRAMING.cmdw_valid && `DUT_I3C_FRAMING.cmdw_ready) begin
      if (!cmdw_log.push(`DUT_I3C_FRAMING.cmdw)) begin
        `FATAL(("Failed to queue accepted command word"));
      end
    end
  end
end

task exp_word(input int st, input int body);
  cmdw_exp_t word;
  word.st   = st;
  word.body = body;
  if (!cmdw_exp.push(word)) begin
    `FATAL(("Failed to queue expected command word"));
  end
endtask

task exp_cmdr_length(input int length);
  if (!cmdr_lengths.push(length)) begin
    `FATAL(("Failed to queue expected receipt length"));
  end
endtask

// Compare the logged words with the expected frame.
task check_cmdw_log(input string name);
  logic [`CMDW_HEADER_WIDTH+8:0] word;
  cmdw_exp_t expected;
  int i;

  if (cmdw_log.size() != cmdw_exp.size()) begin
    `FATAL(("%s: expected %0d words, got %0d", name, cmdw_exp.size(), cmdw_log.size()));
  end
  i = 0;
  while (cmdw_exp.size()) begin
    if (!cmdw_exp.pop(expected) || !cmdw_log.pop(word)) begin
      `FATAL(("%s: could not dequeue word %0d", name, i));
    end
    // The log is 4-state, an X or Z recorded from the DUT is a mismatch.
    if ($isunknown(word[`CMDW_HEADER_WIDTH+8:8]) || int'(word[`CMDW_HEADER_WIDTH+8:8]) != expected.st) begin
      `FATAL(("%s: word %0d has state %0d, expected %0d", name, i, word[`CMDW_HEADER_WIDTH+8:8], expected.st));
    end
    if (expected.body >= 0 && ($isunknown(word[7:0]) || int'(word[7:0]) != expected.body)) begin
      `FATAL(("%s: word %0d has body 0x%h, expected 0x%h", name, i, word[7:0], expected.body));
    end
    i++;
  end
endtask

// Wait for the end of the chained commands and check the receipts.
task check_chain_cmdr(input string name);
  int expected_length;
  int i;

  `WAIT (`STOP, 2000000);
  `WAIT (`DUT_I3C_REGMAP.up_irq_pending[`I3C_REGMAP_IRQ_CMDR_PENDING], 100000);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);
  i = 0;
  while (cmdr_lengths.size()) begin
    if (!cmdr_lengths.pop(expected_length)) begin
      `FATAL(("%s: could not dequeue expected CMDR %0d length", name, i));
    end
    i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
    print_cmdr (cmdr_fifo_data);
    if (int'(cmdr_fifo_data[19:8]) !== expected_length) begin
      `FATAL(("%s: CMDR %0d length %0d, expected %0d, cmdr 0x%h", name, i, cmdr_fifo_data[19:8], expected_length, cmdr_fifo_data));
    end
    if (cmdr_fifo_data[23:20] !== 4'd0) begin
      `FATAL(("%s: CMDR %0d error %0d, cmdr 0x%h", name, i, cmdr_fifo_data[23:20], cmdr_fifo_data));
    end
    i++;
  end
  wait (!(`STOP));
endtask

// Chained commands (Sr between commands) involving CCCs, as in the I3C
// specification, Section 4.3.7.
//   SDR followed by a CCC.
//   CCC followed by a CCC.
//   Direct CCC addressing more than one target, the CCC code is sent once.
task chain_i3c_test();
  `INFO(("Chained CCC I3C Started"), ADI_VERBOSITY_LOW);

  // Disable IBI
  i3c_controller.configure_ibi(
    .listen(1'b0),
    .enable(1'b0));

  // Change speed grade to 12.5 MHz
  i3c_controller.set_ops(
    .status_nop(1'b0),
    .speed_grade(2'b11),
    .offload_length(4'd0),
    .mode(1'b0));

  // Unmask CMDR interrupt
  i3c_controller.set_irq_mask(
    .daa_pending(1'b0),
    .ibi_pending(1'b0),
    .cmdr_pending(1'b1),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));

  set_auto_ack(1);

  // Test #1, SDR followed by a broadcast CCC:
  // S DA1/W 0x5a Sr 7E/W DISEC 0x0b P
  `INFO(("Chained CCC I3C Test #1"), ADI_VERBOSITY_LOW);
  cmdw_log.clear();
  // {Is CCC, Bcast. header, Sr, Length, DA, RNW}
  i3c_controller.write_sdo_fifo_data_32_bit(32'h0000_005a);
  i3c_controller.set_cmd_fifo({3'b001, 12'd1, DEVICE_DA1[6:0], 1'b0});
  i3c_controller.write_sdo_fifo_data_32_bit(32'h0000_000b);
  i3c_controller.set_cmd_fifo({3'b100, 12'd1, 7'b0, 1'b0});
  i3c_controller.set_cmd_fifo(I3C_CCC_DISEC);
  exp_cmdr_length(1);
  exp_cmdr_length(1);
  check_chain_cmdr("CHAIN #1");
  exp_word(`CMDW_START, -1);
  exp_word(`CMDW_TARGET_ADDR_OD, {DEVICE_DA1[6:0], 1'b0});
  exp_word(`CMDW_MSG_TX, 8'h5a);
  exp_word(`CMDW_MSG_SR, -1);
  exp_word(`CMDW_TARGET_ADDR_PP, {7'h7e, 1'b0});
  exp_word(`CMDW_CCC_PP, I3C_CCC_DISEC);
  exp_word(`CMDW_MSG_TX, 8'h0b);
  exp_word(`CMDW_STOP_PP, -1);
  check_cmdw_log("CHAIN #1");

  // Test #2, broadcast CCC followed by a broadcast CCC:
  // S 7E/W DISEC 0x0b Sr 7E/W RSTDAA P
  `INFO(("Chained CCC I3C Test #2"), ADI_VERBOSITY_LOW);
  cmdw_log.clear();
  i3c_controller.write_sdo_fifo_data_32_bit(32'h0000_000b);
  i3c_controller.set_cmd_fifo({3'b101, 12'd1, 7'b0, 1'b0});
  i3c_controller.set_cmd_fifo(I3C_CCC_DISEC);
  i3c_controller.set_cmd_fifo(I3C_CCC_CMD_RSTDAA);
  i3c_controller.set_cmd_fifo(I3C_CCC_RSTDAA);
  exp_cmdr_length(1);
  exp_cmdr_length(0);
  check_chain_cmdr("CHAIN #2");
  exp_word(`CMDW_START, -1);
  exp_word(`CMDW_BCAST_7E_W0, -1);
  exp_word(`CMDW_CCC_PP, I3C_CCC_DISEC);
  exp_word(`CMDW_MSG_TX, 8'h0b);
  exp_word(`CMDW_MSG_SR, -1);
  exp_word(`CMDW_TARGET_ADDR_PP, {7'h7e, 1'b0});
  exp_word(`CMDW_CCC_PP, I3C_CCC_RSTDAA);
  exp_word(`CMDW_STOP_PP, -1);
  check_cmdw_log("CHAIN #2");

  // Test #3, direct CCC to two targets, the CCC code is sent once:
  // S 7E/W DISEC(direct) Sr DA1/W 0x0b Sr DA2/W 0x0c P
  // The second target is addressed with a private write chained with Sr.
  `INFO(("Chained CCC I3C Test #3"), ADI_VERBOSITY_LOW);
  cmdw_log.clear();
  i3c_controller.write_sdo_fifo_data_32_bit(32'h0000_000b);
  i3c_controller.set_cmd_fifo({3'b101, 12'd1, DEVICE_DA1[6:0], 1'b0});
  i3c_controller.set_cmd_fifo(I3C_CCC_DISEC_DIRECT);
  i3c_controller.write_sdo_fifo_data_32_bit(32'h0000_000c);
  i3c_controller.set_cmd_fifo({3'b000, 12'd1, DEVICE_DA2[6:0], 1'b0});
  exp_cmdr_length(1);
  exp_cmdr_length(1);
  check_chain_cmdr("CHAIN #3");
  exp_word(`CMDW_START, -1);
  exp_word(`CMDW_BCAST_7E_W0, -1);
  exp_word(`CMDW_CCC_PP, I3C_CCC_DISEC_DIRECT);
  exp_word(`CMDW_MSG_SR, -1);
  exp_word(`CMDW_TARGET_ADDR_PP, {DEVICE_DA1[6:0], 1'b0});
  exp_word(`CMDW_MSG_TX, 8'h0b);
  exp_word(`CMDW_MSG_SR, -1);
  exp_word(`CMDW_TARGET_ADDR_PP, {DEVICE_DA2[6:0], 1'b0});
  exp_word(`CMDW_MSG_TX, 8'h0c);
  exp_word(`CMDW_STOP_PP, -1);
  check_cmdw_log("CHAIN #3");

  // Mask CMDR interrupt
  i3c_controller.set_irq_mask(
    .daa_pending(1'b0),
    .ibi_pending(1'b0),
    .cmdr_pending(1'b0),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));
  i3c_controller.set_irq_pending(irq_pending);

  `INFO(("Chained CCC I3C Ended"), ADI_VERBOSITY_LOW);
endtask

//---------------------------------------------------------------------------
// Private transfer I²C Test
//---------------------------------------------------------------------------
task priv_i2c_test();
  `INFO(("Private Transfer I2C Started"), ADI_VERBOSITY_LOW);

  // Unmask CMDR interrupt
  i3c_controller.set_irq_mask(
    .daa_pending(1'b0),
    .ibi_pending(1'b0),
    .cmdr_pending(1'b1),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));

  // Test #1, controller does private write transfer that is ACK and SR
  // Test #2, controller does private read transfer and ACKs all receiving
  // Mocks a Write address then read transfer.
  `INFO(("PRIV I2C Test #1, #2"), ADI_VERBOSITY_LOW);
  set_auto_ack(1);

  // Write SDO payload
  i3c_controller.write_sdo_fifo_data_32_bit(32'h0000_00EF);

  // Write CMD instruction
  i3c_controller.set_cmd_fifo(I2C_CMD_1);
  i3c_controller.set_cmd_fifo(I2C_CMD_2);
  wait (`DUT_I3C_BIT_MOD.nop == 0);
  // Assert is in I²C mode
  if (`DUT_I3C_BIT_MOD.i2c_mode !== 1) begin
    `ERROR(("Not in I2C mode!"));
  end
  // Dummy HIGH peripheral write
  wait (`DUT_I3C_WORD.st == `CMDW_I2C_RX);
  set_auto_ack(0);
  i3c_dev_sda <= 1'bZ;
  // Count n ACK-bit asserted low by the controller (sampling before
  // tri-state)
  repeat (I2C_CMD_2[15:8]) @(negedge `DUT_I3C_BIT_MOD.sdo);

  wait (`DUT_I3C_BIT_MOD.nop == 0);
  wait (`DUT_I3C_BIT_MOD.nop == 1);
  set_auto_ack(1);

  // Test #3, controller does private write transfer that stalls for a while
  `INFO(("PRIV I2C Test #3"), ADI_VERBOSITY_LOW);
  set_auto_ack(1);

  // Write SDO payload
  i3c_controller.write_sdo_fifo_data_32_bit(32'hDEAD_BEEF);

  // Write CMD instruction
  i3c_controller.set_cmd_fifo(I2C_CMD_3);
  wait (`DUT_I3C_BIT_MOD.nop == 0);
  // Wait a while to write second payload, stalling the bus
  wait (`DUT_I3C_BIT_MOD.sm == 1);
  #10000ns;
  if (i3c_scl !== 0) begin
    `FATAL(("Bus is not stalled (SCL != 0)"));
  end
  i3c_controller.write_sdo_fifo_data_32_bit(32'h0000_00DE);
  wait (`DUT_I3C_BIT_MOD.nop == 1);

  // Test #4, controller does private write transfer that is NACK
  `INFO(("PRIV I2C Test #4"), ADI_VERBOSITY_LOW);
  set_auto_ack(0);

  // Write SDO payload
  i3c_controller.write_sdo_fifo_data_32_bit(32'h0000_00EF);
  // Write CMD instruction
  i3c_controller.set_cmd_fifo(I2C_CMD_4);

  wait (`DUT_I3C_BIT_MOD.nop == 0);
  wait (`DUT_I3C_BIT_MOD.nop == 1);

  // Read Results

  if (~`DUT_I3C_REGMAP.up_irq_pending[`I3C_REGMAP_IRQ_CMDR_PENDING]) begin
    `FATAL(("#0: IRQ CMDR FAILED"));
  end
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);

  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[19:8] != I2C_CMD_1[19:8]) begin // Wrote all bytes
    `FATAL(("#1: CMD -> CMDR write length test FAILED"));
  end

  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[23:20] == 4'd1) begin
    `FATAL(("#2: CMD -> CMDR CE0_ERROR check FAILED"));
  end

  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[19:8] != 12'd6) begin // Wrote 6 bytes
    `FATAL(("#3: CMD -> CMDR write length test FAILED"));
  end

  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[19:8] != 12'd0) begin // Wrote 0 bytes
    `ERROR(("#4: CMD -> CMDR write length test FAILED"));
  end
  if (cmdr_fifo_data[23:20] != 4'd6) begin
    `ERROR(("#4: CMD -> CMDR NACK_RESP check FAILED"));
  end

  // Mask CMDR interrupt
  i3c_controller.set_irq_mask(
    .daa_pending(1'b0),
    .ibi_pending(1'b0),
    .cmdr_pending(1'b0),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));
  // Clear all pending IRQs
  i3c_controller.set_irq_pending(irq_pending);
  // Clear any sdi data from the cmd
  while(`DUT_I3C_REGMAP.i_sdi_fifo.m_axis_level) begin
    i3c_controller.read_sdi_fifo(sdi_fifo_data);
  end

  `INFO(("Private Transfer I2C Ended"), ADI_VERBOSITY_LOW);
endtask

//---------------------------------------------------------------------------
// IBI I3C Test
//---------------------------------------------------------------------------
bit   [31:0]  ibi_fifo_data = 0;

task ibi_i3c_test();
  set_auto_ack(0);

  `INFO(("IBI I3C Test Started"), ADI_VERBOSITY_LOW);

  // Unask IBI, CMDR interrupt
  i3c_controller.set_irq_mask(
    .daa_pending(1'b0),
    .ibi_pending(1'b1),
    .cmdr_pending(1'b1),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));

  // Listen & Enable IBI
  i3c_controller.configure_ibi(
    .listen(1'b1),
    .enable(1'b1));

  // Test #1, peripheral does IBI request by pulling SDA low
  // Expected result: the controller accepts the IBI by driving SCL,
  // obtains the DA and MDB from the IBI.

  `INFO(("IBI I3C Test #1"), ADI_VERBOSITY_LOW);
  write_ibi_da(DEVICE_DA1);

  @(posedge i3c_irq);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_IBI_PENDING);
  i3c_controller.read_ibi_fifo(ibi_fifo_data);
  print_ibi(ibi_fifo_data);
  if (ibi_fifo_data[23:17] != DEVICE_DA1) begin
    `FATAL(("Wrong IBI DA"));
  end

  // Test #2, peripheral does an IBI request by sending its DA during broadcast
  // address.
  // Expected result: the controller retrieves the DA and MDB from the IBI,
  // and continues the cmd transfer after resolving the IBI request.

  `INFO(("IBI I3C Test #2"), ADI_VERBOSITY_LOW);
  // Write SDO payload
  i3c_controller.write_sdo_fifo_data_32_bit(32'hDEAD_BEEF);

  // Write CMD instruction
  i3c_controller.set_cmd_fifo(I3C_CMD_1);

  wait (`DUT_I3C_BIT_MOD.nop == 0);
  // Write DA during low during broadcast address
  write_ibi_da(DEVICE_DA1);
  wait (`DUT_I3C_WORD.st == `CMDW_IBI_MDB);
  wait (`DUT_I3C_WORD.st == `CMDW_SR);
  // Enable ACK during the cmd transfer
  set_auto_ack(1);
  wait (i3c_irq);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_IBI_PENDING);
  i3c_controller.read_ibi_fifo(ibi_fifo_data);
  print_ibi (ibi_fifo_data);
  if (ibi_fifo_data[23:17] != DEVICE_DA1) begin
    `FATAL(("Wrong IBI DA"));
  end

  wait (i3c_irq); // cmdr_irq
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);
  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[19:8] != I3C_CMD_1[19:8]) begin
    `FATAL(("CMD transfer after resolving IBI FAILED"));
  end

  // Test #3, peripheral does IBI request by pulling SDA low,
  // but the DA is unkown.
  // Expected result: the controller rejects the IBI by NACKIng the,
  // request. No ibi is written to the FIFO.

  `INFO(("IBI I3C Test #3"), ADI_VERBOSITY_LOW);
  set_auto_ack(0);
  write_ibi_da(START_DA);

  #10000ns;
  if (`DUT_I3C_REGMAP.ibi_fifo_valid) begin
    `FATAL(("IBI should not have thrown IBI"));
  end

  // Test #4, peripheral does an IBI request by sending its DA during broadcast
  // address, but the DA is unknown
  // Expected result: the controller rejects the IBI by NACKIng the,
  // request. No ibi is written to the FIFO. Then continue the request
  // after resolving the IBI request.

  #12000ns;
  `INFO(("IBI I3C Test #4"), ADI_VERBOSITY_LOW);
  // Write SDO payload
  i3c_controller.write_sdo_fifo_data_32_bit(32'hDEAD_BEEF);

  // Write CMD instruction
  i3c_controller.set_cmd_fifo(I3C_CMD_1);

  wait (`DUT_I3C_BIT_MOD.nop == 0);
  // Write DA during low during broadcast address
  write_ibi_da(START_DA-1);
  // Enable ACK during the cmd transfer
  set_auto_ack(1);
  @(posedge i3c_irq);
  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);
  print_cmdr (cmdr_fifo_data);
  if (cmdr_fifo_data[19:8] != I3C_CMD_1[19:8]) begin
    `FATAL(("CMD transfer after resolving IBI FAILED"));
  end
  if (`DUT_I3C_REGMAP.ibi_fifo_valid) begin
    `FATAL(("IBI should not throwed IBI"));
  end

  // Test #5, peripheral does IBI request by pulling SDA low, DA is known but
  // BCR[2] is Low (no following MDB)
  // Expected result: the controller accepts the IBI by driving SCL,
  // ACKs the IBI and follows with a Stop.

  #12000ns;
  `INFO(("IBI I3C Test #5"), ADI_VERBOSITY_LOW);
  set_auto_ack(0);
  write_ibi_da(DEVICE_DA1+1);

  wait (i3c_irq);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_IBI_PENDING);
  i3c_controller.read_ibi_fifo(ibi_fifo_data);
  print_ibi(ibi_fifo_data);
  if (ibi_fifo_data[23:17] != DEVICE_DA1+1) begin
    `FATAL(("Wrong IBI DA"));
  end

  // Test #6, peripheral does IBI request by pulling SDA low, but
  // IBI is disabled while listening to them.
  // Expected result: the controller rejects the IBI by NACKIng the,
  // request. No ibi is written to the FIFO.

  // Listen & Disable IBI
  i3c_controller.configure_ibi(
    .listen(1'b1),
    .enable(1'b0));

  #12000ns;
  `INFO(("IBI I3C Test #6"), ADI_VERBOSITY_LOW);
  set_auto_ack(0);
  write_ibi_da(DEVICE_DA1+1);

  #10000ns;
  if (`DUT_I3C_REGMAP.ibi_fifo_valid) begin
    `FATAL(("IBI should not have thrown IBI"));
  end

  // Test #7, peripheral does IBI request by pulling SDA low right after a
  // transfer, before the bus available condition, and a TRP is queued.
  // Expected result: the controller serves the IBI first, then yields the TRP.

  // Listen & Enable IBI
  i3c_controller.configure_ibi(
    .listen(1'b1),
    .enable(1'b1));

  #12000ns;
  `INFO(("IBI I3C Test #7"), ADI_VERBOSITY_LOW);
  set_auto_ack(1);
  i3c_controller.write_sdo_fifo_data_32_bit(32'hDEAD_BEEF);
  i3c_controller.set_cmd_fifo(I3C_CMD_1);
  // The pattern type (command 1) is queued with the IBI request.
  i3c_controller.set_cmd_fifo(I3C_CMD_PATTERN);
  `WAIT (`STOP, 1000000);
  `WAIT (`DUT_I3C_BIT_MOD.nop == 1'b1, 1000000);
  set_auto_ack(0);
  fork
    write_ibi_da(DEVICE_DA1+1);
    i3c_controller.set_cmd_fifo(I3C_PATTERN_TRP);
    begin
      wait (`DUT_I3C_FRAMING.ibi_requested_auto == 1'b1);
      if (!`DUT_I3C_FRAMING.cmdp_valid || !`DUT_I3C_FRAMING.cmdp_trp) begin
        `FATAL(("TRP was not pending when the IBI was served"));
      end
    end
  join
  check_pattern(1'b0, 1'b0);

  // The IBI is served before the TRP.
  if (!`DUT_I3C_REGMAP.ibi_fifo_valid) begin
    `FATAL(("IBI was not served before the TRP"));
  end
  i3c_controller.read_ibi_fifo(ibi_fifo_data);
  print_ibi(ibi_fifo_data);
  if (ibi_fifo_data[23:17] != DEVICE_DA1+1) begin
    `FATAL(("Wrong IBI DA"));
  end
  for (int i = 0; i < 2; i++) begin
    `WAIT (`DUT_I3C_REGMAP.cmdr_fifo_valid == 1'b1, 1000000);
    i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
    print_cmdr (cmdr_fifo_data);
    if (cmdr_fifo_data[23:20] != 0 ||
        cmdr_fifo_data[19:8] != (i ? 0 : I3C_CMD_1[19:8])) begin
      `FATAL(("CMD/TRP receipt %0d after resolving IBI FAILED", i));
    end
  end
  i3c_controller.set_irq_pending((1'b1 << `I3C_REGMAP_IRQ_IBI_PENDING) |
                                 (1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING));

  set_auto_ack(1);

  // Clear any sdi data from the cmd
  while(`DUT_I3C_REGMAP.i_sdi_fifo.m_axis_level) begin
    i3c_controller.read_sdi_fifo(sdi_fifo_data);
  end
  // Mask IBI and CMDR interrupt
  i3c_controller.set_irq_mask(
    .daa_pending(1'b0),
    .ibi_pending(1'b0),
    .cmdr_pending(1'b0),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));

  `INFO(("IBI I3C Test Done"), ADI_VERBOSITY_LOW);
endtask

//---------------------------------------------------------------------------
// DAA I3C Test
//---------------------------------------------------------------------------
task daa_i3c_test();
  `INFO(("DAA I3C Started"), ADI_VERBOSITY_LOW);

  // Unmask the CMDR and DAA interrupt
  i3c_controller.set_irq_mask(
    .daa_pending(1'b1),
    .ibi_pending(1'b0),
    .cmdr_pending(1'b1),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));

  if (`DUT_I3C_REGMAP.i_sdi_fifo.m_axis_level) begin
    `FATAL(("SDI FIFO must be empty for the DAA procedure"));
  end

  set_auto_ack(1);
  // Disable IBI
  i3c_controller.configure_ibi(
    .listen(1'b0),
    .enable(1'b0));

  // Test #1, controller does the DAA until no peripherals ACKs or there is
  // no slots left.
  // Note: this is a long procedure that must occur in open-drain mode.

  // Write CMD instruction
  i3c_controller.set_cmd_fifo(I3C_CCC_CMD_ENTDAA);
  i3c_controller.set_cmd_fifo(I3C_CCC_ENTDAA);
  `WAIT (`DUT_I3C_FRAMING.st == `CMDW_START, 10000);

  write_daa(DEVICE_PID_BCR_DCR);

  wait (i3c_irq);
  `INFO(("GOT DAA IRQ"), ADI_VERBOSITY_LOW);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_DAA_PENDING);
  // Assert 2x32-bit in SDI FIFO (PID+BCR+DCR)
  if (`DUT_I3C_REGMAP.i_sdi_fifo.m_axis_level != 2) begin
    `FATAL(("Wrong SDI FIFO level"));
  end
  i3c_controller.read_sdi_fifo(sdi_fifo_data);
  i3c_controller.read_sdi_fifo(sdi_fifo_data);
  if (`DUT_I3C_REGMAP.up_irq_pending[`I3C_REGMAP_IRQ_DAA_PENDING]) begin
    `FATAL(("DAA IRQ should have been cleared"));
  end
  `INFO(("Writing DA 1"), ADI_VERBOSITY_LOW);
  i3c_controller.write_sdo_fifo_data_4_byte(
    .data0({DEVICE_DA1, ~^DEVICE_DA1[6:0]}),
    .data1(8'h0),
    .data2(8'h0),
    .data3(8'h0));

  // Write DEV_CHAR_2 all Low for the second peripheral,
  // so BCR[2] is Low (used in the ibi_i3c_test).
  wait (`DUT_I3C_WORD.st == `CMDW_DAA_DEV_CHAR);
  dev_char_state <= 1'b0;
  @(posedge i3c_irq);
  #10000ns
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_DAA_PENDING);
  // Assert 2x32-bit in SDI FIFO (PID+BCR+DCR)
  if (`DUT_I3C_REGMAP.i_sdi_fifo.m_axis_level != 2) begin
    `FATAL(("Wrong SDI FIFO level"));
  end
  dev_char_state <= 1'b1;
  i3c_controller.read_sdi_fifo(sdi_fifo_data);
  i3c_controller.read_sdi_fifo(sdi_fifo_data);

  `INFO(("Writing DA 2"), ADI_VERBOSITY_LOW);
  i3c_controller.write_sdo_fifo_data_4_byte(
    .data0({DEVICE_DA2, ~^DEVICE_DA2[6:0]}),
    .data1(8'h0),
    .data2(8'h0),
    .data3(8'h0));
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_DAA_PENDING);

  // Wait next 7E_W1, do not ACK to exit DAA (no other dev on bus needs addr)
  `WAIT (`DUT_I3C_WORD.st == `CMDW_BCAST_7E_W1, 100000);
  set_auto_ack(0);
  @(posedge i3c_irq);
  i3c_controller.set_irq_pending(1'b1 << `I3C_REGMAP_IRQ_CMDR_PENDING);
  i3c_controller.get_cmdr_fifo(cmdr_fifo_data);
  print_cmdr (cmdr_fifo_data);

  // Mask the DAA interrupt
  i3c_controller.set_irq_mask(
    .daa_pending(1'b0),
    .ibi_pending(1'b0),
    .cmdr_pending(1'b1),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));

  `INFO(("DAA I3C Test Done"), ADI_VERBOSITY_LOW);
endtask

//---------------------------------------------------------------------------
// Device Characteristics I3C Test
//---------------------------------------------------------------------------
// NOTE: in a software implementation, DEV_CHAR is written after the DAA, with
// information from the acquired BCR.
bit [3:0]  dev_char_0 = 4'b1110;
bit [3:0]  dev_char_1 = 4'b0010;
bit [3:0]  dev_char_2 = 4'b0011;
bit [3:0]  dev_char_3 = 4'b0011;
bit [31:0] dev_char_data = 0;

task dev_char_i3c_test();
  `INFO(("Device Characteristics I3C Test Started"), ADI_VERBOSITY_LOW);
  // Write DEV_CHAR of four devices
  i3c_controller.set_dev_char(
    .addr(DEVICE_DA1),
    .wen(1'b1),
    .has_ibi_mdb(dev_char_0[3]),
    .is_ibi_capable(dev_char_0[2]),
    .is_attached(dev_char_0[1]),
    .is_i2c(dev_char_0[0]));
  i3c_controller.set_dev_char(
    .addr(DEVICE_DA2),
    .wen(1'b1),
    .has_ibi_mdb(dev_char_1[3]),
    .is_ibi_capable(dev_char_1[2]),
    .is_attached(dev_char_1[1]),
    .is_i2c(dev_char_1[0]));
  i3c_controller.set_dev_char(
    .addr(DEVICE_SA1),
    .wen(1'b1),
    .has_ibi_mdb(dev_char_2[3]),
    .is_ibi_capable(dev_char_2[2]),
    .is_attached(dev_char_2[1]),
    .is_i2c(dev_char_2[0]));
  i3c_controller.set_dev_char(
    .addr(DEVICE_SA2),
    .wen(1'b1),
    .has_ibi_mdb(dev_char_3[3]),
    .is_ibi_capable(dev_char_3[2]),
    .is_attached(dev_char_3[1]),
    .is_i2c(dev_char_3[0]));

  // Read first and check value
  i3c_controller.set_dev_char(
    .addr(DEVICE_DA1),
    .wen(1'b0),
    .has_ibi_mdb(1'b0),
    .is_ibi_capable(1'b0),
    .is_attached(1'b0),
    .is_i2c(1'b0));
  i3c_controller.read_dev_char(dev_char_data);
  `INFO(("[%t] Got DEV_CHAR_0 %h", $time, dev_char_data), ADI_VERBOSITY_LOW);
  if (dev_char_data[3:0] != dev_char_0 || dev_char_data[15:9] != DEVICE_DA1) begin
    `FATAL(("DEV_CHAR_0 FAILED"));
  end
  // Read second and check value
  i3c_controller.set_dev_char(
    .addr(DEVICE_DA2),
    .wen(1'b0),
    .has_ibi_mdb(1'b0),
    .is_ibi_capable(1'b0),
    .is_attached(1'b0),
    .is_i2c(1'b0));
  i3c_controller.read_dev_char(dev_char_data);
  `INFO(("[%t] Got DEV_CHAR_0 %h", $time, dev_char_data), ADI_VERBOSITY_LOW);
  if (dev_char_data[3:0] != dev_char_1 || dev_char_data[15:9] != DEVICE_DA2) begin
    `FATAL(("DEV_CHAR_0 FAILED"));
  end

  `INFO(("Device Characteristics I3C Test Done"), ADI_VERBOSITY_LOW);
endtask

//---------------------------------------------------------------------------
// Offload I3C Test
//---------------------------------------------------------------------------
task offload_i3c_test();
  // Test #1, controller does offload transfer
  // The commands and SDO payloads are stored into a dual access block ram,
  // consumed cyclically by the core.
  // After the slots are written to, the length of commands are written
  // (so the core knows the number of slots used), and enter offload mode.

  #10000ns;

  // Mask all interrupts
  i3c_controller.set_irq_mask(
    .daa_pending(1'b0),
    .ibi_pending(1'b0),
    .cmdr_pending(1'b0),
    .ibi_almost_full(1'b0),
    .sdi_almost_full(1'b0),
    .sdo_almost_empty(1'b0),
    .cmdr_almost_full(1'b0),
    .cmd_almost_empty(1'b0));

  `INFO(("Offload I3C Test Started"), ADI_VERBOSITY_LOW);

  offload_trigger_l = 1'b0;

  // Write SDO payload
  i3c_controller.write_offload_sdo(
    .slot(4'h0),
    .data(32'hDEAD_BEEF));

  // Write CMD instruction
  i3c_controller.write_offload_cmd(
    .slot(4'h0),
    .data(I3C_CMD_1));
  i3c_controller.write_offload_cmd(
    .slot(4'h1),
    .data(I3C_CMD_3));

  // Set offload length and enter offload mode
  i3c_controller.set_ops(
    .status_nop(1'b0),
    .speed_grade(2'b11),
    .offload_length(4'd2),
    .mode(1'b1));

  set_auto_ack(1);
  offload_trigger_l = 1'b1;
  #10ns offload_trigger_l = 1'b0;

  // Wait 2 offload_sdi_valid, that means, the 5 bytes from I3C_CMD_3
  repeat (2) @(posedge offload_sdi_valid);

  #200ns;
  offload_trigger_l = 1'b1;
  #10ns offload_trigger_l = 1'b0;

  repeat (2) @(posedge offload_sdi_valid);

  #200ns;

  // Exit offload mode
  i3c_controller.set_ops(
    .status_nop(1'b0),
    .speed_grade(2'b00),
    .offload_length(4'd0),
    .mode(1'b0));
  offload_trigger_l = 1'b1;
  #10ns offload_trigger_l = 1'b0;

  `INFO(("Offload I3C Test Done"), ADI_VERBOSITY_LOW);
endtask

endprogram
