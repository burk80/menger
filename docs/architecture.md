# Menger architecture

*Design notes from the first session, 2026-12-18. Design phase: nothing built yet, numbers are estimates to be measured.*

## The idea

Large language models, especially mixture-of-experts (MoE), need memory capacity and bandwidth. GPUs give bandwidth with soldered memory at datacenter prices. Used server RAM gives capacity for almost nothing, but no way to compute on it where it sits.

Menger is a family of small FPGA cards with ordinary DDR3/DDR4 DIMM slots that hold slices of a model resident in cheap used RAM and compute where the weights live. One card in a SATA port is a tensor RAM disk. A shelf of cards is a cluster. Racks talk in a ring. Same pattern at every level — fractal thinking, hence the name (the Menger sponge). The AI on top is called Julia.

## Principles

- **Replaceable everything.** Sticks, cards, shelves. Nothing soldered that does not have to be.
- **Scrap parts welcome.** Self-configuring firmware reads SPD, trains each channel, uses whatever sticks are present: mixed sizes, speeds, buffered or not, DDR3 on one channel and DDR4 on another.
- **Failure is an operating mode.** XOR parity inside the card, between cards, between racks. Dead stick, card, or rack degrades the system, never crashes it.
- **No reinvented wheels.** First version speaks ATA over SATA: existing HBAs, backplanes, drivers, SMART tooling.
- **Active balancing.** Like an active BMS: move work to where the bandwidth is instead of throttling to the slowest part.
- **Fractal scaling.** Solve small well and it scales up; solve big and it scales down.

## Why MoE, why resident weights

Decode speed is roughly bandwidth divided by gigabytes read per token. Dense models read all weights every token. MoE models activate a few percent of experts per token, so a large model runs fast if active experts are resident and the rest is nearby. Colibri already uses this on a Ryzen with 32 GB at about 45 tok/s, streaming experts from NVMe.

Menger adds a tier between local RAM and NVMe: expert pool resident in cheap DIMM RAM on cards that compute in place. Host sends activations, receives results. Weights never cross the link during inference.

Hierarchy: CPU + local RAM (router, attention, hot experts) → Menger cards (expert pool, compute in place) → NVMe (cold storage, loading).

## The card

Drive form factor, because disk shelves solved power, cooling, and hot-swap:

- **2.5" variant:** SO-DIMM slots, one or two channels, dense.
- **3.5" variant:** full DIMM slots, server ECC sticks, 12 V guaranteed.
- Same FPGA, firmware, protocol; only size, slots, memory voltage differ.
- SATA connector, data and power. 12 V primary, 5 V backup via diode-OR; firmware adapts power budget to the feeding rail. Rail tree: 12 V to 5 V, then 1.0 V FPGA core, 1.5 V DDR3 / 1.2 V DDR4, 3.3 V IO.
- LED per stick: green OK, yellow degraded, red dead.
- One-channel 2.5" unit cost estimate: parts and board 1,000–1,800 SEK, first assembled 2,000–3,500 SEK, series of 100 maybe 800–1,200 SEK. Artix-7 XC7A35T class FPGA suffices for one DDR3 channel plus SATA.

### Channels and the pin wall

One 64-bit DDR3 channel costs about 115–120 FPGA pins. Four channels, about 470 pins, max out a mid-size FPGA. Sixteen channels in one module would need about 1,900 memory pins; no FPGA has that. Bandwidth scales by adding cards, not by a monster chip. Two to four channels per card, several cards per shelf, addresses interleaved across channels.

The fifth channel is a narrow 32-bit XOR parity channel: written at load, read only on failure, can use the worst stick in the box. Good sticks to data, scrap to parity.

### Splitter, ranks, mixed sticks

Two sticks per channel double capacity, not bandwidth; electrical load may lower max speed.

- Within a channel: same type. Buffered/unbuffered and generations do not mix on one bus.
- Between channels: anything. Own IO bank with adjustable voltage (1.5 V DDR3, 1.2 V DDR4), own socket (DDR3 DIMM 240 pins, DDR4 288, SO-DIMM 204/260), own training.
- Buffered vs unbuffered is the same socket; controller decides, SPD tells firmware. Registered sticks are almost only full DIMM, hence the 3.5" variant. FPGA does not know SO-DIMM from DIMM; only layout differs.
- ECC protects bit errors, XOR protects a whole stick. Used server lots make ECC cheap. MIG 7-series supports DDR3 RDIMM; LiteDRAM is proven with DDR4 RDIMM.

### Self-configuration and training

Per slot: read SPD over I2C before memory voltage, verify against rail current and presence pins, apply correct voltage, train. Mismatch leaves the channel off and reported; rest of card runs.

Training per generation: start at SPD nominal, verify patterns, raise clock until errors or margin limit, back off and lock. Overvoltage only within XMP levels (DDR4 ~1.35 V, max ~1.4; DDR3 ~1.65 V, max ~1.7), temperature budget governs. Optimize waveform — drive strength, ODT, slew rate, eye margin — not just clock. Aggressive training is OK because weights are verified at load.

Uneven capacity: address zones. Uneven bandwidth: hot experts on fast channels. Stick dies, channel runs on one. Card dies, parity covers. Rack dies, rack parity covers.

## Interface: ATA first, tensor second

Block address map: model slice, input, output, status. Modes:

- **Disk:** written data stored in RAM, read back identical. Volatile RAM disk.
- **Tensor:** written data is activations against the resident slice; output address returns the result.
- **Echo:** verify link, memory, training without compute.

Every dataset has a version header: version, model identity, slice number, size, checksum, mode. Firmware refuses unknown data. The header is the contract; inside it is the card's business, outside is the host's. Host asks a question, gets a tensor answer, never needs to know stick layout, quantization, or degradation.

Weight updates atomic: new slice beside old, flag flips on checksum pass, parity recomputed, rollout rack by rack, no downtime. Fine-tuning on host, updated weights via same block writes.

### SMART command channel

Vendor-specific SMART log pages via ATA pass-through, standard tooling, no custom driver: configuration (mode, power budget, training limits), status (temperature, errors, per-channel speed, parity health), actions (retrain, disable stick, blink LED, firmware update). SES reports to shelf. Web/SCADA aggregates at conductor later.

### Firmware

Boot self-check reports versions, channel status, trained speeds, errors. Ready, old-but-compatible with flag, or incompatible refusing tensor mode and accepting only updates. A/B flash, signature check, automatic rollback, update over ATA or network. Nobody solders to update firmware.

## Scaling: shelf, rack, ring

- **Conductor card:** a programmable HBA. PCIe x16 mechanical, negotiates to x1 and still works. SFF-8088 Mini-SAS out, one lane per sub-rack enough for activations/tokens. SFF-8644 newer, eSATA cheapest prototype. Estimate 8,000–15,000 SEK prototype, 2,000–4,000 SEK series of 100, cables extra.
- **Serial links:** memory unit has own controller, FPGA end talks packets over SerDes; swap either end freely. Four ports per unit: chain, ring, mesh, or torus by cabling. XY routing in firmware. Design addressing from the start so mesh is more ports, not new architecture.
- **Tensor XYZ:** X/Y shard within card, Z across cards. X/Y nearly free, Z expensive per byte, so communication-light sharding (experts, column slices) goes in Z. More cards deepen Z, X/Y unchanged. Card is XY plate, system is Z stack.
- **Dataflow:** each plate computes when input exists, sends result, starts next. Sync only where math requires: partial sums, layer boundaries. Prefetch overlaps compute.
- **Rack:** NVMe model cache, 10 GbE distribution, peer-to-peer between racks, token ring all-reduce between conductors. Cards, conductor, conductors: same pattern.
- **Parity every level:** XOR in card, between cards, between racks. Weights read-only in inference, parity computed at load, no write penalty. Health via current draw, heartbeat, temperature, ECC counters.

### Hot-swap upgrade, active balancing

Pull a card, parity covers its slice. Insert DDR4 where DDR3 was: double speed and capacity. Consistent hashing moves only affected slices, background, checksum-verified, model keeps running. One card at a time, reversible.

Scheduler weights by measured bandwidth. Fast cards get hotter experts, slow cards cold model parts, slices move on throttling or degradation. Active BMS principle: charge the low cell instead of burning excess. GPU clusters assume identical cards; Menger assumes scrap and balances.

## Colibri integration

CPU + local RAM as Colibri today, Menger as added expert-store tier, NVMe coldest.

1. **NVMe emulation:** card presents as NVMe, Colibri reads experts as usual, no patch. RAM behind same interface; weights still cross link, on-card compute unused.
2. **Tensor mode:** separate namespace or vendor commands, small backend patch at Colibri's expert-fetch point. Expert on card: send activation, take result. Otherwise today's path. Router, format, quantization, cache policy untouched.

Patch first with simulator backend, measure against 45 tok/s CPU baseline, break out dedicated variant when boundaries are felt. Menger is hardware plus stack, Julia the AI, Colibri the CPU reference.

Conductor can be a Raspberry Pi directing many cards; it only sends commands and receives answers. Scale limits are power, cooling, addressing (hierarchy), failure rate (parity) — not conductor CPU.

## Ladder

Hardware: 1 channel/1 stick dev board → 2 channels → 4 channels with splitter plus parity → 4 without splitter → in theory 8 with splitter.

Software: log Colibri expert accesses → backend abstraction → card simulator → host program against a file pretending to be a card → real hardware.

First step choice: LiteX + VexRiscv + LiteDRAM simulation in Verilator (free), or used KC705/AC701 dev board with 8 GB DDR3 stick to measure bandwidth and DMA.

## Later variants

- **NVMe/U.2:** NVMe over PCIe, FPGA endpoint implements device side (LitePCIe open, LiteNVMe host side exists). U.2/U.3 backplanes ready-made. M.2 for one channel.
- **PCIe x1 one-stick card:** resident model, x1 loads 8 GB in seconds, tokens negligible. Eight such cards equal one eight-channel card.
- **Smart firmware:** compression/quantization on fly, routing and prefetch, KV-cache management, deduplication, sparsity skipping. Dumb extra RAM first, model-aware accelerator later, same hardware.
- **ASIC far future:** volume decision, not technology. Memory-hub ASIC, eight DIMM channels, serial link to FPGA keeping intelligence. Open PDKs exist for logic; DDR PHY is the blocker, no quality open IP.

## Open questions

- Target model size.
- Simulation first or dev board first.
- License for hardware and firmware.
- Home build or product. Architecture stands either way; product is decided by someone else asking for the card.

## Resolution as zoom: bitplanes per expert

Quantization is a compromise made to fit. With cheap memory in quantity, resolution becomes a dial instead of a fixed choice.

The master model lives in f16 on NVMe. The system quantizes it down itself, with one calibration, into a ladder: q8 as the working version in card memory, q4 for coarse passes and cold experts, f16 zoomed in where needed. Each step is roughly one more decimal of precision, at double the memory and bandwidth.

Storage is bitplanes per expert, following Any-Precision LLM as prior art: incremental quantization where higher precision is built by appending bits to the coarse value, and planes are stored so the engine loads only the planes it needs. Zooming in an expert means reading more of its planes. No re-quantization, no delta arithmetic, no duplicate copies of the same expert at different resolutions.

Per-expert granularity is the point. The router already selects experts one by one; the governor selects how many planes each selected expert gets, based on sensitivity, temperature, uncertainty, and free capacity. Coarse planes of many experts stay resident; fine planes are fetched only for experts being zoomed. Parity follows plane value: coarse planes protected hard, fine planes reloadable from NVMe.

Flow: coarse pass first for a fast base answer, measure uncertainty, recompute the uncertain parts zoomed in, specialize per session or agent over time. Idle cards prefetch planes, zoom in advance, and speculate within a power budget. The governor is software near the kernel: driver talks to cards, governor owns placement, balancing, zoom, roles, and session isolation, firmware on the cards owns training, parity, and matmul.

Start simple, per-layer or fixed resolution, but move to bitplanes per expert quickly: that is where the memory saving and the avoided loading live. Colibri today runs essentially fixed int4; Menger makes resolution a runtime choice. This can be prototyped in pure software on CPU before any hardware exists.
