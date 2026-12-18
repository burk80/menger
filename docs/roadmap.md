# Roadmap

## Phase 0 — Design (now)
- [x] Architecture sketch, first design session 2026-12-18
- [x] Translate architecture notes to English
- [ ] Decide first target: simulation or used dev board

## Phase 1 — Simulation
- [ ] LiteX + VexRiscv + LiteDRAM in Verilator
- [ ] Boot, SPD read, calibration flow understood
- [ ] Small matmul kernel against simulated memory

## Phase 2 — Dev board
- [ ] Used KC705 or AC701
- [ ] One 8 GB DDR3 stick, measure real bandwidth
- [ ] PCIe DMA weight loading, tok/s on a small model vs CPU baseline

## Phase 3 — Own board, one channel
- [ ] 2.5" drive form factor, SATA connector, 12 V primary / 5 V backup
- [ ] One DIMM slot, Artix-7 class FPGA
- [ ] ATA disk mode and tensor mode, SMART command channel

## Phase 4 — Scale within the card
- [ ] 2-4 channels, splitter, narrow XOR parity channel
- [ ] Self-configuring firmware: SPD, per-channel training, mixed sticks
- [ ] LED per stick, health reporting

## Phase 5 — Shelf and rack
- [ ] Programmable HBA / conductor card, SFF-8088 links, one lane per sub-rack
- [ ] Consistent hashing, hot-swap upgrade, active balancing
- [ ] Rack NVMe cache, 10 GbE model distribution, ring all-reduce

## Later, maybe
- [ ] NVMe/U.2 variant
- [ ] DDR4 DIMM 3.5" variant
- [ ] ASIC memory hub (volume decision, not technology)
