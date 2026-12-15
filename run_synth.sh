#!/usr/bin/env bash
# Синтез I2C для Lattice iCE40 HX8K (Yosys + GHDL-плагін) та часовий аналіз (nextpnr-ice40).
# Цільова ПЛІС: iCE40 HX8K (ct256). Частота такту в обмеженні: 50 МГц.
set -euo pipefail
source "${OSS_CAD:-$HOME/tools/oss-cad-suite}/environment"
HERE="$(cd "$(dirname "$0")" && pwd)"
FREQ="${FREQ:-50}"
W="$(mktemp -d /tmp/i2c_synth.XXXXXX)"
cp "$HERE"/src/*.vhd "$W"/
cd "$W"
yosys -m ghdl -l yosys.log -p "ghdl --std=08 i2c_master.vhd i2c_slave.vhd i2c_top.vhd -e i2c_top; synth_ice40 -top i2c_top -json i2c.json; stat" >/dev/null
nextpnr-ice40 --hx8k --package ct256 --json i2c.json --freq "$FREQ" --placer heap --seed 1 --log nextpnr.log --pcf-allow-unconstrained >/dev/null 2>&1 || true
mkdir -p "$HERE/synth"
cp yosys.log nextpnr.log "$HERE/synth/"
rm -rf "$W"
