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
# Tarballen laddas ner automatiskt från repot, ingen manuell kopiering behövs.
TARBALL="$HOME/menger-bitplane-rust-kod.tar.gz"
TARBALL_URL="https://raw.githubusercontent.com/burk80/menger/main/menger-bitplane-rust-kod.tar.gz"
if curl -fsSL "$TARBALL_URL" -o "$TARBALL.tmp"; then
  mv "$TARBALL.tmp" "$TARBALL"
  echo "Tarball nedladdad från $TARBALL_URL"
elif [ -f "$TARBALL" ]; then
  echo "Nedladdningen misslyckades, använder befintlig tarball i hemkatalogen."
  rm -f "$TARBALL.tmp"
else
  echo "Kunde inte ladda ner tarballen från $TARBALL_URL"
  echo "Kontrollera nätverket och kör igen."
  rm -f "$TARBALL.tmp"
  exit 1
fi
tar -xzf "$TARBALL" -C "$HOME"

cd "$HOME/menger-bitplane-rust"

echo "=== Bygger och testar ==="
cargo build --release
cargo test --release

echo "=== Miljövariabler (.env) ==="
# Expertcache 16 GB i 28 GB VM, 20 GB gav OOM
cat > "$HOME/menger-bitplane-rust/.env" << 'EOF'
OLMOE_EXPERT_CACHE_MB=16000
EOF
grep -q OLMOE_EXPERT_CACHE_MB "$HOME/.bashrc" || \
  echo 'export OLMOE_EXPERT_CACHE_MB=16000' >> "$HOME/.bashrc"
export OLMOE_EXPERT_CACHE_MB=16000
set -a; source "$HOME/menger-bitplane-rust/.env"; set +a

echo "=== Verifierar modellen (hämtar vikter första gången, ~13 GB) ==="
cargo run --release -- olmoe verify

echo "=== Snabb genereringstest ==="
cargo run --release -- olmoe generate --bits bf16 --max-new 16 "The theory of relativity states that"

echo "=== Hämtar körplan och kalibreringstext ==="
curl -fsSL "https://raw.githubusercontent.com/burk80/menger/main/menger-proxmox-korplan.md" -o "$HOME/menger-proxmox-korplan.md"
curl -fsSL "https://raw.githubusercontent.com/burk80/menger/main/menger-kalibrering.tar.gz" -o "$HOME/menger-kalibrering.tar.gz"
tar -xzf "$HOME/menger-kalibrering.tar.gz" -C "$HOME"

echo "=== Startar pilotkörningen i tmux ==="
# Pilot ~500 tokens, mäter tok/s per nivå. Kör i tmux så den
# överlever att konsolen stängs. Anslut med: tmux attach -t menger
tmux kill-session -t menger 2>/dev/null || true
tmux new-session -d -s menger \
  "cd $HOME/menger-bitplane-rust && export OLMOE_EXPERT_CACHE_MB=16000 && cargo run --release -- olmoe trainlog --file $HOME/menger-kalibrering/pilot.txt --out pilot.csv --verified-reference 'olmoe verify, referenstokens exakt' 2>&1 | tee pilot.log; echo PILOT KLAR; bash"

echo ""
echo "Klart. Pilotkörningen går i tmux-sessionen 'menger'."
echo "Se den med: tmux attach -t menger   (lämna med Ctrl+B, D)"
echo "Körplanen finns i ~/menger-proxmox-korplan.md"
