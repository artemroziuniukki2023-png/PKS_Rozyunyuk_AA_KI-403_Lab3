#!/usr/bin/env bash
# Мутаційна перевірка тестбенча: у копію проєкту вносяться навмисні помилки,
# тестбенч повинен їх виявляти (TEST FAILED). Результат - у sim/mutation_log.txt.
set -uo pipefail
source "${OSS_CAD:-$HOME/tools/oss-cad-suite}/environment"
HERE="$(cd "$(dirname "$0")" && pwd)"
LOG="$HERE/sim/mutation_log.txt"; : > "$LOG"
run_mut() {   # $1 - назва, $2 - файл, $3 - що замінити, $4 - на що
  W="$(mktemp -d /tmp/i2c_mut.XXXXXX)"
  cp "$HERE"/src/*.vhd "$HERE"/tb/i2c_tb.vhd "$W"/
  python3 - "$W/$2" "$3" "$4" <<'PY'
import sys
p, a, b = sys.argv[1:]
s = open(p, encoding='utf8').read()
assert a in s, 'pattern not found: ' + a
open(p, 'w', encoding='utf8').write(s.replace(a, b, 1))
PY
  echo "### Мутація: $1" >> "$LOG"
  ( cd "$W" && ghdl -a --std=08 i2c_master.vhd i2c_slave.vhd i2c_top.vhd i2c_tb.vhd >/dev/null 2>&1 \
      && ghdl -e --std=08 i2c_tb >/dev/null 2>&1 \
      && ghdl -r --std=08 i2c_tb --stop-time=3ms 2>&1 | grep -E "error|FAILED|PASSED" | sed -E 's/^[^ ]*:[0-9]+:[0-9]+:@/@/' | head -5 ) >> "$LOG"
  echo >> "$LOG"; rm -rf "$W"
}
run_mut "master передає біти у зворотному порядку (LSB першим)" i2c_master.vhd "when 0 => sda_r <= sr(7);   q <= 1;" "when 0 => sda_r <= sr(0);   q <= 1;"
run_mut "slave ніколи не підтверджує адресу" i2c_slave.vhd "if match = '1' then sda_r <= '0'; addr_hit <= '1'; else sda_r <= '1'; end if;" "sda_r <= '1';"
run_mut "частота SCL удвічі більша за очікувану" i2c_tb.vhd "generic map (CLK_FREQ => 50_000_000, SCL_FREQ => 100_000)" "generic map (CLK_FREQ => 50_000_000, SCL_FREQ => 200_000)"
run_mut "slave ігнорує запис (регістр не оновлюється)" i2c_slave.vhd "wr_data <= nsr; wr_strobe <= '1';" "wr_data <= nsr;"
cat "$LOG"
