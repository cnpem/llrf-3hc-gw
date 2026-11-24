--------------------------------------------------------------------------------
-- Title        : 3rd Hamonic Low-Level Radio Frequency Top-Level Digital Signal
--                Processing Chain With Diagnostics ESSFFW Wrapper
-- Project      : 3rd Hamonic Low-Level Radio Frequency
--------------------------------------------------------------------------------
-- File         : custom_logic_wrapper.vhdl
-- Author       : Guilherme Ricioli Cruz
-- Company      : CNPEM
-- Platform     : Synthesis
-- Standard     : VHDL'08
--------------------------------------------------------------------------------
-- Description  : Wrapper to connect the 3rd Hamonic (3HC) Low-Level Radio
--                Frequency (LLRF) top-level digital signal processing chain
--                with diagnostics with European Spallation Source FPGA
--                Framework (ESSFFW).
--------------------------------------------------------------------------------
-- Copyright (c) 2026 CNPEM
--------------------------------------------------------------------------------

library ieee;
  use ieee.std_logic_1164.all;
  use ieee.numeric_std.all;

library essffw_config;
  use essffw_config.essffw_config.all;

library essffw_intf;
  use essffw_intf.essffw_intf_types.all;

library general_cores;
  use general_cores.wishbone_pkg.all;

library llrf_3hc;
  use llrf_3hc.llrf_3hc_pkg.all;

entity custom_logic_wrapper is
  port (
    framework_core_i  : in  t_intf_core_to_cstmlog;
    framework_core_o  : out t_intf_cstmlog_to_core
  );
end entity;

architecture structural of custom_logic_wrapper is
  ------------------------------------------------------------------------------
  -- Constants
  ------------------------------------------------------------------------------
  constant c_CIC_DIFF_DELAY          : positive := 1;
  constant c_CIC_NUM_STAGES          : positive := 1;
  constant c_CIC_MAX_RATIO           : positive := 8;

  constant c_CSTMLOG_WINDOW_SIZE     : unsigned(31 downto 0) := x"00400000";
  constant c_LT_BASE_ADDR            : unsigned(31 downto 0) := x"00100000";
  constant c_LT_WINDOW_SIZE          : unsigned(31 downto 0) := x"00100000";
  constant c_TEST_SIGNATURE          : std_logic_vector(31 downto 0) :=
                                         x"4C545541";
  constant c_TEST_VERSION            : std_logic_vector(31 downto 0) :=
                                         x"00020000";

  ------------------------------------------------------------------------------
  -- Signals
  ------------------------------------------------------------------------------
  signal adc_data_arr                : t_slv_arr(
                                         ESSFFW_NR_ADC_CHANNELS-1 downto 0
                                       )(
                                         ESSFFW_ADC_RESOLUTION-1 downto 0
                                       );

  signal bridge_wb_o                 : t_wishbone_master_out;
  signal bridge_wb_i                 : t_wishbone_master_in;

  signal dsp_diag_wb_i               : t_wishbone_slave_in;
  signal dsp_diag_wb_o               : t_wishbone_slave_out;

  signal cic_i_wb_arr_i              : t_wishbone_slave_in_array(
                                         0 to ESSFFW_NR_ADC_CHANNELS-1
                                       );
  signal cic_i_wb_arr_o              : t_wishbone_slave_out_array(
                                         0 to ESSFFW_NR_ADC_CHANNELS-1
                                       );
  signal cic_q_wb_arr_i              : t_wishbone_slave_in_array(
                                         0 to ESSFFW_NR_ADC_CHANNELS-1
                                       );
  signal cic_q_wb_arr_o              : t_wishbone_slave_out_array(
                                         0 to ESSFFW_NR_ADC_CHANNELS-1
                                       );
  signal lt_wb_arr_i                 : t_wishbone_slave_in_array(
                                         0 to ESSFFW_NR_ADC_CHANNELS-1
                                       );
  signal lt_wb_arr_o                 : t_wishbone_slave_out_array(
                                         0 to ESSFFW_NR_ADC_CHANNELS-1
                                       );
begin
  ------------------------------------------------------------------------------
  -- AXI4-Lite-to-Wishbone bridge
  ------------------------------------------------------------------------------
  cmp_wb_axi4lite_bridge : entity general_cores.wb_axi4lite_bridge
    port map (
      clk_sys_i   => framework_core_i.regbus_axi_aclk,
      rst_n_i     => framework_core_i.regbus_axi_aresetn,
      ARVALID     => framework_core_i.regbus_axi_ms.arvalid,
      AWVALID     => framework_core_i.regbus_axi_ms.awvalid,
      BREADY      => framework_core_i.regbus_axi_ms.bready,
      RREADY      => framework_core_i.regbus_axi_ms.rready,
      WLAST       => '1',
      WVALID      => framework_core_i.regbus_axi_ms.wvalid,
      ARADDR      => std_logic_vector(
        resize(
          unsigned(framework_core_i.regbus_axi_ms.araddr),
          32
        )
      ),

      AWADDR      => std_logic_vector(
        resize(
          unsigned(framework_core_i.regbus_axi_ms.awaddr),
          32
        )
      ),
      WDATA       => framework_core_i.regbus_axi_ms.wdata,
      WSTRB       => framework_core_i.regbus_axi_ms.wstrb,
      ARREADY     => framework_core_o.regbus_axi_sm.arready,
      AWREADY     => framework_core_o.regbus_axi_sm.awready,
      BVALID      => framework_core_o.regbus_axi_sm.bvalid,
      RLAST       => open,
      RVALID      => framework_core_o.regbus_axi_sm.rvalid,
      WREADY      => framework_core_o.regbus_axi_sm.wready,
      BRESP       => framework_core_o.regbus_axi_sm.bresp,
      RRESP       => framework_core_o.regbus_axi_sm.rresp,
      RDATA       => framework_core_o.regbus_axi_sm.rdata,
      wb_adr      => bridge_wb_o.adr,
      wb_dat_m2s  => bridge_wb_o.dat,
      wb_sel      => bridge_wb_o.sel,
      wb_cyc      => bridge_wb_o.cyc,
      wb_stb      => bridge_wb_o.stb,
      wb_we       => bridge_wb_o.we,
      wb_dat_s2m  => bridge_wb_i.dat,
      wb_err      => bridge_wb_i.err,
      wb_rty      => bridge_wb_i.rty,
      wb_ack      => bridge_wb_i.ack,
      wb_stall    => bridge_wb_i.stall
    );

  ------------------------------------------------------------------------------
  -- Wishbone decoder
  --
  -- BAR0 0x00C00000: integration diagnostics
  -- BAR0 0x00D00000: linear transform, channel 0
  ------------------------------------------------------------------------------
  p_wishbone_decoder : process(all)
    variable v_address       : unsigned(31 downto 0);
    variable v_local_address : unsigned(31 downto 0);
  begin
    v_address := unsigned(bridge_wb_o.adr);

    if v_address >= unsigned(ESSFFW_CSTMLOG_BASE_ADDR) and
       v_address <
         unsigned(ESSFFW_CSTMLOG_BASE_ADDR)+c_CSTMLOG_WINDOW_SIZE then
      v_local_address :=
        v_address-unsigned(ESSFFW_CSTMLOG_BASE_ADDR);
    else
      v_local_address := v_address;
    end if;

    dsp_diag_wb_i <= (
      adr => (others => '0'),
      dat => bridge_wb_o.dat,
      sel => bridge_wb_o.sel,
      cyc => '0',
      stb => '0',
      we  => bridge_wb_o.we
    );

    for chan in 0 to ESSFFW_NR_ADC_CHANNELS-1 loop
      cic_i_wb_arr_i(chan) <= (
        adr => (others => '0'),
        dat => bridge_wb_o.dat,
        sel => bridge_wb_o.sel,
        cyc => '0',
        stb => '0',
        we  => bridge_wb_o.we
      );
      cic_q_wb_arr_i(chan) <= (
        adr => (others => '0'),
        dat => bridge_wb_o.dat,
        sel => bridge_wb_o.sel,
        cyc => '0',
        stb => '0',
        we  => bridge_wb_o.we
      );
      lt_wb_arr_i(chan) <= (
        adr => (others => '0'),
        dat => bridge_wb_o.dat,
        sel => bridge_wb_o.sel,
        cyc => '0',
        stb => '0',
        we  => bridge_wb_o.we
      );
    end loop;

    bridge_wb_i.dat   <= x"4C545541";
    bridge_wb_i.ack   <= bridge_wb_o.cyc and bridge_wb_o.stb;
    bridge_wb_i.err   <= '0';
    bridge_wb_i.rty   <= '0';
    bridge_wb_i.stall <= '0';

    if v_local_address = x"00000000" then
      bridge_wb_i.dat <= c_TEST_SIGNATURE;

    elsif v_local_address = x"00000004" then
      bridge_wb_i.dat <= c_TEST_VERSION;

    elsif v_local_address = x"00000008" then
      bridge_wb_i.dat <= std_logic_vector(v_address);

    elsif v_local_address >= c_LT_BASE_ADDR and
          v_local_address < c_LT_BASE_ADDR+c_LT_WINDOW_SIZE then
      lt_wb_arr_i(0).adr <= std_logic_vector(
        v_local_address-c_LT_BASE_ADDR
      );
      lt_wb_arr_i(0).cyc <= bridge_wb_o.cyc;
      lt_wb_arr_i(0).stb <= bridge_wb_o.stb;

      bridge_wb_i.dat   <= lt_wb_arr_o(0).dat;
      bridge_wb_i.ack   <= lt_wb_arr_o(0).ack;
      bridge_wb_i.err   <= lt_wb_arr_o(0).err;
      bridge_wb_i.rty   <= lt_wb_arr_o(0).rty;
      bridge_wb_i.stall <= lt_wb_arr_o(0).stall;
    end if;
  end process p_wishbone_decoder;

  ------------------------------------------------------------------------------
  -- Top-level 3HC LLRF DSP with diagnostics
  ------------------------------------------------------------------------------
  cmp_llrf_3hc_dsp_diag : entity llrf_3hc.llrf_3hc_dsp_diag
    generic map (
      g_NUM_ADC_CHANNELS       => ESSFFW_NR_ADC_CHANNELS,
      g_ADC_DATA_WIDTH         => ESSFFW_ADC_RESOLUTION,
      g_CIC_DIFF_DELAY         => c_CIC_DIFF_DELAY,
      g_CIC_NUM_STAGES         => c_CIC_NUM_STAGES,
      g_CIC_MAX_RATIO          => c_CIC_MAX_RATIO,
      g_WB_INTERFACE_MODE      => PIPELINED,
      g_WB_ADDRESS_GRANULARITY => BYTE
    )
    port map (
      rst_sys_i           => not framework_core_i.reset_n,
      clk_sys_i           => framework_core_i.regbus_axi_aclk,
      clk_sampling_i      => framework_core_i.adc_preproc_aclk(0),
      adc_data_arr_i      => adc_data_arr,
      wb_i                => dsp_diag_wb_i,
      wb_o                => dsp_diag_wb_o,
      wb_cic_i_wb_arr_i   => cic_i_wb_arr_i,
      wb_cic_i_wb_arr_o   => cic_i_wb_arr_o,
      wb_cic_q_wb_arr_i   => cic_q_wb_arr_i,
      wb_cic_q_wb_arr_o   => cic_q_wb_arr_o,
      wb_lt_wb_arr_i      => lt_wb_arr_i,
      wb_lt_wb_arr_o      => lt_wb_arr_o
    );

  gen_framework_conn : for chan in 0 to ESSFFW_NR_ADC_CHANNELS-1 generate
  begin
    adc_data_arr(chan) <=
      framework_core_i.adc_preproc_axis.ch(chan).tdata(
        adc_data_arr(chan)'left downto 0
      );
  end generate gen_framework_conn;

  ------------------------------------------------------------------------------
  -- Unused optical-link interfaces
  ------------------------------------------------------------------------------
  gen_unused_optical_links :
  for chan in 0 to ESSFFW_NR_OPT_CHANNELS-1 generate
  begin
    framework_core_o.fiber_opt(chan).data_clk <=
      framework_core_i.processing_clock;

    framework_core_o.fiber_opt(chan).tx_tdata <=
      (others => '0');

    framework_core_o.fiber_opt(chan).tx_tvalid <=
      '0';
  end generate gen_unused_optical_links;
end architecture structural;
