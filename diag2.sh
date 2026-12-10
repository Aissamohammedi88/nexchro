cat > ~/nexchro_diag2.sh <<'XEOF'
#!/usr/bin/env bash
# nexchro_diag2.sh — lecture seule : recherche, net-guard, taille de la vue, clavier
# Auteur : Aissa Mohammedi — 2026
set -u
DIR=~/nexchro-browser-v0.1; cd "$DIR" || exit 1
OUT=~/nexchro-logs/diag2-$(date +%H%M%S).txt
exec > >(tee "$OUT") 2>&1
t(){ echo; echo "== $*"; }; RS="--include=*.rs"
t "A. app.rs 400-460 : texte tapé -> URL (DuckDuckGo ou search.nexchro ?)"
sed -n '400,460p' crates/shell/src/app.rs | nl -ba -v 400
t "B. ui.rs 155-190 : barre d'adresse"
sed -n '155,190p' crates/shell/src/ui.rs | nl -ba -v 155
t "C. Qui appelle set_native_rect (affiche la vue web) ?"
grep -rn $RS "set_native_rect" crates | grep -v "fn set_native_rect"
sed -n '455,480p' crates/engine-wry/src/lib.rs | nl -ba -v 455
t "D. net-guard : règles et décideur"
grep -rn $RS -E "decider|set_decider|fn (allow|decide|check)|block|deny|whitelist|allowlist" \
  crates/net-guard/src crates/shell/src | head -30
t "E. Clavier et focus"
grep -rn $RS -E "focus|grab_focus|request_focus|set_focus|KeyboardInput" \
  crates/engine-wry/src crates/shell/src/main.rs | head -20
t "F. Test réel 25 s : https://example.com"
export WEBKIT_DISABLE_DMABUF_RENDERER=1 WEBKIT_DISABLE_COMPOSITING_MODE=1 GDK_BACKEND=x11 RUST_LOG=debug
timeout 25 ./target/debug/nexchro "https://example.com" > /tmp/nx-test.log 2>&1
grep -iE "navigat|blocked|bloqu|load|url|rect|focus|error" /tmp/nx-test.log | grep -v Gdk-CRITICAL | head -40
echo; echo "Rapport : $OUT"
XEOF
bash ~/nexchro_diag2.sh
