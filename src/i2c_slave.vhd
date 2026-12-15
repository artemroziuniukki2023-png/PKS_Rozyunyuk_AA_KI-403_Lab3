-- ============================================================================
-- i2c_slave.vhd - I2C Slave з одним 8-бітним регістром
--   Запис (R/W=0): байт даних зберігається в регістрі reg_q (імпульс wr_strobe).
--   Читання (R/W=1): повертається значення rd_data (у top - reg_q).
-- Адресу задає узагальнення ADDR. Входи scl_i/sda_i синхронізуються тригерами,
-- бо шина асинхронна відносно системного такту. Вихід sda_o - відкритий колектор.
-- Біти приймаються по фронту SCL, нові біти виставляються після спаду SCL.
-- ============================================================================
library ieee;
use ieee.std_logic_1164.all;

entity i2c_slave is
  generic (ADDR : std_logic_vector(6 downto 0) := "1000010");   -- 0x42
  port (
    clk       : in  std_logic;
    rst       : in  std_logic;
    scl_i     : in  std_logic;                       -- лінія SCL
    sda_i     : in  std_logic;                       -- лінія SDA
    sda_o     : out std_logic;                       -- '0' - тягнути SDA вниз
    wr_data   : out std_logic_vector(7 downto 0);    -- записаний байт
    wr_strobe : out std_logic;                       -- імпульс: отримано байт
    rd_data   : in  std_logic_vector(7 downto 0);    -- байт для читання master-ом
    addr_hit  : out std_logic                        -- імпульс: адресу розпізнано
  );
end entity i2c_slave;

architecture rtl of i2c_slave is
  type state_t is (IDLE, ADDR_RX, ADDR_ACK1, ADDR_ACK2, WR_RX, WR_ACK1, WR_ACK2,
                   RD_TX, RD_ACK, RD_ACK2);
  signal state  : state_t := IDLE;
  signal scl_s  : std_logic_vector(2 downto 0) := (others => '1');   -- синхронізатор
  signal sda_s  : std_logic_vector(2 downto 0) := (others => '1');
  signal bitc   : integer range 0 to 8 := 0;
  signal sr     : std_logic_vector(7 downto 0) := (others => '0');
  signal tx     : std_logic_vector(7 downto 0) := (others => '1');
  signal rw_f   : std_logic := '0';
  signal match  : std_logic := '0';
  signal ack_m  : std_logic := '0';
  signal sda_r  : std_logic := '1';
begin
  sda_o <= sda_r;

  process (clk)
    variable scl_rise, scl_fall, start_d, stop_d : boolean;
    variable nsr : std_logic_vector(7 downto 0);
  begin
    if rising_edge(clk) then
      scl_s <= scl_s(1 downto 0) & scl_i;
      sda_s <= sda_s(1 downto 0) & sda_i;
      wr_strobe <= '0';
      addr_hit  <= '0';

      scl_rise := scl_s(1) = '1' and scl_s(2) = '0';
      scl_fall := scl_s(1) = '0' and scl_s(2) = '1';
      start_d  := scl_s(1) = '1' and sda_s(1) = '0' and sda_s(2) = '1';   -- SDA спад при SCL=1
      stop_d   := scl_s(1) = '1' and sda_s(1) = '1' and sda_s(2) = '0';   -- SDA зростання при SCL=1

      if rst = '1' then
        state <= IDLE; sda_r <= '1'; bitc <= 0;
      elsif start_d then                       -- (повторний) START
        state <= ADDR_RX; bitc <= 0; sda_r <= '1';
      elsif stop_d then
        state <= IDLE; sda_r <= '1';
      else
        case state is
          when IDLE => sda_r <= '1';

          when ADDR_RX =>                      -- приймання байта адреси + R/W
            if scl_rise then
              nsr := sr(6 downto 0) & sda_s(1);
              sr  <= nsr;
              if bitc = 7 then
                rw_f  <= nsr(0);
                if nsr(7 downto 1) = ADDR then match <= '1'; else match <= '0'; end if;
                state <= ADDR_ACK1;
              else
                bitc <= bitc + 1;
              end if;
            end if;

          when ADDR_ACK1 =>                    -- після спаду SCL: виставити ACK
            if scl_fall then
              if match = '1' then sda_r <= '0'; addr_hit <= '1'; else sda_r <= '1'; end if;
              state <= ADDR_ACK2;
            end if;

          when ADDR_ACK2 =>                    -- після спаду 9-го SCL: зняти ACK
            if scl_fall then
              if match = '0' then
                sda_r <= '1'; state <= IDLE;
              elsif rw_f = '0' then
                sda_r <= '1'; bitc <= 0; state <= WR_RX;
              else
                tx <= rd_data(6 downto 0) & '1'; sda_r <= rd_data(7);   -- перший біт даних
                bitc <= 0; state <= RD_TX;
              end if;
            end if;

          when WR_RX =>                        -- приймання байта даних
            if scl_rise then
              nsr := sr(6 downto 0) & sda_s(1);
              sr  <= nsr;
              if bitc = 7 then
                wr_data <= nsr; wr_strobe <= '1';
                state <= WR_ACK1;
              else
                bitc <= bitc + 1;
              end if;
            end if;

          when WR_ACK1 =>
            if scl_fall then sda_r <= '0'; state <= WR_ACK2; end if;
          when WR_ACK2 =>
            if scl_fall then sda_r <= '1'; bitc <= 0; state <= WR_RX; end if;

          when RD_TX =>                        -- передача байта master-у
            if scl_rise then
              bitc <= bitc + 1;
            elsif scl_fall then
              if bitc = 8 then                 -- 8 бітів передано - відпустити SDA
                sda_r <= '1'; state <= RD_ACK;
              else
                sda_r <= tx(7); tx <= tx(6 downto 0) & '1';
              end if;
            end if;

          when RD_ACK =>                       -- прочитати ACK/NACK master-а
            if scl_rise then
              ack_m <= not sda_s(1);           -- '1' = ACK (master хоче ще байт)
              state <= RD_ACK2;
            end if;
          when RD_ACK2 =>
            if scl_fall then
              if ack_m = '1' then
                tx <= rd_data(6 downto 0) & '1'; sda_r <= rd_data(7); bitc <= 0; state <= RD_TX;
              else
                state <= IDLE;
              end if;
            end if;
        end case;
      end if;
    end if;
  end process;
end architecture rtl;
