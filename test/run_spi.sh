#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p test/sim_build/spi
iverilog -g2012 -Wall -s tb_spi_peripheral \
  -o test/sim_build/spi/spi_sim src/spi_peripheral.v test/tb_spi_peripheral.v
cd test/sim_build/spi
vvp ./spi_sim "$@"
