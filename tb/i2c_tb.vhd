-- ============================================================================
-- i2c_tb.vhd - тестбенч I2C (master + slave з адресою 0x42)
-- Тест 1: master -> slave: запис байтів 0xA5, 0x00, 0xFF, 0x3C; slave має зберегти значення.
-- Тест 2: master <- slave: зворотне читання записаних значень.
-- Тест 3: невірна адреса (0x13) - очікується NACK (ack_err = '1'), регістр не змінюється.
-- Тест 4: "зовнішній" master (побітова модель у тестбенчі, не наш master) пише в slave
--         й читає з нього - перевірка slave незалежно від master.
-- Незалежний монітор шини (bus_monitor) розбирає кожну транзакцію й перевіряє:
--   START/STOP, адресу, біт R/W, підтвердження, байт даних та період SCL (10 мкс).
-- ============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity i2c_tb is
end entity i2c_tb;

architecture sim of i2c_tb is
  constant CLK_PERIOD : time := 20 ns;       -- 50 МГц
  constant SCL_PERIOD : time := 10 us;       -- 100 кГц
  constant SLAVE_ADDR : std_logic_vector(6 downto 0) := "1000010";   -- 0x42

  signal clk, rst : std_logic := '0';
  signal start, rw : std_logic := '0';
  signal addr  : std_logic_vector(6 downto 0) := (others => '0');
  signal wdata : std_logic_vector(7 downto 0) := (others => '0');
  signal busy, done, ack_err, rvalid : std_logic;
  signal rdata : std_logic_vector(7 downto 0);
  signal reg_q : std_logic_vector(7 downto 0);
  signal scl, sda : std_logic;

  -- сигнали "зовнішнього" master-а (побітове керування шиною)
  signal bb_scl, bb_sda : std_logic := '1';
  signal bb_active : boolean := false;
  -- сигнали master-а DUT та шини
  signal m_scl, m_sda, s_sda, bus_sda : std_logic;
  signal wr_data : std_logic_vector(7 downto 0);
  signal wr_strobe, hit : std_logic;
  signal reg_r : std_logic_vector(7 downto 0) := x"00";

  -- очікування для монітора
  signal exp_addr : std_logic_vector(6 downto 0) := (others => '0');
  signal exp_rw   : std_logic := '0';
  signal exp_data : std_logic_vector(7 downto 0) := (others => '0');
  signal exp_ack0 : std_logic := '0';       -- очікуване підтвердження адреси ('0' = ACK)
  signal mon_en   : boolean := false;
  signal mon_cnt  : integer := 0;

  signal mon_err : integer := 0;
  signal sim_done : boolean := false;

  function str(v : std_logic_vector) return string is
    variable n : integer := to_integer(unsigned(v));
    constant hex : string(1 to 16) := "0123456789ABCDEF";
  begin
    if v'length = 8 then return "0x" & hex(n / 16 + 1) & hex(n mod 16 + 1);
    else return "0x" & hex(n / 16 + 1) & hex(n mod 16 + 1); end if;
  end function;
begin
  clk <= not clk after CLK_PERIOD / 2 when not sim_done else clk;

  -- --------------------------- шина (відкритий колектор + підтягування) -------
  scl     <= m_scl and bb_scl;
  bus_sda <= m_sda and s_sda and bb_sda;
  sda     <= bus_sda;

  dut_m : entity work.i2c_master
    generic map (CLK_FREQ => 50_000_000, SCL_FREQ => 100_000)
    port map (clk => clk, rst => rst, start => start, rw => rw, addr => addr, wdata => wdata,
              busy => busy, done => done, ack_err => ack_err, rdata => rdata, rvalid => rvalid,
              scl_o => m_scl, sda_o => m_sda, sda_i => bus_sda);

  dut_s : entity work.i2c_slave
    generic map (ADDR => SLAVE_ADDR)
    port map (clk => clk, rst => rst, scl_i => scl, sda_i => bus_sda, sda_o => s_sda,
              wr_data => wr_data, wr_strobe => wr_strobe, rd_data => reg_r, addr_hit => hit);

  process (clk)            -- регістр slave (як у i2c_top)
  begin
    if rising_edge(clk) then
      if rst = '1' then reg_r <= x"00";
      elsif wr_strobe = '1' then reg_r <= wr_data;
      end if;
    end if;
  end process;
  reg_q <= reg_r;

  -- ---------------------------- незалежний монітор шини ----------------------
  bus_monitor : process
    variable b : std_logic_vector(7 downto 0);
    variable ack : std_logic;
    variable t_rise1, t_rise2 : time := 0 ns;
    variable merr : integer := 0;
  begin
    wait on sda until falling_edge(sda) and scl = '1';      -- START
    if mon_en then
      -- адреса + R/W
      for i in 7 downto 0 loop
        wait until rising_edge(scl);
        if i = 7 then t_rise1 := now; end if;
        if i = 6 then t_rise2 := now;
          assert (t_rise2 - t_rise1) = SCL_PERIOD
            report "MON: SCL period = " & time'image(t_rise2 - t_rise1) & " (expected 10 us)" severity error;
          if (t_rise2 - t_rise1) /= SCL_PERIOD then merr := merr + 1; mon_err <= merr; end if;
        end if;
        b(i) := sda;
      end loop;
      wait until rising_edge(scl); ack := sda;               -- 9-й біт: підтвердження адреси
      if b(7 downto 1) /= exp_addr or b(0) /= exp_rw then
        report "MON: address/RW " & str(b) & ", expected " & str(exp_addr & exp_rw) severity error;
        merr := merr + 1; mon_err <= merr;
      end if;
      if ack /= exp_ack0 then
        report "MON: address ACK bit = " & std_logic'image(ack) severity error;
        merr := merr + 1; mon_err <= merr;
      end if;
      if exp_ack0 = '0' then
        for i in 7 downto 0 loop wait until rising_edge(scl); b(i) := sda; end loop;
        wait until rising_edge(scl); ack := sda;
        if b /= exp_data then
          report "MON: data byte " & str(b) & ", expected " & str(exp_data) severity error;
          merr := merr + 1; mon_err <= merr;
        end if;
        if exp_rw = '0' and ack /= '0' then
          report "MON: no ACK after data byte" severity error; merr := merr + 1; mon_err <= merr;
        end if;
        if exp_rw = '1' and ack /= '1' then
          report "MON: master must answer NACK after the read byte" severity error; merr := merr + 1; mon_err <= merr;
        end if;
      end if;
      wait on sda until rising_edge(sda) and scl = '1';     -- STOP
      mon_cnt <= mon_cnt + 1;
    end if;
  end process;

  -- ------------------------------ тест-послідовність -------------------------
  stim : process
    procedure transaction(a : std_logic_vector(6 downto 0); r : std_logic; d : std_logic_vector(7 downto 0);
                          expect_nack : boolean) is
    begin
      exp_addr <= a; exp_rw <= r; exp_data <= d;
      if expect_nack then exp_ack0 <= '1'; else exp_ack0 <= '0'; end if;
      addr <= a; rw <= r; wdata <= d;
      wait until rising_edge(clk);
      start <= '1'; wait until rising_edge(clk); start <= '0';
      wait until done = '1';
      wait until rising_edge(clk);
    end procedure;

    -- побітова модель зовнішнього master-а (напряму керує шиною bb_scl/bb_sda)
    procedure bb_send_bit(v : std_logic) is
    begin
      bb_sda <= v; wait for SCL_PERIOD / 4;
      bb_scl <= '1'; wait for SCL_PERIOD / 2;
      bb_scl <= '0'; wait for SCL_PERIOD / 4;
    end procedure;
    procedure bb_get_bit(v : out std_logic) is
    begin
      bb_sda <= '1'; wait for SCL_PERIOD / 4;
      bb_scl <= '1'; wait for SCL_PERIOD / 4;
      v := bus_sda; wait for SCL_PERIOD / 4;
      bb_scl <= '0'; wait for SCL_PERIOD / 4;
    end procedure;
    procedure bb_start is
    begin
      bb_sda <= '1'; bb_scl <= '1'; wait for SCL_PERIOD / 4;
      bb_sda <= '0'; wait for SCL_PERIOD / 4;
      bb_scl <= '0'; wait for SCL_PERIOD / 4;
    end procedure;
    procedure bb_stop is
    begin
      bb_sda <= '0'; wait for SCL_PERIOD / 4;
      bb_scl <= '1'; wait for SCL_PERIOD / 4;
      bb_sda <= '1'; wait for SCL_PERIOD / 2;
    end procedure;
    procedure bb_byte_out(d : std_logic_vector(7 downto 0); a : out std_logic) is
    begin
      for i in 7 downto 0 loop bb_send_bit(d(i)); end loop;
      bb_get_bit(a);
    end procedure;
    procedure bb_byte_in(d : out std_logic_vector(7 downto 0)) is
      variable bit_v : std_logic;
    begin
      for i in 7 downto 0 loop bb_get_bit(bit_v); d(i) := bit_v; end loop;
      bb_send_bit('1');                          -- NACK: master завершує читання
    end procedure;

    type byte_arr is array (0 to 3) of std_logic_vector(7 downto 0);
    constant TV : byte_arr := (x"A5", x"00", x"FF", x"3C");
    variable a1, a2 : std_logic;
    variable rb : std_logic_vector(7 downto 0);
    variable err_cnt : integer := 0;
  begin
    rst <= '1'; wait for 10 * CLK_PERIOD; rst <= '0'; wait for 10 * CLK_PERIOD;
    mon_en <= true;
    report "=== Test 1/2: master writes and reads slave (0x42) ===";
    for k in TV'range loop
      transaction(SLAVE_ADDR, '0', TV(k), false);
      if ack_err /= '0' then report "T1: ack_err on write " & str(TV(k)) severity error; err_cnt := err_cnt + 1; end if;
      wait for 2 us;
      if reg_q /= TV(k) then
        report "T1: slave register = " & str(reg_q) & ", expected " & str(TV(k)) severity error; err_cnt := err_cnt + 1;
      else report "T1 OK: write " & str(TV(k)) & " -> slave register " & str(reg_q); end if;
      transaction(SLAVE_ADDR, '1', TV(k), false);
      if ack_err /= '0' then report "T2: ack_err on read" severity error; err_cnt := err_cnt + 1; end if;
      if rdata /= TV(k) then
        report "T2: read " & str(rdata) & ", expected " & str(TV(k)) severity error; err_cnt := err_cnt + 1;
      else report "T2 OK: read back " & str(rdata); end if;
    end loop;

    report "=== Test 3: wrong address 0x13 - NACK expected ===";
    transaction("0010011", '0', x"77", true);
    if ack_err /= '1' then report "T3: NACK not detected" severity error; err_cnt := err_cnt + 1;
    else report "T3 OK: ack_err = 1 (NACK for unknown address)"; end if;
    wait for 2 us;
    if reg_q /= TV(3) then report "T3: register was modified" severity error; err_cnt := err_cnt + 1;
    else report "T3 OK: slave register unchanged (" & str(reg_q) & ")"; end if;

    report "=== Test 4: external bit-banged master -> slave ===";
    mon_en <= false;
    bb_start;
    bb_byte_out(SLAVE_ADDR & '0', a1);
    bb_byte_out(x"5A", a2);
    bb_stop;
    wait for 5 us;
    if a1 /= '0' or a2 /= '0' then report "T4: slave did not ACK (a1=" & std_logic'image(a1) & ", a2=" & std_logic'image(a2) & ")" severity error; err_cnt := err_cnt + 1;
    else report "T4 OK: slave answered ACK to address and data"; end if;
    if reg_q /= x"5A" then report "T4: register = " & str(reg_q) severity error; err_cnt := err_cnt + 1;
    else report "T4 OK: slave register = " & str(reg_q); end if;
    bb_start;
    bb_byte_out(SLAVE_ADDR & '1', a1);
    bb_byte_in(rb);
    bb_stop;
    wait for 5 us;
    if a1 /= '0' then report "T4: slave did not ACK the read address" severity error; err_cnt := err_cnt + 1; end if;
    if rb /= x"5A" then report "T4: read " & str(rb) severity error; err_cnt := err_cnt + 1;
    else report "T4 OK: external master read " & str(rb); end if;

    wait for 20 us;
    if mon_cnt /= 9 then report "MON: analysed " & integer'image(mon_cnt) & " transactions, expected 9" severity error; err_cnt := err_cnt + 1; end if;
    if err_cnt + mon_err = 0 then
      report "TEST PASSED: all checks OK (transactions verified by monitor: " & integer'image(mon_cnt) & ")";
    else
      report "TEST FAILED: errors = " & integer'image(err_cnt + mon_err) severity failure;
    end if;
    sim_done <= true;
    wait;
  end process;
end architecture sim;
