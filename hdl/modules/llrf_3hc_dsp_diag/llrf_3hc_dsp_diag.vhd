--------------------------------------------------------------------------------
-- Title      : 3rd Hamonic Low-Level Radio Frequency Top-Level Digital Signal
--              Processing Chain With Diagnostics
-- Project    : 3rd Hamonic Low-Level Radio Frequency
--------------------------------------------------------------------------------
-- File       : llrf_3hc_dsp_diag.vhd
-- Author     : Guilherme Ricioli Cruz
-- Company    : CNPEM
-- Platform   : Synthesis
-- Standard   : VHDL'08
--------------------------------------------------------------------------------
-- Description: 3rd Hamonic (3HC) Low-Level Radio Frequency (LLRF) top-level
--              digital signal processing chain with diagnostics.
--------------------------------------------------------------------------------
-- Copyright (c) 2026 CNPEM
--------------------------------------------------------------------------------

library ieee;
  use ieee.std_logic_1164.all;

library general_cores;
  use general_cores.wishbone_pkg.all;
  use general_cores.wb_llrf_3hc_dsp_diag_regs_pkg.all;

library work;
  use work.llrf_3hc_pkg.all;

entity llrf_3hc_dsp_diag is
  generic (
    -- Number of ADC channels
    g_NUM_ADC_CHANNELS              : positive;

    -- ADC data width
    g_ADC_DATA_WIDTH                : positive;

    -- CIC differential delay
    g_CIC_DIFF_DELAY                : positive;

    -- CIC number of stages
    g_CIC_NUM_STAGES                : positive;

    -- CIC maximum decimation/interpolation rate
    g_CIC_MAX_RATIO                 : positive;

    -- Wishbone generics
    g_WB_INTERFACE_MODE             : t_wishbone_interface_mode;
    g_WB_ADDRESS_GRANULARITY        : t_wishbone_address_granularity
  );
  port (
    -- System reset
    -- Domain: clk_sys_i
    rst_sys_i                       : in  std_logic;

    -- System clock
    clk_sys_i                       : in  std_logic;

    -- Sampling clock
    clk_sampling_i                  : in  std_logic;

    -- ADC data input
    -- Format: signed Q(g_ADC_DATA_WIDTH).0
    -- Domain: clk_sampling_i
    adc_data_arr_i                  : in  t_slv_arr(
                                            g_NUM_ADC_CHANNELS-1 downto 0
                                          )(
                                            g_ADC_DATA_WIDTH-1 downto 0
                                          );

    -- Slow diagnostics Wishbone interface
    -- Domain: clk_sys_i
    wb_i                            : in  t_wishbone_slave_in;
    wb_o                            : out t_wishbone_slave_out;

    -- CIC I Wishbone interfaces
    -- Domain: clk_sys_i
    wb_cic_i_wb_arr_i               : in  t_wishbone_slave_in_array(
                                            0 to g_NUM_ADC_CHANNELS-1
                                          );
    wb_cic_i_wb_arr_o               : out t_wishbone_slave_out_array(
                                            0 to g_NUM_ADC_CHANNELS-1
                                          );

    -- CIC Q Wishbone interfaces
    -- Domain: clk_sys_i
    wb_cic_q_wb_arr_i               : in  t_wishbone_slave_in_array(
                                            0 to g_NUM_ADC_CHANNELS-1
                                          );
    wb_cic_q_wb_arr_o               : out t_wishbone_slave_out_array(
                                            0 to g_NUM_ADC_CHANNELS-1
                                          );

    -- Linear-transform Wishbone interfaces
    -- Domain: clk_sys_i
    wb_lt_wb_arr_i                  : in  t_wishbone_slave_in_array(
                                            0 to g_NUM_ADC_CHANNELS-1
                                          );
    wb_lt_wb_arr_o                  : out t_wishbone_slave_out_array(
                                            0 to g_NUM_ADC_CHANNELS-1
                                          )
  );
end entity;

architecture structural of llrf_3hc_dsp_diag is
  ------------------------------------------------------------------------------
  -- Constants
  ------------------------------------------------------------------------------
  constant WB_NUM_ADC_CHANNELS_SUPPORTED : natural := 10;
  constant c_LOG2_ADC_TO_SLOW_DIAG_RATIO : natural := 24;

  ------------------------------------------------------------------------------
  -- Signals
  ------------------------------------------------------------------------------
  signal diag_adc_data_arr,
         slow_diag_adc_data_arr           : t_slv_arr(
                                               WB_NUM_ADC_CHANNELS_SUPPORTED-1
                                               downto 0
                                             )(
                                               g_ADC_DATA_WIDTH-1 downto 0
                                             );

  signal diag_iq_demodulator_i_arr,
         diag_iq_demodulator_q_arr,
         diag_cic_i_arr,
         diag_cic_q_arr,
         lt_i_arr,
         lt_q_arr,
         slow_diag_iq_demodulator_i_arr,
         slow_diag_iq_demodulator_q_arr   : t_slv_arr(
                                               WB_NUM_ADC_CHANNELS_SUPPORTED-1
                                               downto 0
                                             )(
                                               g_ADC_DATA_WIDTH downto 0
                                             ) := (others => (others => '0'));

  signal diag_adc_data_valid_arr,
         slow_diag_adc_data_valid_arr,
         diag_iq_demodulator_valid_arr,
         diag_cic_i_valid_arr,
         diag_cic_q_valid_arr,
         lt_valid_arr,
         slow_diag_iq_demodulator_i_valid_arr,
         slow_diag_iq_demodulator_q_valid_arr
                                           : std_logic_vector(
                                               WB_NUM_ADC_CHANNELS_SUPPORTED-1
                                               downto 0
                                             ) := (others => '0');

  signal slow_diag_adc_data_full_arr       : t_slv_arr(
                                               g_NUM_ADC_CHANNELS-1 downto 0
                                             )(
                                               g_ADC_DATA_WIDTH+
                                               c_LOG2_ADC_TO_SLOW_DIAG_RATIO-1
                                               downto 0
                                             );

  signal slow_diag_i_full_arr,
         slow_diag_q_full_arr              : t_slv_arr(
                                               g_NUM_ADC_CHANNELS-1 downto 0
                                             )(
                                               g_ADC_DATA_WIDTH+
                                               c_LOG2_ADC_TO_SLOW_DIAG_RATIO
                                               downto 0
                                             );

  signal wb_slow_diag_adc_data_arr         : t_slv_arr(
                                               WB_NUM_ADC_CHANNELS_SUPPORTED-1
                                               downto 0
                                             )(
                                               g_ADC_DATA_WIDTH-1 downto 0
                                             );

  signal wb_slow_diag_iq_demodulator_i_arr,
         wb_slow_diag_iq_demodulator_q_arr : t_slv_arr(
                                               WB_NUM_ADC_CHANNELS_SUPPORTED-1
                                               downto 0
                                             )(
                                               g_ADC_DATA_WIDTH downto 0
                                             ) := (others => (others => '0'));

  signal wb_llrf_3hc_dsp_diag_regs_io_intf_i : t_io_intf_slave_out;
begin
  assert g_NUM_ADC_CHANNELS <= WB_NUM_ADC_CHANNELS_SUPPORTED
  report
    "llrf_3hc_dsp_diag supports at most "
    & integer'image(WB_NUM_ADC_CHANNELS_SUPPORTED) & " ADC channels, but got "
    & integer'image(g_NUM_ADC_CHANNELS)
  severity failure;

  ------------------------------------------------------------------------------
  -- Top-level DSP
  ------------------------------------------------------------------------------
  cmp_llrf_3hc_dsp : entity work.llrf_3hc_dsp
    generic map (
      g_NUM_ADC_CHANNELS              => g_NUM_ADC_CHANNELS,
      g_ADC_DATA_WIDTH                => g_ADC_DATA_WIDTH,
      g_CIC_DIFF_DELAY                => g_CIC_DIFF_DELAY,
      g_CIC_NUM_STAGES                => g_CIC_NUM_STAGES,
      g_CIC_MAX_RATIO                 => g_CIC_MAX_RATIO,
      g_WB_INTERFACE_MODE             => g_WB_INTERFACE_MODE,
      g_WB_ADDRESS_GRANULARITY        => g_WB_ADDRESS_GRANULARITY
    )
    port map (
      rst_sys_i                       => rst_sys_i,
      clk_sys_i                       => clk_sys_i,
      clk_sampling_i                  => clk_sampling_i,
      adc_data_arr_i                  => adc_data_arr_i,
      wb_cic_i_wb_arr_i               => wb_cic_i_wb_arr_i,
      wb_cic_i_wb_arr_o               => wb_cic_i_wb_arr_o,
      wb_cic_q_wb_arr_i               => wb_cic_q_wb_arr_i,
      wb_cic_q_wb_arr_o               => wb_cic_q_wb_arr_o,
      wb_lt_wb_arr_i                  => wb_lt_wb_arr_i,
      wb_lt_wb_arr_o                  => wb_lt_wb_arr_o,
      diag_adc_data_arr_o             => diag_adc_data_arr(
                                             g_NUM_ADC_CHANNELS-1 downto 0
                                           ),
      diag_adc_data_valid_arr_o       => diag_adc_data_valid_arr(
                                             g_NUM_ADC_CHANNELS-1 downto 0
                                           ),
      diag_iq_demodulator_i_arr_o     => diag_iq_demodulator_i_arr(
                                             g_NUM_ADC_CHANNELS-1 downto 0
                                           ),
      diag_iq_demodulator_q_arr_o     => diag_iq_demodulator_q_arr(
                                             g_NUM_ADC_CHANNELS-1 downto 0
                                           ),
      diag_iq_demodulator_valid_arr_o => diag_iq_demodulator_valid_arr(
                                             g_NUM_ADC_CHANNELS-1 downto 0
                                           ),
      diag_cic_i_arr_o                => diag_cic_i_arr(
                                             g_NUM_ADC_CHANNELS-1 downto 0
                                           ),
      diag_cic_i_valid_arr_o          => diag_cic_i_valid_arr(
                                             g_NUM_ADC_CHANNELS-1 downto 0
                                           ),
      diag_cic_q_arr_o                => diag_cic_q_arr(
                                             g_NUM_ADC_CHANNELS-1 downto 0
                                           ),
      diag_cic_q_valid_arr_o          => diag_cic_q_valid_arr(
                                             g_NUM_ADC_CHANNELS-1 downto 0
                                           ),
      diag_lt_i_arr_o                 => lt_i_arr(
                                             g_NUM_ADC_CHANNELS-1 downto 0
                                           ),
      diag_lt_q_arr_o                 => lt_q_arr(
                                             g_NUM_ADC_CHANNELS-1 downto 0
                                           ),
      diag_lt_valid_arr_o             => lt_valid_arr(
                                             g_NUM_ADC_CHANNELS-1 downto 0
                                           )
    );

  ------------------------------------------------------------------------------
  -- Slow diagnostics
  ------------------------------------------------------------------------------
  gen_slow_diagnostics : for chan in 0 to g_NUM_ADC_CHANNELS-1 generate
  begin
    cmp_gc_cic_adc_data : entity general_cores.gc_cic
      generic map (
        g_DATA_IN_WIDTH   => g_ADC_DATA_WIDTH,
        g_DATA_OUT_WIDTH  => g_ADC_DATA_WIDTH+c_LOG2_ADC_TO_SLOW_DIAG_RATIO,
        g_DIFF_DELAY      => 1,
        g_NUM_STAGES      => 1,
        g_MAX_RATIO       => 2**c_LOG2_ADC_TO_SLOW_DIAG_RATIO,
        g_IS_INTERPOLATOR => false
      )
      port map (
        clk_i             => clk_sampling_i,
        rst_i             => rst_sys_i,
        ce_i              => '1',
        ratio_sel_i       => (others => '1'),
        data_i            => diag_adc_data_arr(chan),
        valid_i           => diag_adc_data_valid_arr(chan),
        data_o            => slow_diag_adc_data_full_arr(chan),
        valid_o           => slow_diag_adc_data_valid_arr(chan)
      );

    slow_diag_adc_data_arr(chan) <=
      slow_diag_adc_data_full_arr(chan)(
        g_ADC_DATA_WIDTH+c_LOG2_ADC_TO_SLOW_DIAG_RATIO-1 downto
        c_LOG2_ADC_TO_SLOW_DIAG_RATIO
      );

    cmp_cdc_slow_diag_adc_data : entity general_cores.gc_sync_word_wr
      generic map (
        g_AUTO_WR   => false,
        g_WIDTH     => g_ADC_DATA_WIDTH
      )
      port map (
        clk_in_i    => clk_sampling_i,
        rst_in_n_i  => not rst_sys_i,
        clk_out_i   => clk_sys_i,
        rst_out_n_i => not rst_sys_i,
        data_i      => slow_diag_adc_data_arr(chan),
        wr_i        => slow_diag_adc_data_valid_arr(chan),
        busy_o      => open,
        ack_o       => open,
        data_o      => wb_slow_diag_adc_data_arr(chan),
        wr_o        => open
      );

    cmp_gc_cic_iq_demodulator_i : entity general_cores.gc_cic
      generic map (
        g_DATA_IN_WIDTH   => g_ADC_DATA_WIDTH+1,
        g_DATA_OUT_WIDTH  => g_ADC_DATA_WIDTH+
                             c_LOG2_ADC_TO_SLOW_DIAG_RATIO+1,
        g_DIFF_DELAY      => 1,
        g_NUM_STAGES      => 1,
        g_MAX_RATIO       => 2**c_LOG2_ADC_TO_SLOW_DIAG_RATIO,
        g_IS_INTERPOLATOR => false
      )
      port map (
        clk_i             => clk_sampling_i,
        rst_i             => rst_sys_i,
        ce_i              => '1',
        ratio_sel_i       => (others => '1'),
        data_i            => diag_iq_demodulator_i_arr(chan),
        valid_i           => diag_iq_demodulator_valid_arr(chan),
        data_o            => slow_diag_i_full_arr(chan),
        valid_o           => slow_diag_iq_demodulator_i_valid_arr(chan)
      );

    slow_diag_iq_demodulator_i_arr(chan) <=
      slow_diag_i_full_arr(chan)(
        g_ADC_DATA_WIDTH+c_LOG2_ADC_TO_SLOW_DIAG_RATIO downto
        c_LOG2_ADC_TO_SLOW_DIAG_RATIO
      );

    cmp_cdc_slow_diag_iq_demodulator_i : entity general_cores.gc_sync_word_wr
      generic map (
        g_AUTO_WR   => false,
        g_WIDTH     => g_ADC_DATA_WIDTH+1
      )
      port map (
        clk_in_i    => clk_sampling_i,
        rst_in_n_i  => not rst_sys_i,
        clk_out_i   => clk_sys_i,
        rst_out_n_i => not rst_sys_i,
        data_i      => slow_diag_iq_demodulator_i_arr(chan),
        wr_i        => slow_diag_iq_demodulator_i_valid_arr(chan),
        busy_o      => open,
        ack_o       => open,
        data_o      => wb_slow_diag_iq_demodulator_i_arr(chan),
        wr_o        => open
      );

    cmp_gc_cic_iq_demodulator_q : entity general_cores.gc_cic
      generic map (
        g_DATA_IN_WIDTH   => g_ADC_DATA_WIDTH+1,
        g_DATA_OUT_WIDTH  => g_ADC_DATA_WIDTH+
                             c_LOG2_ADC_TO_SLOW_DIAG_RATIO+1,
        g_DIFF_DELAY      => 1,
        g_NUM_STAGES      => 1,
        g_MAX_RATIO       => 2**c_LOG2_ADC_TO_SLOW_DIAG_RATIO,
        g_IS_INTERPOLATOR => false
      )
      port map (
        clk_i             => clk_sampling_i,
        rst_i             => rst_sys_i,
        ce_i              => '1',
        ratio_sel_i       => (others => '1'),
        data_i            => diag_iq_demodulator_q_arr(chan),
        valid_i           => diag_iq_demodulator_valid_arr(chan),
        data_o            => slow_diag_q_full_arr(chan),
        valid_o           => slow_diag_iq_demodulator_q_valid_arr(chan)
      );

    slow_diag_iq_demodulator_q_arr(chan) <=
      slow_diag_q_full_arr(chan)(
        g_ADC_DATA_WIDTH+c_LOG2_ADC_TO_SLOW_DIAG_RATIO downto
        c_LOG2_ADC_TO_SLOW_DIAG_RATIO
      );

    cmp_cdc_slow_diag_iq_demodulator_q : entity general_cores.gc_sync_word_wr
      generic map (
        g_AUTO_WR   => false,
        g_WIDTH     => g_ADC_DATA_WIDTH+1
      )
      port map (
        clk_in_i    => clk_sampling_i,
        rst_in_n_i  => not rst_sys_i,
        clk_out_i   => clk_sys_i,
        rst_out_n_i => not rst_sys_i,
        data_i      => slow_diag_iq_demodulator_q_arr(chan),
        wr_i        => slow_diag_iq_demodulator_q_valid_arr(chan),
        busy_o      => open,
        ack_o       => open,
        data_o      => wb_slow_diag_iq_demodulator_q_arr(chan),
        wr_o        => open
      );
  end generate gen_slow_diagnostics;

  ------------------------------------------------------------------------------
  -- Wishbone ABI for slow diagnostics
  ------------------------------------------------------------------------------
  cmp_wb_llrf_3hc_dsp_diag_regs : entity general_cores.wb_llrf_3hc_dsp_diag_regs
    port map (
      rst_n_i   => not rst_sys_i,
      clk_i     => clk_sys_i,
      wb_i      => wb_i,
      wb_o      => wb_o,
      io_intf_i => wb_llrf_3hc_dsp_diag_regs_io_intf_i
    );

  ------------------------------------------------------------------------------
  -- Connections between slow diagnostics and its Wishbone ABI
  ------------------------------------------------------------------------------
  wb_llrf_3hc_dsp_diag_regs_io_intf_i <= (
      ch_0_rf_measurement_adc =>
      f_align_lsb_32(wb_slow_diag_adc_data_arr(0)),
    ch_0_rf_measurement_iq_demodulator_i =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_i_arr(0)),
    ch_0_rf_measurement_iq_demodulator_q =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_q_arr(0)),
    ch_1_rf_measurement_adc =>
      f_align_lsb_32(wb_slow_diag_adc_data_arr(1)),
    ch_1_rf_measurement_iq_demodulator_i =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_i_arr(1)),
    ch_1_rf_measurement_iq_demodulator_q =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_q_arr(1)),
    ch_2_rf_measurement_adc =>
      f_align_lsb_32(wb_slow_diag_adc_data_arr(2)),
    ch_2_rf_measurement_iq_demodulator_i =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_i_arr(2)),
    ch_2_rf_measurement_iq_demodulator_q =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_q_arr(2)),
    ch_3_rf_measurement_adc =>
      f_align_lsb_32(wb_slow_diag_adc_data_arr(3)),
    ch_3_rf_measurement_iq_demodulator_i =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_i_arr(3)),
    ch_3_rf_measurement_iq_demodulator_q =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_q_arr(3)),
    ch_4_rf_measurement_adc =>
      f_align_lsb_32(wb_slow_diag_adc_data_arr(4)),
    ch_4_rf_measurement_iq_demodulator_i =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_i_arr(4)),
    ch_4_rf_measurement_iq_demodulator_q =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_q_arr(4)),
    ch_5_rf_measurement_adc =>
      f_align_lsb_32(wb_slow_diag_adc_data_arr(5)),
    ch_5_rf_measurement_iq_demodulator_i =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_i_arr(5)),
    ch_5_rf_measurement_iq_demodulator_q =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_q_arr(5)),
    ch_6_rf_measurement_adc =>
      f_align_lsb_32(wb_slow_diag_adc_data_arr(6)),
    ch_6_rf_measurement_iq_demodulator_i =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_i_arr(6)),
    ch_6_rf_measurement_iq_demodulator_q =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_q_arr(6)),
    ch_7_rf_measurement_adc =>
      f_align_lsb_32(wb_slow_diag_adc_data_arr(7)),
    ch_7_rf_measurement_iq_demodulator_i =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_i_arr(7)),
    ch_7_rf_measurement_iq_demodulator_q =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_q_arr(7)),
    ch_8_rf_measurement_adc =>
      f_align_lsb_32(wb_slow_diag_adc_data_arr(8)),
    ch_8_rf_measurement_iq_demodulator_i =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_i_arr(8)),
    ch_8_rf_measurement_iq_demodulator_q =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_q_arr(8)),
    ch_9_rf_measurement_adc =>
      f_align_lsb_32(wb_slow_diag_adc_data_arr(9)),
    ch_9_rf_measurement_iq_demodulator_i =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_i_arr(9)),
    ch_9_rf_measurement_iq_demodulator_q =>
      f_align_lsb_32(wb_slow_diag_iq_demodulator_q_arr(9))
  );

  ------------------------------------------------------------------------------
  -- Fast diagnostics through acquisition cores
  ------------------------------------------------------------------------------
  -- TODO
end architecture structural;
