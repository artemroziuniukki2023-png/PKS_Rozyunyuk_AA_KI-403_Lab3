-- ============================================================================
-- i2c_top.vhd - верхній модуль для синтезу: I2C master + I2C slave (адреса 0x42)
-- на спільній шині. Шина відкритого колектора реалізована як AND виходів
-- (кожен учасник керує лінією '0' або відпускає її '1').
-- ============================================================================
library ieee;
use ieee.std_logic_1164.all;

entity i2c_top is
  generic (
    CLK_FREQ : positive := 50_000_000;
    SCL_FREQ : positive := 100_000
  );
  port (
    clk     : in  std_logic;
    rst     : in  std_logic;
    start   : in  std_logic;
    rw      : in  std_logic;
    addr    : in  std_logic_vector(6 downto 0);
    wdata   : in  std_logic_vector(7 downto 0);
    busy    : out std_logic;
    done    : out std_logic;
    ack_err : out std_logic;
    rdata   : out std_logic_vector(7 downto 0);
    rvalid  : out std_logic;
    reg_q   : out std_logic_vector(7 downto 0);   -- вміст регістра slave (для спостереження)
    scl     : out std_logic;                       -- стан шини SCL
    sda     : out std_logic                        -- стан шини SDA
  );
end entity i2c_top;

architecture rtl of i2c_top is
  signal m_scl, m_sda, s_sda : std_logic;
  signal bus_sda             : std_logic;
  signal reg_r               : std_logic_vector(7 downto 0) := x"00";
  signal wr_data             : std_logic_vector(7 downto 0);
  signal wr_strobe, hit      : std_logic;
begin
  bus_sda <= m_sda and s_sda;

  u_m : entity work.i2c_master
    generic map (CLK_FREQ => CLK_FREQ, SCL_FREQ => SCL_FREQ)
    port map (clk => clk, rst => rst, start => start, rw => rw, addr => addr, wdata => wdata,
              busy => busy, done => done, ack_err => ack_err, rdata => rdata, rvalid => rvalid,
              scl_o => m_scl, sda_o => m_sda, sda_i => bus_sda);

  u_s : entity work.i2c_slave
    generic map (ADDR => "1000010")
    port map (clk => clk, rst => rst, scl_i => m_scl, sda_i => bus_sda, sda_o => s_sda,
              wr_data => wr_data, wr_strobe => wr_strobe, rd_data => reg_r, addr_hit => hit);

  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then reg_r <= x"00";
      elsif wr_strobe = '1' then reg_r <= wr_data;
      end if;
    end if;
  end process;

  reg_q <= reg_r;
  scl   <= m_scl;
  sda   <= bus_sda;
end architecture rtl;
