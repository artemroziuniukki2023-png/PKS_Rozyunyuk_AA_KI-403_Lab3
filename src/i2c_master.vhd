-- ============================================================================
-- i2c_master.vhd - I2C Master (стандартний режим 100 кГц, 7-бітна адреса)
-- Виконує одну транзакцію за імпульс start:
--   запис :  START | ADDR+W | ACK | DATA | ACK | STOP
--   читання: START | ADDR+R | ACK | DATA | NACK | STOP
-- Лінії двопровідного інтерфейсу моделюються як "відкритий колектор":
--   *_o = '0' - тягнути лінію до землі, *_o = '1' - відпустити лінію
--   (її підтягує резистор). Шина = AND усіх виходів (див. i2c_top / тестбенч).
-- Тривалість півперіоду SCL ділиться на дві чверті: кожен біт = 4 "чверті"
--   q0 - встановити SDA (SCL=0), q1 - SCL: 0->1, q2 - SCL=1 (вибірка SDA),
--   q3 - SCL: 1->0.
-- ============================================================================
library ieee;
use ieee.std_logic_1164.all;

entity i2c_master is
  generic (
    CLK_FREQ : positive := 50_000_000;   -- частота системного такту, Гц
    SCL_FREQ : positive := 100_000       -- частота SCL, Гц
  );
  port (
    clk     : in  std_logic;                      -- системний такт
    rst     : in  std_logic;                      -- синхронне скидання (активний '1')
    start   : in  std_logic;                      -- імпульс: почати транзакцію
    rw      : in  std_logic;                      -- '0' - запис, '1' - читання
    addr    : in  std_logic_vector(6 downto 0);   -- 7-бітна адреса пристрою
    wdata   : in  std_logic_vector(7 downto 0);   -- байт для запису
    busy    : out std_logic;                      -- транзакція виконується
    done    : out std_logic;                      -- імпульс: транзакцію завершено
    ack_err : out std_logic;                      -- '1' - не було підтвердження (NACK)
    rdata   : out std_logic_vector(7 downto 0);   -- прочитаний байт
    rvalid  : out std_logic;                      -- імпульс: rdata дійсний
    scl_o   : out std_logic;                      -- керування SCL (відкритий колектор)
    sda_o   : out std_logic;                      -- керування SDA (відкритий колектор)
    sda_i   : in  std_logic                       -- стан лінії SDA
  );
end entity i2c_master;

architecture rtl of i2c_master is
  constant QTR : positive := CLK_FREQ / (4 * SCL_FREQ);   -- тактів у чверті біта

  type state_t is (IDLE, START1, START2, TX_BIT, RX_ACK, RX_BIT, TX_ACK, STOP1, STOP2, STOP3);
  signal state   : state_t := IDLE;

  signal cnt     : integer range 0 to QTR - 1 := 0;     -- лічильник чверті
  signal q       : integer range 0 to 3 := 0;           -- номер чверті в біті
  signal bitc    : integer range 0 to 7 := 7;           -- номер біта в байті
  signal sr      : std_logic_vector(7 downto 0) := (others => '0');  -- зсувний регістр
  signal rw_r    : std_logic := '0';
  signal addr_r  : std_logic_vector(6 downto 0) := (others => '0');
  signal wdata_r : std_logic_vector(7 downto 0) := (others => '0');
  signal in_addr : std_logic := '1';                    -- '1' - передається байт адреси
  signal err_r   : std_logic := '0';
  signal scl_r   : std_logic := '1';
  signal sda_r   : std_logic := '1';
  signal sda_s1, sda_s2 : std_logic := '1';             -- синхронізатор входу SDA
begin
  scl_o <= scl_r;
  sda_o <= sda_r;
  busy  <= '0' when state = IDLE else '1';

  process (clk)
    variable tick : boolean;
  begin
    if rising_edge(clk) then
      done   <= '0';
      rvalid <= '0';
      sda_s1 <= sda_i;
      sda_s2 <= sda_s1;
      tick := false;

      if rst = '1' then
        state <= IDLE; cnt <= 0; q <= 0; scl_r <= '1'; sda_r <= '1'; err_r <= '0'; ack_err <= '0';
      else
        if state = IDLE then
          cnt <= 0;
          if start = '1' then               -- прийняти запит і підготувати транзакцію
            rw_r <= rw; addr_r <= addr; wdata_r <= wdata; err_r <= '0';
            state <= START1;
          end if;
        elsif cnt = QTR - 1 then
          cnt <= 0; tick := true;
        else
          cnt <= cnt + 1;
        end if;

        if tick then
          case state is
            when START1 =>                  -- START: SDA 1->0 при SCL=1
              sda_r <= '0';
              state <= START2;
            when START2 =>                  -- опустити SCL, завантажити адресу+R/W
              scl_r <= '0';
              sr <= addr_r & rw_r; bitc <= 7; q <= 0; in_addr <= '1';
              state <= TX_BIT;

            when TX_BIT =>                  -- передача біта (старший розряд першим)
              case q is
                when 0 => sda_r <= sr(7);   q <= 1;
                when 1 => scl_r <= '1';     q <= 2;
                when 2 =>                   q <= 3;
                when 3 =>
                  scl_r <= '0'; sr <= sr(6 downto 0) & '0'; q <= 0;
                  if bitc = 0 then state <= RX_ACK; else bitc <= bitc - 1; end if;
              end case;

            when RX_ACK =>                  -- слот підтвердження: ведений тягне SDA вниз
              case q is
                when 0 => sda_r <= '1';     q <= 1;
                when 1 => scl_r <= '1';     q <= 2;
                when 2 =>
                  if sda_s2 = '1' then err_r <= '1'; end if;   -- NACK
                  q <= 3;
                when 3 =>
                  scl_r <= '0'; q <= 0;
                  if err_r = '1' then
                    state <= STOP1;         -- немає підтвердження - завершити
                  elsif in_addr = '1' then
                    in_addr <= '0'; bitc <= 7;
                    if rw_r = '0' then sr <= wdata_r; state <= TX_BIT;
                    else               sr <= (others => '0'); state <= RX_BIT;
                    end if;
                  else
                    state <= STOP1;         -- байт даних підтверджено
                  end if;
              end case;

            when RX_BIT =>                  -- приймання біта від веденого
              case q is
                when 0 => sda_r <= '1';     q <= 1;
                when 1 => scl_r <= '1';     q <= 2;
                when 2 => sr <= sr(6 downto 0) & sda_s2; q <= 3;
                when 3 =>
                  scl_r <= '0'; q <= 0;
                  if bitc = 0 then state <= TX_ACK; else bitc <= bitc - 1; end if;
              end case;

            when TX_ACK =>                  -- NACK (єдиний байт) - master відпускає SDA
              case q is
                when 0 => sda_r <= '1';     q <= 1;
                when 1 => scl_r <= '1';     q <= 2;
                when 2 =>                   q <= 3;
                when 3 =>
                  scl_r <= '0'; q <= 0;
                  rdata <= sr; rvalid <= '1'; state <= STOP1;
              end case;

            when STOP1 => sda_r <= '0'; state <= STOP2;     -- SDA=0 при SCL=0
            when STOP2 => scl_r <= '1'; state <= STOP3;     -- SCL: 0->1
            when STOP3 =>                                   -- STOP: SDA 0->1 при SCL=1
              sda_r <= '1'; ack_err <= err_r; done <= '1'; state <= IDLE;
            when others => state <= IDLE;
          end case;
        end if;
      end if;
    end if;
  end process;
end architecture rtl;
