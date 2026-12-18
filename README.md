# Menger

**A fractal architecture for running large language models on replaceable, second-hand memory.**

Menger is an open hardware concept: small FPGA cards with ordinary DDR3/DDR4 DIMM slots, shaped like SATA drives, that hold slices of a model resident in cheap used RAM and compute where the weights live. One card in a SATA port is a tensor RAM disk. A shelf of cards is a cluster. Racks of shelves talk to each other in a ring. The same pattern at every level — like a fractal, hence the name (the Menger sponge). The AI that runs on it is called **Julia**.

## Why

Large models need memory capacity and bandwidth. GPUs give you bandwidth with soldered memory at datacenter prices. Used server RAM gives you capacity for almost nothing, but no way to compute on it where it sits.

Menger takes the other path:

- **Replaceable everything.** DIMM sticks, cards, shelves. Nothing soldered that doesn't have to be. If we wanted a sealed board, we'd buy one.
- **Scrap parts welcome.** Self-configuring firmware reads SPD, trains each channel, and uses whatever sticks you have — mixed sizes, mixed speeds, buffered or not, DDR3 on one channel and DDR4 on another.
- **Failure is an operating mode.** XOR parity inside the card, between cards, and between racks. A dead stick, card, or rack degrades the system, it doesn't crash it.
- **No reinvented wheels.** The first version speaks ATA over SATA, so existing HBAs, backplanes, drivers, and SMART tooling work as-is. The card looks like a disk; block writes carry activations, block reads return tokens.
- **Active balancing.** Like an active BMS in a battery pack: move work to where the bandwidth is instead of throttling everything to the slowest part.

## The ladder

1. One channel, one stick, dev board. Prove the chain.
2. Two channels.
3. Four channels with splitter (two sticks per channel), plus a narrow XOR parity channel.
4. Drive-form-factor cards in a shelf, programmable HBA as conductor.
5. Racks with NVMe model cache and 10 GbE, ring all-reduce between racks.

Simulation first (LiteX + VexRiscv + LiteDRAM in Verilator), then a used dev board (KC705/AC701), then our own board. ASIC is far in the future, if ever — a volume decision, not a technology decision.

## Status

Design phase. The full architecture notes from the first design session are in [docs/architecture.md](docs/architecture.md). Nothing is built yet. Discussion, criticism, and better ideas are welcome — that's what this repo is for.

## The pieces

Menger is split into parts that each stand on their own:

- **[menger-hardware](https://github.com/burk80/menger-hardware)** — the cards: form factor, parity, self-configuration.
- **[colibri-bitplanes](https://github.com/burk80/colibri-bitplanes)** — the software variant: Colibri as it is, plus bitplanes per expert, so resolution can be raised when needed. No hardware required; this is where the idea gets measured first.
- **[menger-governor](https://github.com/burk80/menger-governor)** — the resource governor: placement, active balancing, parity and sessions for uneven units. Written to be reusable in similar projects, not only Menger.

This repo holds the architecture and the [forum](https://github.com/burk80/menger/discussions), where the parts meet.

## Principles

- Fractal thinking: solve a small problem well and it scales up; solve a big one and it scales down.
- Compute where the weights live; only activations cross the links.
- Tensor XYZ: X/Y shard within the card, Z shards across cards.
- Dataflow, not a linear chain: nothing waits unless the math requires it.
- Firmware updates over the wire, A/B flash, automatic rollback. Nobody solders to update firmware.
