--------------------------------------------------------------------------------
-- Title        : 3rd Hamonic Low-Level Radio Frequency LT/UACQ Test Wrapper
-- Project      : 3rd Hamonic Low-Level Radio Frequency
--------------------------------------------------------------------------------
-- File         : custom_logic_wrapper.vhd
-- Author       : Guilherme Ricioli Cruz
-- Company      : CNPEM
-- Platform     : Synthesis
-- Standard     : VHDL'08
--------------------------------------------------------------------------------
-- Description  : ESSFFW custom-logic wrapper used to validate the migrated
--                build with a deterministic Fs/4 test source, a Wishbone 2D
--                linear transform and a Wishbone acquisition core.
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

entity custom_logic_wrapper is
  port (
    framework_core_i  : in  t_intf_core_to_cstmlog;
    framework_core_o  : out t_intf_cstmlog_to_core
  );
end entity custom_logic_wrapper;

architecture structural of custom_logic_wrapper is
  ------------------------------------------------------------------------------
  -- Address map relative to the custom-logic window
  --
  -- Local 0x00000000-0x000FFFFF: integration diagnostics / reserved
  -- Local 0x00100000-0x001FFFFF: 2D linear transformation
  -- Local 0x00200000-0x003FFFFF: acquisition registers and data memory
  --
  -- CSTMLOG_BASE_ADDR = 0x00C00000, therefore the corresponding BAR0 offsets
  -- are 0x00C00000, 0x00D00000 and 0x00E00000.
  ------------------------------------------------------------------------------
  constant c_CSTMLOG_WINDOW_SIZE   : unsigned(31 downto 0) := x"00400000";
  constant c_LT_BASE_ADDR          : unsigned(31 downto 0) := x"00100000";
  constant c_ACQUISITION_BASE_ADDR : unsigned(31 downto 0) := x"00200000";
  constant c_TEST_SIGNATURE        : std_logic_vector(31 downto 0) := x"4C545541";
  constant c_TEST_VERSION          : std_logic_vector(31 downto 0) := x"00010000";

  ------------------------------------------------------------------------------
  -- Deterministic Fs/4 stimulus
  ------------------------------------------------------------------------------
  constant c_TEST_AMPLITUDE        : signed(16 downto 0) :=
                                       to_signed(16384, 17);

  signal test_phase                : unsigned(1 downto 0) := (others => '0');
  signal test_x                    : std_logic_vector(16 downto 0) :=
                                       (others => '0');
  signal test_y                    : std_logic_vector(16 downto 0) :=
                                       (others => '0');
  signal test_valid                : std_logic := '0';

  ------------------------------------------------------------------------------
  -- AXI4-Lite-to-Wishbone bridge
  ------------------------------------------------------------------------------
  signal bridge_wb_o               : t_wishbone_master_out;
  signal bridge_wb_i               : t_wishbone_master_in;

  ------------------------------------------------------------------------------
  -- 2D linear transformation
  ------------------------------------------------------------------------------
  signal lt_wb_i                   : t_wishbone_slave_in;
  signal lt_wb_o                   : t_wishbone_slave_out;
  signal lt_x                      : std_logic_vector(15 downto 0);
  signal lt_y                      : std_logic_vector(15 downto 0);
  signal lt_valid                  : std_logic;

  ------------------------------------------------------------------------------
  -- Acquisition
  ------------------------------------------------------------------------------
  signal acquisition_wb_i          : t_wishbone_slave_in;
  signal acquisition_wb_o          : t_wishbone_slave_out;
  signal acquisition_data          : std_logic_vector(63 downto 0);
begin
  ------------------------------------------------------------------------------
  -- AXI4-Lite-to-Wishbone bridge
  --
  -- Preserve the address delivered by ESSFFW. The decoder below accepts both
  -- global BAR0 addresses and addresses already relative to the custom-logic
  -- window, then normalizes them in one place.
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
  -- Static Wishbone address decoder
  ------------------------------------------------------------------------------
  p_wishbone_decoder : process(all)
    variable v_address       : unsigned(31 downto 0);
    variable v_local_address : unsigned(31 downto 0);
  begin
    v_address := unsigned(bridge_wb_o.adr);

    --------------------------------------------------------------------------
    -- Accept either global BAR0 addresses or addresses already translated
    -- relative to the custom-logic window.
    --------------------------------------------------------------------------
    if v_address >= unsigned(ESSFFW_CSTMLOG_BASE_ADDR) and
       v_address <
         unsigned(ESSFFW_CSTMLOG_BASE_ADDR)+c_CSTMLOG_WINDOW_SIZE then
      v_local_address :=
        v_address-unsigned(ESSFFW_CSTMLOG_BASE_ADDR);
    else
      v_local_address := v_address;
    end if;

    --------------------------------------------------------------------------
    -- Wishbone slave defaults
    --------------------------------------------------------------------------
    lt_wb_i <= (
      adr => (others => '0'),
      dat => bridge_wb_o.dat,
      sel => bridge_wb_o.sel,
      cyc => '0',
      stb => '0',
      we  => bridge_wb_o.we
    );

    acquisition_wb_i <= (
      adr => (others => '0'),
      dat => bridge_wb_o.dat,
      sel => bridge_wb_o.sel,
      cyc => '0',
      stb => '0',
      we  => bridge_wb_o.we
    );

    --------------------------------------------------------------------------
    -- Return 0xFFFFFFFF for unmapped addresses and terminate the cycle.
    --------------------------------------------------------------------------
    bridge_wb_i.dat   <= (others => '1');
    bridge_wb_i.ack   <= bridge_wb_o.cyc and bridge_wb_o.stb;
    bridge_wb_i.err   <= '0';
    bridge_wb_i.rty   <= '0';
    bridge_wb_i.stall <= '0';

    --------------------------------------------------------------------------
    -- Local integration diagnostics
    --------------------------------------------------------------------------
    if v_local_address = x"00000000" then
      bridge_wb_i.dat <= c_TEST_SIGNATURE;

    elsif v_local_address = x"00000004" then
      bridge_wb_i.dat <= c_TEST_VERSION;

    elsif v_local_address = x"00000008" then
      bridge_wb_i.dat <= std_logic_vector(v_address);

    --------------------------------------------------------------------------
    -- Local 0x00100000-0x001FFFFF: 2D linear transformation
    --------------------------------------------------------------------------
    elsif v_local_address >= c_LT_BASE_ADDR and
          v_local_address < c_ACQUISITION_BASE_ADDR then
      lt_wb_i.adr <= std_logic_vector(
        v_local_address-c_LT_BASE_ADDR
      );
      lt_wb_i.cyc <= bridge_wb_o.cyc;
      lt_wb_i.stb <= bridge_wb_o.stb;

      bridge_wb_i.dat   <= lt_wb_o.dat;
      bridge_wb_i.ack   <= lt_wb_o.ack;
      bridge_wb_i.err   <= lt_wb_o.err;
      bridge_wb_i.rty   <= lt_wb_o.rty;
      bridge_wb_i.stall <= lt_wb_o.stall;

    --------------------------------------------------------------------------
    -- Local 0x00200000-0x003FFFFF: acquisition
    --------------------------------------------------------------------------
    elsif v_local_address >= c_ACQUISITION_BASE_ADDR and
          v_local_address < c_CSTMLOG_WINDOW_SIZE then
      acquisition_wb_i.adr <= std_logic_vector(
        v_local_address-c_ACQUISITION_BASE_ADDR
      );
      acquisition_wb_i.cyc <= bridge_wb_o.cyc;
      acquisition_wb_i.stb <= bridge_wb_o.stb;

      bridge_wb_i.dat   <= acquisition_wb_o.dat;
      bridge_wb_i.ack   <= acquisition_wb_o.ack;
      bridge_wb_i.err   <= acquisition_wb_o.err;
      bridge_wb_i.rty   <= acquisition_wb_o.rty;
      bridge_wb_i.stall <= acquisition_wb_o.stall;
    end if;
  end process p_wishbone_decoder;

  ------------------------------------------------------------------------------
  -- Deterministic Fs/4 source
  --
  -- Sequence: (+A,0), (0,+A), (-A,0), (0,-A)
  ------------------------------------------------------------------------------
  p_test_source : process(framework_core_i.regbus_axi_aclk)
  begin
    if rising_edge(framework_core_i.regbus_axi_aclk) then
      if framework_core_i.regbus_axi_aresetn = '0' then
        test_phase <= (others => '0');
        test_x     <= (others => '0');
        test_y     <= (others => '0');
        test_valid <= '0';
      else
        test_phase <= test_phase+1;
        test_valid <= '1';

        case test_phase is
          when "00" =>
            test_x <= std_logic_vector(c_TEST_AMPLITUDE);
            test_y <= (others => '0');
          when "01" =>
            test_x <= (others => '0');
            test_y <= std_logic_vector(c_TEST_AMPLITUDE);
          when "10" =>
            test_x <= std_logic_vector(-c_TEST_AMPLITUDE);
            test_y <= (others => '0');
          when others =>
            test_x <= (others => '0');
            test_y <= std_logic_vector(-c_TEST_AMPLITUDE);
        end case;
      end if;
    end if;
  end process p_test_source;

  ------------------------------------------------------------------------------
  -- Wishbone 2D linear transformation
  ------------------------------------------------------------------------------
  cmp_wb_2d_linear_transform : entity general_cores.wb_2d_linear_transform
    generic map (
      g_X_Y_INPUT_INTEG_WIDTH    => 17,
      g_X_Y_INPUT_FRACT_WIDTH    => 0,
      g_MATRIX_COEFF_INTEG_WIDTH => 16,
      g_MATRIX_COEFF_FRACT_WIDTH => 16,
      g_X_Y_OUTPUT_INTEG_WIDTH   => 16,
      g_X_Y_OUTPUT_FRACT_WIDTH   => 0,
      g_REGISTER_INPUT           => true,
      g_INTERFACE_MODE           => PIPELINED,
      g_ADDRESS_GRANULARITY      => BYTE
    )
    port map (
      clk_i                      => framework_core_i.regbus_axi_aclk,
      rst_i                      => not framework_core_i.regbus_axi_aresetn,
      x_i                        => test_x,
      y_i                        => test_y,
      valid_i                    => test_valid,
      x_o                        => lt_x,
      y_o                        => lt_y,
      valid_o                    => lt_valid,
      wb_i                       => lt_wb_i,
      wb_o                       => lt_wb_o
    );

  ------------------------------------------------------------------------------
  -- Pack the LT output as two signed 32-bit components
  ------------------------------------------------------------------------------
  acquisition_data <=
    std_logic_vector(resize(signed(lt_x), 32)) &
    std_logic_vector(resize(signed(lt_y), 32));

  ------------------------------------------------------------------------------
  -- Wishbone acquisition
  ------------------------------------------------------------------------------
  cmp_wb_acquisition : entity general_cores.wb_acquisition
    generic map (
      g_MAX_SAMPLES         => 1024,
      g_SAMPLE_WIDTH        => 64,
      g_INTERFACE_MODE      => PIPELINED,
      g_ADDRESS_GRANULARITY => BYTE
    )
    port map (
      clk_i                 => framework_core_i.regbus_axi_aclk,
      rst_i                 => not framework_core_i.regbus_axi_aresetn,
      trigger_i             => '0',
      valid_i               => lt_valid,
      data_i                => acquisition_data,
      wb_i                  => acquisition_wb_i,
      wb_o                  => acquisition_wb_o
    );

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
