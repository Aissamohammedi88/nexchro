#!/usr/bin/env bash
# Nexchro : réglages vidéo GPU intégrés DANS le code (main.rs) + relance automatique si Nexchro plante
#   - GST_VAAPI_ALL_DRIVERS=1, pilote Intel iHD, DMABuf coupé si ~/.config/nexchro/dmabuf-off existe
#   - plus besoin du script vidéo : le binaire marche seul, depuis le menu ou le terminal
# bash nexchro_integre.sh              installer (réparation apt + sauvegarde + compilation + test + installation)
# bash nexchro_integre.sh --dmabuf-off couper DMABuf (si l'image fige)   | --dmabuf-on pour le remettre
# bash nexchro_integre.sh --retirer    tout remettre comme avant
set -u
P="$HOME/nexchro-browser-v0.1"; BIN="$HOME/.local/bin/nexchro"; W="$HOME/.local/bin/nexchro-video"
CONF="$HOME/.config/nexchro"; SAUV="$HOME/nexchro-logs/avant-integre"; LOG=/tmp/nexchro_integre_build.log
D="$HOME/.local/share/applications/nexchro.desktop"
ok(){ printf '\e[32m✔ %s\e[0m\n' "$*"; }; ko(){ printf '\e[31m✘ %s\e[0m\n' "$*"; }; info(){ printf '\e[33m➜ %s\e[0m\n' "$*"; }
echo -e "\e[35m===== NEXCHRO : VIDÉO INTÉGRÉE + ANTI-PLANTAGE =====\e[0m"
relance(){ pkill -x nexchro 2>/dev/null; sleep 1; nohup "$W" >/tmp/nexchro.log 2>&1 & disown; ok "Nexchro relancé"; }
remettre(){ [ -f "$SAUV/liste" ] || return 0; while read -r f; do cp -f "$SAUV/fichiers/$(echo "$f" | tr / _)" "$f"; done < "$SAUV/liste"; }

case "${1:-}" in
  --dmabuf-off) mkdir -p "$CONF"; touch "$CONF/dmabuf-off"; ok "DMABuf coupé"; relance; exit 0;;
  --dmabuf-on)  rm -f "$CONF/dmabuf-off"; ok "DMABuf remis"; relance; exit 0;;
  --retirer)
    remettre && ok "Code source remis"
    [ -f "$BIN.avant_integre" ] && cp --remove-destination "$BIN.avant_integre" "$BIN" && ok "Binaire d'avant remis"
    [ -f "$W.avant_integre" ] && mv -f "$W.avant_integre" "$W" && ok "Lanceur d'avant remis"
    relance; exit 0;;
esac

[ -d "$P" ] || { ko "Projet introuvable : $P"; exit 1; }
ok "Projet : $P"

info "1/7 Vérification d'apt (codecs vidéo)"
if sudo dpkg --configure -a >/tmp/nexchro_dpkg.log 2>&1; then
  PKG="gstreamer1.0-libav gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-plugins-ugly gstreamer1.0-gl intel-media-va-driver vainfo"
  apt-cache show gstreamer1.0-vaapi >/dev/null 2>&1 && PKG="$PKG gstreamer1.0-vaapi"
  sudo apt-get install -y -qq $PKG >>/tmp/nexchro_dpkg.log 2>&1 && ok "Codecs installés" || ko "Codecs incomplets (on continue)"
else
  ko "apt est cassé (python3) : je n'y touche pas ici. Lance plus tard : bash nexchro_reparer_apt.sh"
fi

info "2/7 Sauvegarde du code"
mapfile -t MAINS < <(find "$P" -path "$P/target" -prune -o -path '*.bak*' -prune -o -name main.rs -print | xargs grep -l 'fn main' 2>/dev/null)
[ ${#MAINS[@]} -gt 0 ] || { ko "Aucun main.rs avec fn main trouvé"; exit 1; }
if grep -q "nexchro_integre" "${MAINS[@]}"; then ok "Réglages déjà dans le code"; DEJA=1; else DEJA=0
  rm -rf "$SAUV"; mkdir -p "$SAUV/fichiers"; : > "$SAUV/liste"
  for f in "${MAINS[@]}"; do cp -f "$f" "$SAUV/fichiers/$(echo "$f" | tr / _)"; echo "$f" >> "$SAUV/liste"; done
  ok "Sauvegarde : $SAUV (${#MAINS[@]} fichier(s))"; fi

info "3/7 Ajout des réglages vidéo au début de main()"
if [ $DEJA = 0 ]; then
python3 - "${MAINS[@]}" <<'PY' || { ko "Insertion impossible, je remets tout."; remettre; exit 1; }
import re,sys
BLOC='''    // nexchro_integre : réglages vidéo GPU, posés avant GTK/WebKit (une variable déjà définie n'est jamais écrasée)
    {
        fn defaut(k: &str, v: &str) {
            if std::env::var_os(k).is_none() {
                #[allow(unused_unsafe)]
                unsafe { std::env::set_var(k, v); }
            }
        }
        defaut("GST_VAAPI_ALL_DRIVERS", "1");
        if std::path::Path::new("/usr/lib/x86_64-linux-gnu/dri/iHD_drv_video.so").exists() {
            defaut("LIBVA_DRIVER_NAME", "iHD");
        }
        let conf = std::env::var("HOME").unwrap_or_default() + "/.config/nexchro/dmabuf-off";
        if std::path::Path::new(&conf).exists() {
            defaut("WEBKIT_DISABLE_DMABUF_RENDERER", "1");
        }
    }
'''
n=0
for p in sys.argv[1:]:
    t=open(p,encoding="utf-8").read()
    m=re.search(r'(?m)^[ \t]*(pub\s+)?(async\s+)?fn\s+main\s*\(\s*\)[^{;]*\{[ \t]*\n',t)
    if not m: continue
    t=t[:m.end()]+BLOC+t[m.end():]; open(p,"w",encoding="utf-8").write(t); n+=1
    print("   ajouté dans",p)
sys.exit(0 if n else 1)
PY
fi
ok "Réglages dans le code"

info "4/7 Activation de DevTools dans wry (sinon open_devtools n'existe pas en release)"
CT="$P/crates/engine-wry/Cargo.toml"
if [ -f "$CT" ] && ! grep -qE '^\s*wry.*devtools' "$CT"; then
  grep -qxF "$CT" "$SAUV/liste" 2>/dev/null || { cp -f "$CT" "$SAUV/fichiers/$(echo "$CT" | tr / _)"; echo "$CT" >> "$SAUV/liste"; }
  python3 - "$CT" <<'PY2' && ok "Fonction devtools de wry activée" || ko "wry introuvable dans $CT (on essaie quand même)"
import re,sys
p=sys.argv[1]; t=open(p,encoding="utf-8").read()
m=re.search(r'(?m)^(\s*wry\s*=\s*)"([^"]+)"\s*$',t)
if m: t=t[:m.start()]+m.group(1)+'{ version = "'+m.group(2)+'", features = ["devtools"] }'+t[m.end():]
else:
    m=re.search(r'(?m)^(\s*wry\s*=\s*\{[^}\n]*?)features\s*=\s*\[',t)
    if m: t=t[:m.end()]+'"devtools", '+t[m.end():]
    else:
        m=re.search(r'(?m)^(\s*wry\s*=\s*\{[^}\n]*?)\s*\}',t)
        if m: t=t[:m.end()-1].rstrip()+', features = ["devtools"] }'+t[m.end():]
        else:
            m=re.search(r'(?m)^\s*wry\.workspace\s*=\s*true\s*$',t)
            if not m: sys.exit(1)
            t=t[:m.start()]+'wry = { workspace = true, features = ["devtools"] }'+t[m.end():]
open(p,"w",encoding="utf-8").write(t)
PY2
  grep -E '^\s*wry' "$CT"
else ok "DevTools déjà actif"; fi

info "5/7 Compilation"
if [ -x "$P/target/release/nexchro" ]; then MODE=release; FLAG=--release; else MODE=debug; FLAG=; fi
touch /tmp/.nexchro_debut
( cd "$P" && cargo build $FLAG 2>&1 | tee "$LOG" )
if grep -q "no method named .open_devtools." "$LOG"; then
  # wry ne fournit open_devtools() que si les « debug assertions » sont actives (comme dans ton ancienne version debug)
  info "   DevTools manquant : je recompile avec les debug-assertions (garde le bouton DevTools)"
  ( cd "$P" && CARGO_PROFILE_RELEASE_DEBUG_ASSERTIONS=true cargo build $FLAG 2>&1 | tee "$LOG" )
fi
NEW="$P/target/$MODE/nexchro"
if ! grep -q "^error" "$LOG" && [ -x "$NEW" ] && [ "$NEW" -nt /tmp/.nexchro_debut ]; then ok "Compilé : $NEW"
else ko "La compilation a échoué : je remets le code, ton Nexchro n'a pas changé."
  grep -E "^error" -A12 "$LOG" | head -40; echo "Envoie-moi ces lignes."; remettre; exit 1; fi

info "6/7 Test de démarrage (une fenêtre s'ouvre 8 s)"
pkill -x nexchro 2>/dev/null; sleep 1
env -u GST_VAAPI_ALL_DRIVERS -u LIBVA_DRIVER_NAME timeout 8 "$NEW" >/tmp/nexchro_integre_test.log 2>&1
if [ $? -ne 124 ]; then ko "Le nouveau Nexchro s'arrête tout seul : je n'installe rien."; tail -20 /tmp/nexchro_integre_test.log; remettre; exit 1; fi
ok "Démarrage OK"
[ -f "$BIN.avant_integre" ] || cp -f "$BIN" "$BIN.avant_integre"
cp --remove-destination "$NEW" "$BIN" && chmod +x "$BIN" && ok "Installé (ancien binaire : $BIN.avant_integre)"

info "7/7 Lanceur anti-plantage + menu"
[ -f "$W" ] && [ ! -f "$W.avant_integre" ] && cp "$W" "$W.avant_integre"
cat > "$W" <<'L'
#!/usr/bin/env bash
# Lanceur Nexchro : relance automatiquement si Nexchro plante (max 3 fois en 2 minutes)
BIN="$HOME/.local/bin/nexchro"; J="$HOME/nexchro-logs/plantages.log"; mkdir -p "${J%/*}"
debut=$(date +%s); n=0
while :; do
  "$BIN" "$@"; c=$?
  # 0 = fermé normalement, 130/143 = fermé par toi (Ctrl+C / pkill) : on ne relance pas
  case $c in 0|130|143) exit $c;; esac
  echo "$(date '+%F %T') Nexchro s'est arrêté (code $c)$( [ $c = 137 ] && echo ' : tué faute de RAM')" >> "$J"
  [ $(( $(date +%s) - debut )) -gt 120 ] && { debut=$(date +%s); n=0; }
  n=$((n+1)); [ $n -gt 3 ] && { echo "$(date '+%F %T') trop de plantages, j'arrête" >> "$J"; exit $c; }
  sleep 1; set --   # on rouvre sans l'URL d'origine
done
L
chmod +x "$W"
if [ -f "$D" ]; then sed -i "s#^Exec=.*#Exec=$W %u#" "$D"; update-desktop-database "${D%/*}" >/dev/null 2>&1; fi
ok "Lanceur : $W (journal des plantages : ~/nexchro-logs/plantages.log)"
relance
echo
ok "Fini. Même ~/.local/bin/nexchro seul a maintenant les réglages vidéo."
echo "   Image figée :  bash nexchro_integre.sh --dmabuf-off"
echo "   Tout annuler : bash nexchro_integre.sh --retirer"
