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

// AD9910 parallel-interface (PAR_IF) data-path testbench.
//
// Path under test: DDR (VIP mem) -> TX axi_dmac (MM->AXI-Stream) -> axi_ad9910
// s_axis -> async FIFO -> parallel output db_o[15:0] / tx_enable, with f_o[1:0]
// driven statically from the F_CFG register.
//
// The IP has no transfer-status register (the old 0x44/0x45 debug counters were
// removed in the PWM rework), so every transfer is verified by capturing db_o on
// tx_enable at the pd_clk output boundary - a black-box monitor - rather than by
// polling a count. The transfer engine emits exactly ONE 16-bit word per trigger;
// there is no "words per config" concept anymore.
//
// Width note: the TX DMA is configured SRC=32 / DEST=16 (see cfgs/cfg2_par_if.tcl),
// so each 32-bit DDR word is unpacked into two 16-bit stream beats. ddr_write_samples
// owns that packing and TC2 pins the byte/endianness mapping empirically; every data
// check is expressed in 16-bit samples and so is independent of the packing detail.

`include "utils.svh"
`include "axi_definitions.svh"

import logger_pkg::*;
import adi_datatypes_pkg::*;
import adi_axi_agent_pkg::*;
import axi_vip_pkg::*;
import test_harness_env_pkg::*;
import watchdog_pkg::*;
import ad9910_api_pkg::*;
import dmac_api_pkg::*;
import io_vip_if_base_pkg::*;

import `PKGIFY(test_harness, mng_axi_vip)::*;
import `PKGIFY(test_harness, ddr_axi_vip)::*;

program test_program_par_if;

  timeunit 1ns;
  timeprecision 1ps;

  // Register offsets and field positions come from adi_regmap_ad9910_pkg and are
  // reached through ad9910_api - this test holds none of its own.

  // --------------------------
  // Timing constants (timeunit is 1ns, so these are nanoseconds)
  // --------------------------
  // Clock-domain crossing, in cycles of the clocks involved. Every control
  // register reaches pd_clk through i_xfer_cntrl_pd, an up_xfer_cntrl
  // (axi_ad9910_reg.v:409). Its up_clk side latches a new value only when a
  // free-running 6-bit counter reads 1 (common/up_xfer_cntrl.v:96), so a write
  // can wait a whole 64-cycle window there; the pd_clk side then takes it on the
  // 3rd edge of its toggle synchroniser. Counting edges of both clocks keeps the
  // waits correct whatever the two frequencies are, provided the previous
  // transfer's handshake (4 pd_clk + 3 up_clk) fits inside one window - true
  // while pd_clk is faster than up_clk/15.
  localparam int unsigned XFER_WINDOW_UP_CLK = 64;
  localparam int unsigned XFER_SYNC_D_CLK    = 3;
  // pd_clk cycles for the interface to act on a value once it has landed: the
  // util_ext_sync edge detect, the f_o output register and the transfer engine.
  localparam int unsigned PD_CONSUMER_PD_CLK = 4;
  // ad_rst releases its reset 5 destination-clock edges after rst_async falls
  // (common/ad_rst.v).
  localparam int unsigned RST_SYNC_D_CLK     = 5;
  // util_ext_sync samples sync_in through two flops; holding it for 2 pd_clk
  // edges guarantees at least one of them sees it high.
  localparam int unsigned EXT_SYNC_PULSE_PD_CLK = 2;

  // up_clock_mon counts d_clk edges over a free-running 16-bit up_clk window,
  // so a clock at f reads 65536 * f / f_up. pd_clk_vip runs at 250 MHz
  // (system_bd.tcl) and up_clk at 100 MHz (sys_clk_vip,
  // test_harness_system_bd.tcl), giving 163840.
  //
  // The first count captured after the core reset release is partial: while
  // the core reset holds the d_clk side, the window counter free-runs, so the
  // first window is cut short wherever that counter next wraps. Only the
  // second capture covers a full window. Captures are one window plus the
  // run/capture handshake apart (measured: 65540 up_clk), so a full-window
  // count is certain two such periods after the release. The handshake
  // allowance of 16 up_clk covers the synchronisers in both directions.
  localparam int unsigned CLK_MON_WINDOW_UP_CLK    = 65536;
  localparam int unsigned CLK_MON_HANDSHAKE_UP_CLK = 16;
  localparam int unsigned UP_CLK_MHZ               = 100;
  localparam int unsigned PD_CLK_MHZ               = 250;
  localparam int unsigned CLK_MON_EXPECTED         = CLK_MON_WINDOW_UP_CLK * PD_CLK_MHZ / UP_CLK_MHZ;
  // The window is a whole number of 250 MHz cycles, so the count is exact in
  // simulation (measured: 163840). The +/-1 allows for the start and stop
  // synchronisers landing on adjacent d_clk edges if the clock phases move.
  localparam int unsigned CLK_MON_TOLERANCE        = 1;

  // wait_tx_idle's watchdog timer. Draining a full 16-entry FIFO at the slowest
  // rate used here (200, i.e. a 201-cycle period) takes 16*201 pd_clk = 12.9 us
  // at 250 MHz, so it only ever expires - fatally - if the output is genuinely
  // stuck.
  localparam int unsigned TX_IDLE_TIMEOUT_NS = 50000;

  // DDR source base for the DMA. The generated DDR_BASE macro expands to the bare
  // decimal 2147483648 (0x8000_0000), which overflows a 32-bit *signed* integer
  // literal - Vivado warns "overflow of 32 bit signed integer" wherever it is used
  // (e.g. the ddr_write_samples / start_dma_samples call sites). A sized unsigned
  // hex constant of the same value is warning-clean.
  localparam bit [31:0] DDR_BASE = 32'h8000_0000;

  // --------------------------
  // Test environment
  // --------------------------
  test_harness_env base_env;
  adi_axi_master_agent #(`AXI_VIP_PARAMS(test_harness, mng_axi_vip)) mng;
  adi_axi_slave_mem_agent #(`AXI_VIP_PARAMS(test_harness, ddr_axi_vip)) ddr;
  dmac_api tx_dma;

  // All axi_ad9910 register access goes through this API (coding_guidelines
  // I3/I4); register offsets and field positions live in adi_regmap_ad9910_pkg.
  ad9910_api ad9910;

  // K4: the simulation randomization state is reported at the very start, so a
  // failing run can be reproduced exactly. This and "Testbench done!" are the
  // only ADI_VERBOSITY_NONE messages here - everything else is LOW and so is
  // silent at the NONE threshold (coding_guidelines F5).
  process current_process;
  string  current_process_random_state;
  int        current_test = 0;   // waveform navigation aid

  // up_clk edges since the core reset was released, for the clock monitor.
  int unsigned up_clk_since_reset = 0;

  // --------------------------
  // Device-side pins, through the IO VIPs
  // --------------------------
  // The DUT's pins connect only to IO VIPs in the block design. Each VIP's
  // interface handle is resolved once, in connect_io_vips(), so the
  // hierarchical paths appear in one place only and every io_vip_if_base
  // method is available on every pin through its handle.
  //
  // The SLAVE VIPs sample through a clocking block, so after a pd_clk edge
  // get_io() returns the value from just before that edge. The MASTER VIPs
  // drive on a pd_clk or sync_clk edge.
  io_vip_if_base db_o_vif;
  io_vip_if_base tx_enable_vif;
  io_vip_if_base f_o_vif;
  io_vip_if_base ext_sync_vif;
  io_vip_if_base drover_vif;
  io_vip_if_base ram_swp_ovr_vif;

  function automatic void connect_io_vips();
    db_o_vif        = `TH.`DB_O_VIP.inst.inst.IF.vif;
    tx_enable_vif   = `TH.`TX_ENABLE_VIP.inst.inst.IF.vif;
    f_o_vif         = `TH.`F_O_VIP.inst.inst.IF.vif;
    ext_sync_vif    = `TH.`EXT_SYNC_VIP.inst.inst.IF.vif;
    drover_vif      = `TH.`DROVER_VIP.inst.inst.IF.vif;
    ram_swp_ovr_vif = `TH.`RAM_SWP_OVR_VIP.inst.inst.IF.vif;
  endfunction

  // get_io() returns 1024 bits, zero-extended; these getters take the pin's
  // own width. They slice through a local rather than size-casting the call,
  // e.g. 16'(db_o_vif.get_io()): xsim 2025.1 miscompiles that cast (seen in
  // the DRG test, where it crashes xelab at one site and returns wrong values
  // at others).
  function automatic logic [15:0] get_db_o();
    logic [1023:0] v = db_o_vif.get_io();
    return v[15:0];
  endfunction

  function automatic logic get_tx_enable();
    logic [1023:0] v = tx_enable_vif.get_io();
    return v[0];
  endfunction

  function automatic logic [1:0] get_f_o();
    logic [1023:0] v = f_o_vif.get_io();
    return v[1:0];
  endfunction


  // --------------------------
  // DDR backdoor helpers
  // --------------------------
  task ddr_write_word(input [31:0] addr, input [31:0] data);
    base_env.ddr.slave_sequencer.BackdoorWrite32(
      .addr(xil_axi_uint'(addr)),
      .data(data),
      .strb(4'hF));
  endtask

  // Pack an array of 16-bit samples into DDR, two per 32-bit word. The DMA
  // (SRC=32/DEST=16) unpacks each 32-bit word into two 16-bit beats; AXI is
  // little-endian, so the low half is emitted first. This helper owns the
  // packing - if TC2 shows the mapping is reversed, flipping {hi,lo} here fixes
  // every data test at once.
  task automatic ddr_write_samples(input [31:0] base_addr, input logic [15:0] s[]);
    int unsigned nwords;
    logic [15:0] lo, hi;
    nwords = $ceil(s.size() / 2.0);
    for (int i = 0; i < nwords; i++) begin
      lo = s[2*i];
      hi = ((2*i + 1) < s.size()) ? s[2*i + 1] : 16'h0;
      ddr_write_word(.addr(base_addr + i*4), .data({hi, lo}));
    end
  endtask

  // --------------------------
  // db_o / tx_enable output monitor
  // --------------------------
  // tx_enable marks one valid db_o word per pd_clk, so capturing db_o whenever
  // tx_enable is high yields one entry per emitted sample - the only way to
  // observe transfers now that the debug counters are gone.
  adi_fifo #(logic [15:0]) captured;
  bit          db_o_monitor_enabled = 0;

  // Forked from the main block once connect_io_vips() has run.
  task automatic db_o_monitor();
    forever begin
      wait_pd_clk(.n(1));
      if (db_o_monitor_enabled && get_tx_enable()) begin
        void'(captured.push(.data(get_db_o())));
      end
    end
  endtask

  task enable_db_o_monitor();
    captured.clear();
    db_o_monitor_enabled = 1;
  endtask

  task disable_db_o_monitor();
    db_o_monitor_enabled = 0;
  endtask

  // Poll the capture queue until it holds `target` samples. A watchdog bounds
  // the wait: if the samples have not all arrived within `timeout_us`, it
  // ends the run fatally - a stalled transfer leaves residue in the FIFO that
  // would corrupt every later TC anyway. Replaces the old wait-on-debug-counter
  // polling.
  //
  // Polls on pd_clk (4 ns) rather than in 1 us steps: the coarse poll overshot
  // the true completion by up to 1 us on every call, which both padded the run
  // and quantized TC6's transfer-time measurement.
  task automatic wait_captures(input int unsigned target, input int unsigned timeout_us);
    watchdog capture_wd;
    capture_wd = new(
      .name("wait_captures watchdog"),
      .timer(timeout_us * 1000),
      .message($sformatf("fewer than %0d samples after %0d us", target, timeout_us)));
    capture_wd.start();
    while (captured.size() < target) begin
      wait_pd_clk(.n(1));
    end
    capture_wd.stop();
  endtask

  // Number of consecutive idle pd_clk cycles that mean "the output has stopped".
  // It must exceed one full update interval, or the gap *between* two words of the
  // same transfer would read as idle.
  //
  // PAR_UPDATE_RATE is a down-counter reload, not a frequency: transfer_rate_cnt
  // walks R -> 0 and transfer_init pulses on the cycle it reads 0
  // (axi_ad9910_if.v:288-296), so the emission period is R+1 pd_clk cycles and a
  // larger R is SLOWER. R=0 is therefore the fastest setting (a word every
  // pd_clk), not "off". The +64 clears the R+1 gap with 63 cycles of margin and
  // gives rate 0 a floor of 64 cycles (256 ns at 250 MHz).
  function automatic int unsigned tx_idle_quiet(input [31:0] rate);
    return rate + 64;
  endfunction

  // Wait until tx_enable has been low for `quiet` consecutive pd_clk cycles.
  //
  // This replaces the fixed drain/settle waits. Those were sized for rate 0 (a
  // word per pd_clk) and so were both far too long there and, in principle, too
  // short at slow rates - at rate 200 a single word takes 200 pd_clk, so a 2 us
  // drain covers only ~2 words of a possible 16-entry residual. Gating on the
  // DUT's own output scales correctly at every rate and costs only what the
  // drain actually needs.
  task automatic wait_tx_idle(input [31:0] rate);
    int unsigned quiet, run;
    watchdog     idle_wd;
    quiet = tx_idle_quiet(.rate(rate));
    run   = 0;
    idle_wd = new(
      .name("wait_tx_idle watchdog"),
      .timer(TX_IDLE_TIMEOUT_NS),
      .message($sformatf("output still active after %0d ns (rate=%0d)", TX_IDLE_TIMEOUT_NS, rate)));
    idle_wd.start();
    while (run < quiet) begin
      wait_pd_clk(.n(1));
      run = get_tx_enable() ? 0 : (run + 1);
    end
    idle_wd.stop();
  endtask

  // --------------------------
  // Clock-domain crossing waits
  // --------------------------
  // pd_clk edges are waited for through an IO VIP on that clock, not through
  // the clock VIP's path: wait_posedge_clk() waits on the same clocking block
  // get_io() samples through, so a read that follows it returns the value
  // sampled at that edge. Any VIP on pd_clk would do.
  task automatic wait_pd_clk(input int unsigned n);
    repeat (n) db_o_vif.wait_posedge_clk();
  endtask

  task automatic wait_up_clk(input int unsigned n);
    repeat (n) @(posedge `TH.`SYS_CLK.clk_out);
  endtask

  // Wait until the last register write has taken effect in the pd_clk domain.
  task automatic wait_up_to_pd_xfer();
    wait_up_clk(.n(XFER_WINDOW_UP_CLK));
    wait_pd_clk(.n(XFER_SYNC_D_CLK + PD_CONSUMER_PD_CLK));
  endtask

  // Wait until a RESET_CTRL release has propagated into the pd_clk domain.
  task automatic wait_pd_reset_release();
    wait_pd_clk(.n(RST_SYNC_D_CLK));
  endtask

  // --------------------------
  // TX DMA + interface control
  // --------------------------
  // Start a TX DMA of `nsamples` 16-bit samples from DDR (2 bytes each, packed
  // two per 32-bit source word, so the byte length is nsamples*2; X_LENGTH is
  // programmed as that minus one).
  task automatic start_dma_samples(input [31:0] src_addr, input int unsigned nsamples);
    tx_dma.set_flags(
      .cyclic(1'b0),
      .tlast(1'b0),
      .partial_reporting_en(1'b0));
    tx_dma.set_src_addr(.xfer_addr(src_addr));
    tx_dma.set_lengths(.xfer_length_x(nsamples * 2 - 1), .xfer_length_y(0));
    tx_dma.transfer_start();
  endtask

  // Enable the parallel interface at the given internal update rate (0 = fastest,
  // one word per pd_clk). trig_mode 0 = internal rate counter, 1 = external ext_sync.
  task automatic enable_par_if(input [31:0] update_rate, input bit trig_mode = 0);
    ad9910.set_par_update_rate(.par_update_rate(update_rate));
    ad9910.set_update_ctrl(.transfer_trig_mode(trig_mode),
                           .enable_p_if(1'b1),
                           .load_new_rate(1'b1));
    wait_up_to_pd_xfer();
  endtask

  task automatic disable_par_if();
    ad9910.set_update_ctrl(.transfer_trig_mode(1'b0),
                           .enable_p_if(1'b0),
                           .load_new_rate(1'b0));
    wait_up_to_pd_xfer();
  endtask

  // Run one internal-rate transfer with clean separation from any prior one:
  // enable the interface and let any residual drain with the monitor OFF, then
  // clear the monitor and push the fresh DMA so the capture starts empty. The
  // trailing idle wait lets the transfer fully finish before the interface is
  // disabled, so nothing is left in the FIFO for the next transfer. Leaves the
  // fresh samples in `captured`.
  //
  // Both separation waits are gated on tx_enable going quiet rather than on a
  // fixed delay - see wait_tx_idle for why. Skipping either side is what produced
  // the 18-sample offset seen while this suite was being brought up.
  task automatic run_transfer(input [31:0] src, input int unsigned nsamples,
                              input [31:0] rate, input int unsigned timeout_us);
    enable_par_if(.update_rate(rate));
    wait_tx_idle(.rate(rate));   // drain any residual from a prior transfer (monitor off)
    enable_db_o_monitor(); // clear and begin capturing the fresh transfer
    start_dma_samples(.src_addr(src), .nsamples(nsamples));
    wait_captures(.target(nsamples), .timeout_us(timeout_us));
    wait_tx_idle(.rate(rate));   // let the transfer fully finish before disabling
    disable_db_o_monitor();
    disable_par_if();
    `INFO(("  (%0d samples captured)", captured.size()), ADI_VERBOSITY_LOW);
  endtask

  // --------------------------
  // Stream comparison
  // --------------------------
  // Compare the captured samples against an expected array (order, value and
  // count). wait_captures returns as soon as enough samples have arrived, so
  // extra words emitted after them are only caught by the exact count here.
  // With fatal set, a failure ends the run once the individual mismatches have
  // been reported - for a check every later data test depends on.
  task automatic check_stream(input logic [15:0] expected[], input string label,
                              input bit fatal = 0);
    int unsigned mism;
    mism = 0;
    if (captured.size() != expected.size()) begin
      `ERROR(("  %s: captured %0d samples, expected %0d", label, captured.size(), expected.size()));
      if (captured.size() < expected.size()) begin
        if (fatal) begin
          `FATAL(("  %s failed; the later data checks depend on it", label));
        end
        return;
      end
    end
    foreach (expected[i]) begin
      if (captured.get(.index(i)) !== expected[i]) begin
        if (mism < 10) begin
          `ERROR(("  %s: sample %0d = 0x%04x, expected 0x%04x",
                  label, i, captured.get(.index(i)), expected[i]));
        end
        mism++;
      end
    end
    if (mism == 0) begin
      `INFO(("  %s: %0d samples verified - PASSED", label, expected.size()),
            ADI_VERBOSITY_LOW);
    end else begin
      `ERROR(("  %s: %0d mismatches", label, mism));
    end
    if (fatal && (mism != 0 || captured.size() != expected.size())) begin
      `FATAL(("  %s failed; the later data checks depend on it", label));
    end
  endtask

  // --------------------------
  // Ramp sample generation
  // --------------------------
  typedef enum logic [1:0] {
    RAMP_SAW_UP,
    RAMP_SAW_DOWN,
    RAMP_TRIANGLE
  } ramp_mode_e;

  // Build a 16-bit ramp into `s` (length n). Same sequence is written to DDR and
  // used as the expected stream, so the check is inherently consistent.
  task automatic build_ramp(output logic [15:0] s[],
                            input int unsigned n,
                            input logic [15:0] lo,
                            input logic [15:0] hi,
                            input int unsigned step,
                            input ramp_mode_e  mode);
    logic [15:0] v;
    bit          going_up;
    s = new[n];
    v        = (mode == RAMP_SAW_DOWN) ? hi : lo;
    going_up = (mode != RAMP_SAW_DOWN);
    for (int i = 0; i < n; i++) begin
      s[i] = v;
      if (going_up) begin
        if (hi - v < step[15:0]) begin
          if (mode == RAMP_TRIANGLE) begin
            v = hi;
            going_up = 0;
          end else begin
            v = lo;  // saw up wraps
          end
        end else begin
          v = v + step[15:0];
        end
      end else begin
        if (v - lo < step[15:0]) begin
          if (mode == RAMP_TRIANGLE) begin
            v = lo;
            going_up = 1;
          end else begin
            v = hi;  // saw down wraps
          end
        end else begin
          v = v - step[15:0];
        end
      end
    end
  endtask

  // ----------------------------------------
  // TC1: Register sanity
  // ----------------------------------------
  // sanity_test() verifies VERSION against its reset value and round-trips
  // SCRATCH. The PAR_IF registers are not read back here: the later TCs
  // program them and check the output. CONFIG.MEASURE_CLKS_EN and PD_CLK_COUNT
  // are checked in TC10, once the monitor holds a full-window count.
  task automatic register_sanity_test();
    current_test = 1;
    `INFO(("TC1: Register sanity"), ADI_VERBOSITY_LOW);

    ad9910.sanity_test();

    `INFO(("  Register sanity - PASSED"), ADI_VERBOSITY_LOW);
  endtask

  // ----------------------------------------
  // TC2: Single-word transfer + width mapping
  // ----------------------------------------
  // One 32-bit DDR word carrying two known 16-bit samples. Pins the SRC=32 ->
  // DEST=16 byte/endianness mapping that every later data test relies on.
  task automatic single_transfer_test();
    logic [15:0] samples[];

    current_test = 2;
    `INFO(("TC2: Single transfer + width mapping"), ADI_VERBOSITY_LOW);

    samples = '{16'h1111, 16'h2222};   // DDR word 0 = 0x2222_1111

    ddr_write_samples(.base_addr(DDR_BASE), .s(samples));
    run_transfer(
      .src(DDR_BASE),
      .nsamples(2),
      .rate(32'd100),
      .timeout_us(200));

    if (captured.size() >= 2) begin
      `INFO(("  captured = 0x%04x, 0x%04x (DDR word 0x2222_1111)",
             captured.get(.index(0)), captured.get(.index(1))), ADI_VERBOSITY_LOW);
    end
    check_stream(
      .expected(samples),
      .label("Single transfer / mapping"),
      .fatal(1));
  endtask

  // ----------------------------------------
  // TC3: Multi-word stream (in order)
  // ----------------------------------------
  // Several distinct samples streamed at the internal rate; all must appear in
  // order. Replaces the old "3 words per config packet" (the RTL now emits one
  // word per trigger, so a packet is just a stream).
  task automatic multi_word_stream_test();
    logic [15:0] samples[];

    current_test = 3;
    `INFO(("TC3: Multi-word stream"), ADI_VERBOSITY_LOW);

    samples = '{16'hAAAA, 16'hBBBB, 16'hCCCC, 16'hDDDD, 16'h0001, 16'hFFFE};

    ddr_write_samples(.base_addr(DDR_BASE), .s(samples));
    run_transfer(
      .src(DDR_BASE),
      .nsamples(samples.size()),
      .rate(32'd50),
      .timeout_us(200));
    check_stream(.expected(samples), .label("Multi-word stream"));
  endtask

  // ----------------------------------------
  // TC4: Continuous streaming
  // ----------------------------------------
  // A longer contiguous run at a fast rate; verifies sustained ordered delivery.
  task automatic continuous_streaming_test();
    localparam int N = 32;
    logic [15:0] samples[];

    current_test = 4;
    `INFO(("TC4: Continuous streaming"), ADI_VERBOSITY_LOW);

    samples = new[N];
    foreach (samples[i]) begin
      samples[i] = 16'h1000 + i[15:0];
    end

    ddr_write_samples(.base_addr(DDR_BASE), .s(samples));
    run_transfer(
      .src(DDR_BASE),
      .nsamples(N),
      .rate(32'd10),
      .timeout_us(500));
    check_stream(.expected(samples), .label("Continuous streaming"));
  endtask

  // ----------------------------------------
  // TC5: Backpressure (deeper than the FIFO)
  // ----------------------------------------
  // Transfer far more than the 16-entry FIFO at a slow drain rate, so the FIFO
  // fills and s_axis_tready backpressures the DMA. No sample may be lost.
  task automatic backpressure_test();
    localparam int N = 64;   // 4x FIFO depth
    logic [15:0] samples[];

    current_test = 5;
    `INFO(("TC5: Backpressure"), ADI_VERBOSITY_LOW);

    samples = new[N];
    foreach (samples[i]) begin
      samples[i] = 16'h5000 + i[15:0];
    end

    ddr_write_samples(.base_addr(DDR_BASE), .s(samples));
    // slow drain -> FIFO fills
    run_transfer(
      .src(DDR_BASE),
      .nsamples(N),
      .rate(32'd200),
      .timeout_us(2000));
    check_stream(.expected(samples), .label("Backpressure"));
  endtask

  // ----------------------------------------
  // TC6: Update-rate change
  // ----------------------------------------
  // Time a full N-sample transfer at a slow vs fast internal rate: the faster
  // rate must complete the same transfer at least ~2x quicker. Each transfer is
  // followed by wait_tx_idle, so both drain fully and TC7 starts with an empty
  // FIFO - its "nothing emitted before a trigger" check depends on that.
  task automatic update_rate_change_test();
    localparam int N = 128;
    logic [15:0] samples[];
    time t0, t_slow, t_fast;

    current_test = 6;
    `INFO(("TC6: Update-rate change"), ADI_VERBOSITY_LOW);

    samples = new[N];
    foreach (samples[i]) begin
      samples[i] = 16'h6000 + i[15:0];
    end

    ddr_write_samples(.base_addr(DDR_BASE), .s(samples));
    enable_par_if(.update_rate(32'd200));
    wait_tx_idle(.rate(32'd200)); enable_db_o_monitor();
    t0 = $time;
    start_dma_samples(.src_addr(DDR_BASE), .nsamples(N));
    wait_captures(.target(N), .timeout_us(4000));
    t_slow = $time - t0;
    wait_tx_idle(.rate(32'd200));   // full drain, so TC7 starts with an empty FIFO
    disable_db_o_monitor(); disable_par_if();

    ddr_write_samples(.base_addr(DDR_BASE), .s(samples));
    enable_par_if(.update_rate(32'd20));
    wait_tx_idle(.rate(32'd20)); enable_db_o_monitor();
    t0 = $time;
    start_dma_samples(.src_addr(DDR_BASE), .nsamples(N));
    wait_captures(.target(N), .timeout_us(4000));
    t_fast = $time - t0;
    wait_tx_idle(.rate(32'd20));
    disable_db_o_monitor(); disable_par_if();

    `INFO(("  %0d-sample transfer: slow(rate=200)=%0t fast(rate=20)=%0t",
           N, t_slow, t_fast), ADI_VERBOSITY_LOW);
    if (t_slow > (t_fast * 2)) begin
      `INFO(("  Faster rate transfers >2x quicker - PASSED"), ADI_VERBOSITY_LOW);
    end else begin
      `ERROR(("  Rate change ineffective: slow=%0t fast=%0t", t_slow, t_fast));
    end
  endtask

  // ----------------------------------------
  // TC7: External trigger (ext_sync)
  // ----------------------------------------
  // In external-trigger mode the DUT emits one word per ext_sync event (armed
  // via EXT_TRIG_CFG). Preload the FIFO, then pulse ext_sync and confirm words
  // come out only when triggered.
  task automatic ext_trigger_test();
    localparam int N = 4;
    logic [15:0] samples[];

    current_test = 7;
    `INFO(("TC7: External trigger (ext_sync)"), ADI_VERBOSITY_LOW);

    samples = new[N];
    foreach (samples[i]) begin
      samples[i] = 16'h7000 + i[15:0];
    end

    ddr_write_samples(.base_addr(DDR_BASE), .s(samples));
    enable_db_o_monitor();
    // External trigger mode; internal rate irrelevant.
    enable_par_if(.update_rate(32'd0), .trig_mode(1'b1));
    // Load the samples into the FIFO (they wait for triggers).
    start_dma_samples(.src_addr(DDR_BASE), .nsamples(N));
    // Deliberately a blind wait, and deliberately generous: this one has to let
    // the DMA actually land samples in the FIFO, because the check below is
    // negative. Shortening it would let the check pass vacuously - with an empty
    // FIFO there is nothing to wrongly emit. No FIFO level is readable, so there
    // is nothing to gate on.
    #5us;

    // Nothing should have come out yet without a trigger.
    if (captured.size() != 0) begin
      `ERROR(("  %0d samples emitted before any ext_sync trigger", captured.size()));
    end

    // util_ext_sync arms on a RISING edge of ext_sync_arm and fires (sync_armed
    // falls -> start_transfer) on a rising edge of sync_in. ext_sync_arm is a
    // level register, so each word needs the arm level cleared then re-asserted
    // (a fresh rising edge), with enough settle for the up->pd CDC to carry each
    // level distinctly.
    for (int i = 0; i < N; i++) begin
      // clear the arm level, then re-assert it for a fresh rising edge
      ad9910.set_ext_trig_cfg(.ext_sync_disarm(1'b0), .ext_sync_arm(1'b0));
      wait_up_to_pd_xfer();
      ad9910.set_ext_trig_cfg(.ext_sync_disarm(1'b0), .ext_sync_arm(1'b1));
      wait_up_to_pd_xfer();
      ext_sync_vif.set_io(.o(1'b1)); // sync_in rising -> fire
      wait_pd_clk(.n(EXT_SYNC_PULSE_PD_CLK));
      ext_sync_vif.set_io(.o(1'b0));
      // Wait for THIS trigger's word instead of a blind settle. Stronger as well
      // as shorter: it asserts every individual trigger produces exactly one
      // word, where the old fixed wait only checked the total at the end.
      wait_captures(.target(i + 1), .timeout_us(10));
    end
    disable_par_if();
    disable_db_o_monitor();
    check_stream(.expected(samples), .label("External trigger"));
  endtask

  // ----------------------------------------
  // TC8: F_CFG drives f_o
  // ----------------------------------------
  // 0x43 is a static 2-bit function-select value routed straight to the f_o pins.
  task automatic f_cfg_test();
    automatic bit ok = 1;

    current_test = 8;
    `INFO(("TC8: F_CFG -> f_o"), ADI_VERBOSITY_LOW);

    for (int v = 0; v < 4; v++) begin
      ad9910.set_f_cfg(.f_cfg(v[1:0]));
      wait_up_to_pd_xfer();
      if (get_f_o() !== v[1:0]) begin
        `ERROR(("  F_CFG=%0d -> f_o=0x%01x, expected 0x%01x", v, get_f_o(), v[1:0]));
        ok = 0;
      end
    end
    ad9910.set_f_cfg(.f_cfg(2'h0));
    wait_up_to_pd_xfer();
    if (ok) begin
      `INFO(("  All 4 F_CFG values reflected on f_o - PASSED"), ADI_VERBOSITY_LOW);
    end
  endtask

  // ----------------------------------------
  // TC9: Ramp data integrity
  // ----------------------------------------
  // 16-bit sawtooth-up / triangle / sawtooth-down streamed from DDR and checked
  // sample-for-sample at the output.
  task automatic ramp_integrity_test();
    localparam int N = 256;
    localparam int STEP = 512;
    logic [15:0] samples[];

    current_test = 9;
    `INFO(("TC9: Ramp data integrity"), ADI_VERBOSITY_LOW);

    build_ramp(
      .s(samples),
      .n(N),
      .lo(16'h0000),
      .hi(16'hFF00),
      .step(STEP),
      .mode(RAMP_SAW_UP));
    ddr_write_samples(.base_addr(DDR_BASE), .s(samples));
    run_transfer(
      .src(DDR_BASE),
      .nsamples(N),
      .rate(32'd0),
      .timeout_us(2000));
    check_stream(.expected(samples), .label("Ramp sawtooth-up"));

    build_ramp(
      .s(samples),
      .n(N),
      .lo(16'h0000),
      .hi(16'hFF00),
      .step(STEP),
      .mode(RAMP_TRIANGLE));
    ddr_write_samples(.base_addr(DDR_BASE), .s(samples));
    run_transfer(
      .src(DDR_BASE),
      .nsamples(N),
      .rate(32'd0),
      .timeout_us(2000));
    check_stream(.expected(samples), .label("Ramp triangle"));

    build_ramp(
      .s(samples),
      .n(N),
      .lo(16'h0000),
      .hi(16'hFF00),
      .step(STEP),
      .mode(RAMP_SAW_DOWN));
    ddr_write_samples(.base_addr(DDR_BASE), .s(samples));
    run_transfer(
      .src(DDR_BASE),
      .nsamples(N),
      .rate(32'd0),
      .timeout_us(2000));
    check_stream(.expected(samples), .label("Ramp sawtooth-down"));
  endtask

  // ----------------------------------------
  // TC10: pd_clk monitor
  // ----------------------------------------
  // Deliberately last. up_clock_mon captures a count once per 16-bit up_clk
  // window (65536 cycles, ~655 us at 100 MHz) and the first capture after the
  // reset release is partial, so a full-window count is only available about
  // 1.3 ms into the run - well after the other TCs finish. This TC waits for
  // it; the wait is most of the suite's runtime.
  //
  // MEASURE_CLKS_EN only generates the clock monitors, so nothing but this TC
  // depends on it: if the BD was built without it, that is an error here and
  // the wait is skipped, since the count registers are then tied to 0.
  task automatic clock_monitor_test();
    logic        measure_clks_en;
    logic [31:0] pd_cnt;

    current_test = 10;
    `INFO(("TC10: pd_clk monitor"), ADI_VERBOSITY_LOW);

    // The regmap records the IP default (0); this BD sets MEASURE_CLKS_EN=1, so
    // the expectation belongs here rather than in the reset value.
    ad9910.get_config(.measure_clks_en(measure_clks_en));
    if (!measure_clks_en) begin
      `ERROR(("  CONFIG.MEASURE_CLKS_EN = 0, expected 1: the clock monitors are not generated"));
      return;
    end

    wait (up_clk_since_reset >= 2 * (CLK_MON_WINDOW_UP_CLK + CLK_MON_HANDSHAKE_UP_CLK));

    ad9910.get_pd_clk_count(.pd_clk_count(pd_cnt));
    if ((pd_cnt >= CLK_MON_EXPECTED - CLK_MON_TOLERANCE) &&
        (pd_cnt <= CLK_MON_EXPECTED + CLK_MON_TOLERANCE)) begin
      `INFO(("  PD_CLK_COUNT=%0d (%0d MHz) - PASSED", pd_cnt, PD_CLK_MHZ),
            ADI_VERBOSITY_LOW);
    end else begin
      `ERROR(("  PD_CLK_COUNT=%0d, expected %0d +/- %0d (%0d MHz against %0d MHz up_clk)",
              pd_cnt, CLK_MON_EXPECTED, CLK_MON_TOLERANCE, PD_CLK_MHZ, UP_CLK_MHZ));
    end
  endtask

  // --------------------------
  // Main test sequence
  // --------------------------
  initial begin
    setLoggerVerbosity(.value(ADI_VERBOSITY_NONE));

    current_process = process::self();
    current_process_random_state = current_process.get_randstate();
    `INFO(("Randomization state: %s", current_process_random_state),
          ADI_VERBOSITY_NONE);

    connect_io_vips();
    // Depth 0: unbounded.
    captured = new(
      .name("db_o capture"),
      .depth(0));
    fork
      db_o_monitor();
    join_none

    // Unused DRG-side outputs held quiet.
    ext_sync_vif.set_io(.o(1'b0));
    drover_vif.set_io(.o(1'b0));
    ram_swp_ovr_vif.set_io(.o(1'b0));

    base_env = new(
      .name("Base Environment"),
      .sys_clk_vip_if(`TH.`SYS_CLK.inst.IF),
      .dma_clk_vip_if(`TH.`DMA_CLK.inst.IF),
      .ddr_clk_vip_if(`TH.`DDR_CLK.inst.IF),
      .sys_rst_vip_if(`TH.`SYS_RST.inst.IF),
      .irq_base_address(0),
      .irq_vip_if(null));

    mng = new(.name(""), .master_vip_if(`TH.`MNG_AXI.inst.IF));
    ddr = new(.name(""), .slave_vip_if(`TH.`DDR_AXI.inst.IF));

    `LINK(mng, base_env, mng)
    `LINK(ddr, base_env, ddr)

    // DMA driver over the manager sequencer.
    tx_dma = new(
      .name("TX_DMA"),
      .bus(base_env.mng.master_sequencer),
      .base_address(`TX_DMA_BA));

    ad9910 = new(
      .name("AD9910 API"),
      .bus(base_env.mng.master_sequencer),
      .base_address(`AXI_AD9910_BA));

    base_env.start();
    `TH.`SYNC_CLK_VIP.inst.IF.start_clock();
    `TH.`PD_CLK_VIP.inst.IF.start_clock();
    base_env.sys_reset();

    tx_dma.probe();
    tx_dma.enable_dma();

    // TC10 waits for the clock monitor's first full-window count, so the suite
    // runs ~1.3 ms; widen the default 1 ms watchdog.
    base_env.simulation_watchdog.update_timer(.timer(32'd5_000_000));
    base_env.simulation_watchdog.reset();

    `INFO(("==== AD9910 Parallel Interface Testbench (PAR_IF) ===="), ADI_VERBOSITY_LOW);

    // Release the core reset. RESET_CTRL.RESET resets to 1 (axi_ad9910_reg.v:157),
    // holding both clock domains until software clears it.
    ad9910.set_reset_ctrl(.reset(1'b0));
    wait_pd_reset_release();
    // Start counting up_clk for TC10.
    fork
      forever begin
        wait_up_clk(.n(1));
        up_clk_since_reset++;
      end
    join_none

    register_sanity_test();
    single_transfer_test();
    multi_word_stream_test();
    continuous_streaming_test();
    backpressure_test();
    update_rate_change_test();
    ext_trigger_test();
    f_cfg_test();
    ramp_integrity_test();
    clock_monitor_test();

    // ----------------------------------------
    // Finish
    // ----------------------------------------
    #1us;
    `TH.`SYNC_CLK_VIP.inst.IF.stop_clock();
    `TH.`PD_CLK_VIP.inst.IF.stop_clock();
    base_env.stop();

    `INFO(("Testbench done!"), ADI_VERBOSITY_NONE);
    $finish();
  end

endprogram
