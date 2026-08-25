# ble-chip — BLE 数字基带芯片（TDD 开发中）

从零、按**测试驱动开发（TDD）红–绿–重构**流程设计的 BLE（Bluetooth Low Energy）数字基带。目标是打造一个可综合的 LE 1M PHY + Link Layer + SoC 的完整链路，并以真实抓包数据校验（CRC 与白化已对齐真实 ADV_IND 报文）。

## 目录结构

```
rtl/         Verilog RTL（iverilog / yosys 可综合风格）
tb/          测试平台（tb_*.v）与黄金向量（ble_golden.vh）
scripts/     参考模型（ble_ref.py，CRC/白化/GFSK）、容器仿真脚本
Makefile     sim / synth / rf / layout 目标
```

## RTL 模块与状态

| 模块 | 功能 | 单元测试 | 状态 |
|---|---|---|---|
| `rtl/ble_whitening.v` | 数据白化/去白化（x^7+x^4+1，逐信道初始化） | `tb_whitening` | ✅ PASS（145 vectors） |
| `rtl/ble_crc24.v` | CRC-24（真实抓包 0xA3B99D 验证） | `tb_crc24` | ✅ PASS（5 vectors） |
| `rtl/ble_gfsk_mod.v` | GFSK 调制（BT=0.5，h=0.5，OS=8） | `tb_gfsk` | ✅ PASS（3/3） |
| `rtl/ble_gfsk_demod.v` | GFSK 解调（DC 移除 + early-late 定时） | `tb_gfsk` | ✅ PASS（3/3） |
| `rtl/ble_phy_tx.v` | PHY 发射：preamble+AA+CRC+连续白化串行 | `tb_phy_loopback` | ✅ 比特流已逐位验证 |
| `rtl/ble_phy_rx.v` | PHY 接收：AA 相关、去白化、CRC 校验 | `tb_phy_loopback` | 🔴 待端到端通过 |
| `rtl/ble_ll.v` | Link Layer（Advertising） | `tb_ll_adv` | 待开发（下一 TDD 单元） |
| `rtl/ble_controller.v` / `ble_soc_top.v` / `picorv32.v` / `ble_ram.v` | SoC 集成 | `tb_soc` | 待开发 |

`tb/tb_phy_loopback.v`（**当前 RED，属设计意图**）包含 8 个用例：真实 ADV_IND PDU、短包、空包、自定义 AA（0x55 前导）、LFSR 长包、+400 频偏、背靠背、坏 CRC 负向用例。TX 侧输出已与参考模型逐位核对（preamble+AA+白化 PDU+白化 CRC，245/260；白化区 207/216；CRC=0xA3B99D），RX 的 AA 相关/去白化/CRC 逻辑按同一参考设计。**当前 RED 阻塞点**：GFSK 解调器在「信道空闲→包起始」场景下无法获取直流与符号定时（early-late 门只能做小偏移修正；空闲期 +2048 恒值 DC 与高斯 FIR 群延迟需要专门的前导获取/AGC 式处理）。`tb_gfsk` 保持绿色是因为其数据紧跟复位开始、无空闲段。下一个 TDD 步骤即解调器的获取重构（双速率 DC + 相位搜索，或前导相关获取）。

## 已修复的真实 RTL 缺陷（TDD 过程中记录）

1. **白化器/CRC 的 `en` 电平保持**：`en` 若持有一个符号窗口高电平，LFSR 每个时钟沿都移位（每符号移 8 次），连续流完全错乱。改为从单周期节拍导出。
2. **采样/移位相位配对**：即使 `en` 是单周期脉冲，若它与输出采样同沿，LFSR 会在采样位 k 时就移入第 k+1 状态。TX/RX 分别用 `bit_en_d`/`rv_d`（1 周期延迟节拍）使移位发生在采样之后。
3. **解调器 early-late 相位分裂**：`acc_e/acc_l` 曾按绝对样本序号 0..3/4..7 分裂，与转动的采样相位无关，导致相位一旦偏离就单调漂移；改为按 `cnt−sym_phase` 旋转分裂（`wrot`）。回归 `tb_gfsk` 仍 3/3 通过。

## 仿真

本地无需 EDA 工具；仿真在 EDA 服务器（192.168.100.102）的 IIC-OSIC-TOOLS 容器内进行：

```bash
# 同步源码到服务器并在容器内跑全部仿真
make container-sim
# 或同步后仅跑某单元
make container-cmd CMD='make sim-phy'
# 本地直接跑（需要有 iverilog）
make sim-gfsk
```

容器内回归结果：`tb_whitening` ✅ / `tb_crc24` ✅ / `tb_gfsk` ✅ / `tb_phy_loopback` 🔴（见上）；`sim_ll` 停于缺失 `rtl/ble_ll.v`（下一 TDD 单元）。

## 验证依据

- CRC-24 与白化均以真实捕获的 Nordic ADV_IND 报文（PDU `60 16 A7 AC ...`）校验：CRC 值 `0xA3B99D`，白化流与 ubertooth 实测表一致。
- 参考模型在 `scripts/ble_ref.py`（`emit_vectors()` 生成 `tb/ble_golden.vh`）。

## 路线图

1. 解调器前导获取重构 → `make sim-phy` 转绿（当前阻塞项）
2. Link Layer：ADV 状态机（`tb_ll_adv.v` + `rtl/ble_ll.v`）
3. SoC 集成：`ble_controller` + 嵌入式核心（`tb_soc.v`）
4. Yosys sky130 综合（`make synth`）与版图