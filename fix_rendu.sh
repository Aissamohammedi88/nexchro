cat > ~/nexchro_fix_rendu.sh <<'XEOF'
#!/usr/bin/env bash
# nexchro_fix_rendu.sh — CSS/JS des sites (user agent) + zoom des caractères
# Auteur : Aissa Mohammedi — 2026
set -uo pipefail
DIR=~/nexchro-browser-v0.1; LOGS=~/nexchro-logs; W=crates/engine-wry/src/lib.rs
BK=$LOGS/backup-rendu-$(date +%Y%m%d-%H%M%S)
ok(){ echo "[OK] $*"; }; pb(){ echo "[PROBLÈME] $*"; }; t(){ echo; echo "== $*"; }
cd "$DIR" || { pb "dossier absent"; exit 1; }; mkdir -p "$LOGS"
RS="--include=*.rs"
t "1. Diagnostic"
grep -rn $RS "with_user_agent" crates || echo "  aucun user agent défini (les sites voient un navigateur inconnu)"
grep -rn $RS -E "with_initialization_script|1904|px ×|px x|ruler|regle|règle" crates | head -10
grep -rn $RS -iE "bloqu|blocked" crates/net-guard/src | head -10

t "2. Sauvegarde"
mkdir -p "$BK" && cp -r crates Cargo.toml "$BK/" && ok "copie dans $BK"

t "3. Correctif dans $W"
python3 - "$W" <<'PY'
import sys
p=sys.argv[1]; s=open(p,encoding="utf-8").read(); changed=False
UA='Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15'
if "NEXCHRO-FIX-UA" not in s:
    old="            .with_devtools(true);"
    if s.count(old)==1:
        s=s.replace(old,
          "            // NEXCHRO-FIX-UA : identité WebKit/Safari -> les sites envoient CSS + JS complets\n"
          f"            .with_user_agent(\"{UA}\")\n"+old,1); changed=True
        print("[OK] user agent ajouté")
    else: print("[PROBLÈME] ligne .with_devtools(true); introuvable ou multiple")
else: print("[OK] user agent déjà en place")
if "NEXCHRO-FIX-ZOOM" not in s:
    old="        self.webview = Some(webview);"
    if s.count(old)==1:
        s=s.replace(old,
          "        // NEXCHRO-FIX-ZOOM : zoom réglable avec NEXCHRO_ZOOM (défaut 0.9)\n"
          "        let _ = webview.zoom(std::env::var(\"NEXCHRO_ZOOM\").ok()\n"
          "            .and_then(|z| z.parse::<f64>().ok()).unwrap_or(0.9));\n"+old,1); changed=True
        print("[OK] zoom ajouté")
    else: print("[PROBLÈME] ligne self.webview = Some(webview); introuvable ou multiple")
else: print("[OK] zoom déjà en place")
if changed: open(p,"w",encoding="utf-8").write(s)
PY
diff -u "$BK/$W" "$W" | sed -n '3,30p'

t "4. Compilation"
if cargo build 2>&1 | tee "$LOGS/build-rendu.log" | grep -E '^error' | head; [ "${PIPESTATUS[0]}" -eq 0 ]; then
  ok "compilation réussie"
else
  pb "échec : restauration"; rm -rf crates && cp -r "$BK/crates" . ; tail -25 "$LOGS/build-rendu.log"; exit 1
fi

t "5. Lanceur : zoom réglable"
sed -i 's|^export WEBKIT_DISABLE_DMABUF_RENDERER=1|export NEXCHRO_ZOOM=${NEXCHRO_ZOOM:-0.9} WEBKIT_DISABLE_DMABUF_RENDERER=1|' ~/.local/bin/nexchro
grep -q NEXCHRO_ZOOM ~/.local/bin/nexchro && ok "lanceur mis à jour"

t "6. Test"
pkill -f target/debug/nexchro; sleep 1
~/.local/bin/nexchro "https://duckduckgo.com" && ok "Nexchro lancé sur duckduckgo.com"
echo; echo "Zoom différent : NEXCHRO_ZOOM=0.8 ~/.local/bin/nexchro   | Sauvegarde : $BK"
XEOF
bash ~/nexchro_fix_rendu.sh
