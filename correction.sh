cat > ~/nexchro_fix.sh <<'XEOF'
#!/usr/bin/env bash
# nexchro_fix.sh — tout-en-un : swap, signature, correctif Rust, compilation, test
# Auteur : Aissa Mohammedi — 2026
set -uo pipefail
DIR=~/nexchro-browser-v0.1; LOGS=~/nexchro-logs; SIG="${1:-Mohammedi}"
MAIN=$DIR/crates/shell/src/main.rs; BK=$LOGS/backup-$(date +%Y%m%d-%H%M%S)
ok(){ echo "[OK] $*"; }; pb(){ echo "[PROBLÈME] $*"; }; t(){ echo; echo "== $*"; }
mkdir -p "$LOGS"; cd "$DIR" || { pb "dossier $DIR absent"; exit 1; }

t "1. Swap"
if ! swapon --show | grep -q swapfile-nexchro; then
  [ -f /swapfile-nexchro ] || { sudo fallocate -l 8G /swapfile-nexchro && sudo chmod 600 /swapfile-nexchro && sudo mkswap /swapfile-nexchro; }
  sudo swapon /swapfile-nexchro && ok "swap activé"
else ok "swap déjà actif"; fi
grep -q swapfile-nexchro /etc/fstab || echo '/swapfile-nexchro none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
LC_ALL=C free -h | sed -n '1,3p'

t "2. Signature « $SIG »"
R=$(grep -rIil --exclude-dir={target,.git,node_modules} -- "$SIG" "$DIR" 2>/dev/null)
[ -n "$R" ] && { ok "présente dans :"; echo "$R"; } || pb "absente du code de Nexchro"
grep -Hi '^authors' "$DIR"/Cargo.toml "$DIR"/crates/*/Cargo.toml 2>/dev/null

t "3. Sauvegarde"
mkdir -p "$BK" && cp -r "$DIR/crates" "$DIR/Cargo.toml" "$BK/" && ok "copie dans $BK"

t "4. Correctif Rust : plus de panic sur erreur X11 (main.rs)"
if grep -q "expect(\"échec de la boucle d'événements\")" "$MAIN"; then
  sed -i "s|\.expect(\"échec de la boucle d'événements\")|.unwrap_or_else(\|e\| { eprintln!(\"[nexchro] boucle arrêtée : {e}\"); std::process::exit(1) })|" "$MAIN"
  ok "main.rs corrigé"; diff -u "$BK/crates/shell/src/main.rs" "$MAIN" | sed -n '3,20p'
else ok "déjà corrigé ou texte différent"; fi

t "5. Endroit du conflit OpenGL / WebKit (à corriger à la main)"
grep -rn --include=*.rs "build_as_child" crates || ok "build_as_child absent"

t "6. Compilation (cargo)"
if cargo build 2>&1 | tee "$LOGS/build.log" | grep -E '^(error|warning: unused)' | head -20; [ "${PIPESTATUS[0]}" -eq 0 ]; then
  ok "compilation réussie"
else
  pb "compilation échouée : restauration de la sauvegarde"; cp -r "$BK/crates" "$DIR/"; tail -30 "$LOGS/build.log"; exit 1
fi

t "7. Lancement test (60 s)"
export WEBKIT_DISABLE_DMABUF_RENDERER=1 WEBKIT_DISABLE_COMPOSITING_MODE=1 GDK_BACKEND=x11 RUST_BACKTRACE=1
RUN=$LOGS/run-$(date +%H%M%S).log
timeout 60 ./target/debug/nexchro "https://example.com" >"$RUN" 2>&1; C=$?
grep -q 'panicked' "$RUN" && pb "panic : $(grep -A1 panicked "$RUN" | head -2)"
grep -q 'GLXBadWindow' "$RUN" && pb "GLXBadWindow : il reste à séparer la vue web (étape 5)"
[ "$C" -eq 124 ] && ok "le navigateur a tenu 60 s sans planter" || echo "code de sortie : $C"
echo; echo "Journal : $RUN | Sauvegarde : $BK"
XEOF
bash ~/nexchro_fix.sh "Aissa Mohammedi"
