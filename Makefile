# ============================================================================
# ble-chip Makefile
# 目标：BLE 数字基带/Link Layer/SoC 仿真（iverilog）、Yosys sky130 综合、
#       RF 前端 ngspice 表征、magic 版图
# 推荐在 IIC-OSIC-TOOLS 容器内执行（make container-* 自动包装 docker run）
# ============================================================================

RTL     := rtl
TB      := tb
IVERILOG:= iverilog
VVP     := vvp
YOSYS   := yosys
OUT     := build

# ---------------- RTL 源文件 ----------------
PHY_SRC := $(RTL)/ble_whitening.v $(RTL)/ble_crc24.v \
           $(RTL)/ble_gfsk_mod.v $(RTL)/ble_gfsk_demod.v
LL_SRC  := $(PHY_SRC) $(RTL)/ble_phy_tx.v $(RTL)/ble_phy_rx.v $(RTL)/ble_ll.v
CTRL_SRC:= $(LL_SRC) $(RTL)/ble_controller.v
SOC_SRC := $(CTRL_SRC) $(RTL)/picorv32.v $(RTL)/ble_ram.v $(RTL)/ble_soc_top.v

# ---------------- 测试平台 ----------------
TB_WHITENING := $(TB)/tb_whitening.v
TB_CRC       := $(TB)/tb_crc24.v
TB_GFSK      := $(TB)/tb_gfsk.v
TB_PHY       := $(TB)/tb_phy_loopback.v
TB_LL        := $(TB)/tb_ll_adv.v
TB_SOC       := $(TB)/tb_soc.v

SIM_WHITENING := $(OUT)/sim_whitening
SIM_CRC       := $(OUT)/sim_crc
SIM_GFSK      := $(OUT)/sim_gfsk
SIM_PHY       := $(OUT)/sim_phy
SIM_LL        := $(OUT)/sim_ll
SIM_SOC       := $(OUT)/sim_soc

.PHONY: all sim sim-whitening sim-crc sim-gfsk sim-phy sim-ll sim-soc \
        synth clean container container-cmd container-sim container-synth \
        rf rf-all rf-lna rf-vco rf-pa rf-plot docs

all: sim

# ---------------- 仿真 ----------------
$(OUT):
	mkdir -p $(OUT)

$(SIM_WHITENING): $(RTL)/ble_whitening.v $(TB_WHITENING) | $(OUT)
	$(IVERILOG) -g2005-sv -Wall -I $(RTL) -I $(TB) -o $@ $(TB_WHITENING) $(RTL)/ble_whitening.v

$(SIM_CRC): $(RTL)/ble_crc24.v $(TB_CRC) | $(OUT)
	$(IVERILOG) -g2005-sv -Wall -I $(RTL) -I $(TB) -o $@ $(TB_CRC) $(RTL)/ble_crc24.v

$(SIM_GFSK): $(RTL)/ble_gfsk_mod.v $(RTL)/ble_gfsk_demod.v $(TB_GFSK) | $(OUT)
	$(IVERILOG) -g2005-sv -Wall -I $(RTL) -I $(TB) -o $@ $(TB_GFSK) $(RTL)/ble_gfsk_mod.v $(RTL)/ble_gfsk_demod.v

$(SIM_PHY): $(PHY_SRC) $(RTL)/ble_phy_tx.v $(RTL)/ble_phy_rx.v $(TB_PHY) | $(OUT)
	$(IVERILOG) -g2005-sv -Wall -I $(RTL) -I $(TB) -o $@ $(TB_PHY) $(PHY_SRC) $(RTL)/ble_phy_tx.v $(RTL)/ble_phy_rx.v

$(SIM_LL): $(LL_SRC) $(TB_LL) | $(OUT)
	$(IVERILOG) -g2005-sv -Wall -I $(RTL) -I $(TB) -o $@ $(TB_LL) $(LL_SRC)

$(SIM_SOC): $(SOC_SRC) $(TB_SOC) $(OUT)/fw.hex | $(OUT)
	$(IVERILOG) -g2005-sv -Wall -I $(RTL) -I $(TB) -o $@ $(TB_SOC) $(SOC_SRC)

$(OUT)/fw.hex: sw/fw.S scripts/gen_fw.py | $(OUT)
	python3 scripts/gen_fw.py sw/fw.S $(OUT)/fw.hex

sim-whitening: $(SIM_WHITENING)
	$(VVP) $(SIM_WHITENING)

sim-crc: $(SIM_CRC)
	$(VVP) $(SIM_CRC)

sim-gfsk: $(SIM_GFSK)
	$(VVP) $(SIM_GFSK)

sim-phy: $(SIM_PHY)
	$(VVP) $(SIM_PHY)

sim-ll: $(SIM_LL)
	$(VVP) $(SIM_LL)

sim-soc: $(SIM_SOC)
	$(VVP) $(SIM_SOC)

sim: sim-whitening sim-crc sim-gfsk sim-phy sim-ll sim-soc
	@echo "ALL SIMULATIONS PASS"

# ---------------- Yosys 逻辑综合（sky130_fd_sc_hd） ----------------
synth:
	bash syn/run_synth.sh

# ---------------- RF 前端 ngspice 表征 ----------------
rf-lna:
	bash rf/run_rf.sh lna
rf-vco:
	bash rf/run_rf.sh vco
rf-pa:
	bash rf/run_rf.sh pa
rf: rf-lna rf-vco rf-pa

# ---------------- magic 版图 ----------------
layout:
	bash layout/run_layout.sh

# ---------------- IIC-OSIC-TOOLS 容器包装 ----------------
CONTAINER_IMAGE ?= hpretl/iic-osic-tools:latest
CONTAINER_MOUNT ?= /foss/designs/ble-chip

container:
	@echo "用法: make container-cmd CMD='<shell命令>'"
	@echo "示例: make container-cmd CMD='make sim'"
	@echo "      make container-cmd CMD='make synth'"

container-cmd:
	@test -n "$(CMD)" || (echo "需要 CMD 变量"; exit 1)
	./scripts/run_in_container.sh "$(CMD)"

container-sim:
	./scripts/run_in_container.sh "make sim"

container-synth:
	./scripts/run_in_container.sh "make synth"

# ---------------- 清理 ----------------
clean:
	rm -rf $(OUT) obj_dir rf/sim/*.raw rf/sim/*.csv
