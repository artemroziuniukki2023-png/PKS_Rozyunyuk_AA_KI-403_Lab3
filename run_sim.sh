#!/usr/bin/env bash
# Симуляція I2C у GHDL. Складання виконується в ASCII-каталозі (GHDL не підтримує
# кирилицю у шляху до робочої бібліотеки), результати копіюються у sim/.
set -euo pipefail
source "${OSS_CAD:-$HOME/tools/oss-cad-suite}/environment"
HERE="$(cd "$(dirname "$0")" && pwd)"
W="$(mktemp -d /tmp/i2c_sim.XXXXXX)"
cp "$HERE"/src/*.vhd "$HERE"/tb/i2c_tb.vhd "$W"/
cd "$W"
ghdl -a --std=08 i2c_master.vhd i2c_slave.vhd i2c_top.vhd i2c_tb.vhd
ghdl -e --std=08 i2c_tb
ghdl -r --std=08 i2c_tb --vcd=i2c_tb.vcd --stop-time=3ms 2>&1 | tee sim_log.txt
mkdir -p "$HERE/sim"; cp i2c_tb.vcd sim_log.txt "$HERE/sim/"
rm -rf "$W"
