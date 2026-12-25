ION ?= $(if $(wildcard build/ion-sdk/ion),build/ion-sdk/ion,ion)
ION_REV := 22b86ab71642055909c1bc7bb366f55cc73e7658
RTL := $(wildcard rtl/*.v)

.PHONY: sdk firmware test timing
firmware:
	$(ION) build

sdk: build/ion-sdk/ion

build/ion-sdk/ion:
	mkdir -p build
	git init -q build/ion-src
	git -C build/ion-src fetch --depth 1 https://github.com/astonikum/ion.git $(ION_REV)
	git -C build/ion-src switch --detach $(ION_REV)
	$(MAKE) -C build/ion-src -f ../../Makefile bootstrap-ion

.PHONY: bootstrap-ion
bootstrap-ion:
	bash bootstrap/build.sh ../ion-sdk

test: firmware
	iverilog -g2012 -Wall -s tb -o build/tb $(RTL) sim/tb.sv
	vvp build/tb

timing: build/xdcp16.json
	nextpnr-ice40 --hx8k --package ct256 --json $< --freq 25 --seed 1 --pcf-allow-unconstrained --report build/timing.json -l build/pnr.log

build/xdcp16.json: $(RTL) Makefile
	mkdir -p build
	yosys -ql build/synth.log -p 'synth_ice40 -top xdcp16 -json $@' $(RTL)
