cat > ~/nexchro-go.sh <<'EOF'
#!/usr/bin/env bash
set -uo pipefail
cd ~/nexchro-browser-v0.1 || { echo "Dossier absent"; exit 1; }

echo "=== Preuve : qui a tué rustc ? ==="
sudo dmesg | grep -iE 'killed process|out of memory' | tail -n 3 || true
free -h

echo "=== Swap de secours (8 Go) si moins de 4 Go ==="
if [ "$(free -g | awk '/Swap/{print $2}')" -lt 4 ] && [ ! -f /swapfile-nexchro ]; then
  sudo fallocate -l 8G /swapfile-nexchro && sudo chmod 600 /swapfile-nexchro
  sudo mkswap /swapfile-nexchro && sudo swapon /swapfile-nexchro
fi
free -h | grep -i swap

echo "=== Compilation économe en RAM ==="
export CARGO_BUILD_JOBS=1               # une crate à la fois
export CARGO_PROFILE_DEV_DEBUG=0        # pas d'infos de débogage
export CARGO_PROFILE_RELEASE_DEBUG=0
export CARGO_INCREMENTAL=0
export RUSTFLAGS="-C debuginfo=0"       # écrase le debuginfo=2 vu dans ton erreur

bash nexchro.sh "$@" 2>&1 | tee ~/nexchro-logs/go.log
echo "Code de sortie : ${PIPESTATUS[0]}"
EOF
bash ~/nexchro-go.sh
