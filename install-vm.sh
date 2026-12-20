#!/bin/bash
# Menger VM setup - kör som vanlig användare på färsk Debian
set -e

echo "=== Uppdaterar systemet ==="
sudo apt update && sudo apt upgrade -y

echo "=== Installerar grundverktyg ==="
sudo apt install -y curl git build-essential pkg-config htop tmux

echo "=== Installerar Rust (minimal profil) ==="
if ! command -v cargo >/dev/null 2>&1; then
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
fi
source "$HOME/.cargo/env"

echo "=== Hämtar Menger-koden ==="
# Alternativ 1: tarballen från Muse (lägg den i hemkatalogen först)
if [ -f "$HOME/menger-bitplane-rust-kod.tar.gz" ]; then
  tar -xzf "$HOME/menger-bitplane-rust-kod.tar.gz" -C "$HOME"
# Alternativ 2: klona från GitHub
elif [ ! -d "$HOME/menger-bitplane-rust" ]; then
  echo "Ingen tarball hittad. Lägg menger-bitplane-rust-kod.tar.gz i hemkatalogen och kör igen,"
  echo "eller klona manuellt."
  exit 1
fi

cd "$HOME/menger-bitplane-rust"

echo "=== Bygger och testar ==="
cargo build --release
cargo test --release

echo "=== Miljövariabler ==="
# Expertcache 20 GB i 28 GB VM
grep -q OLMOE_EXPERT_CACHE_MB "$HOME/.bashrc" || \
  echo 'export OLMOE_EXPERT_CACHE_MB=20000' >> "$HOME/.bashrc"
export OLMOE_EXPERT_CACHE_MB=20000

echo "=== Verifierar modellen (hämtar vikter första gången, ~13 GB) ==="
cargo run --release -- olmoe verify

echo "=== Snabb genereringstest ==="
cargo run --release -- olmoe generate --bits bf16 --max-new 16 "The theory of relativity states that"

echo ""
echo "Klart. Nästa steg: pilotkörning enligt menger-proxmox-korplan.md"
echo "Kalibreringstexten ligger i menger-kalibrering.tar.gz om du vill packa upp den:"
echo "  tar -xzf ~/menger-kalibrering.tar.gz"
