#!/usr/bin/env bash
# Nexchro : les pages s'affichent tout de suite (plus besoin de changer d'onglet pour rafraîchir)
# Cause : l'interface egui ne se redessine que quand tu bouges la souris ou changes d'onglet,
#         donc la page chargée par WebKit reste figée à l'écran. On force un rafraîchissement à 60 i/s.
# bash nexchro_rapide.sh            installer (sauvegarde + compilation + test + installation)
# bash nexchro_rapide.sh --retirer  tout remettre comme avant
set -u
P="$HOME/nexchro-browser-v0.1"; S="$P/crates/shell"; BIN="$HOME/.local/bin/nexchro"
SAUV="$HOME/nexchro-logs/avant-rapide"; LOG=/tmp/nexchro_rapide_build.log
ok(){ printf '\e[32m✔ %s\e[0m\n' "$*"; }; ko(){ printf '\e[31m✘ %s\e[0m\n' "$*"; }; info(){ printf '\e[33m➜ %s\e[0m\n' "$*"; }
echo -e "\e[35m===== NEXCHRO : PAGES ULTRA RAPIDES =====\e[0m"
lanceur(){ [ -x "$HOME/.local/bin/nexchro-video" ] && echo "$HOME/.local/bin/nexchro-video" || echo "$BIN"; }
remettre(){ [ -d "$SAUV/src" ] && cp -f "$SAUV"/src/*.rs "$S/src/"; }

if [ "${1:-}" = "--retirer" ]; then
  remettre && ok "Code source remis"
  [ -f "$BIN.avant_rapide" ] && cp --remove-destination "$BIN.avant_rapide" "$BIN" && ok "Binaire d'avant remis"
  pkill -x nexchro 2>/dev/null; sleep 1; nohup "$(lanceur)" >/tmp/nexchro.log 2>&1 & ok "Nexchro relancé"; exit 0
fi

[ -d "$S/src" ] || { ko "Dossier introuvable : $S/src"; exit 1; }
ok "Projet : $P"
if grep -rq "nexchro_rapide" "$S/src"; then ok "Déjà installé."; exit 0; fi

info "1/5 Réparation d'apt (le message « dpkg a été interrompu »)"
sudo dpkg --configure -a && sudo apt-get install -f -y -qq >/dev/null 2>&1 && ok "apt réparé" || ko "apt pas réparé (ça n'empêche pas la suite)"

info "2/5 Sauvegarde du code"
rm -rf "$SAUV"; mkdir -p "$SAUV/src" && cp -f "$S"/src/*.rs "$SAUV/src/" && ok "Sauvegarde : $SAUV"

info "3/5 Ajout du rafraîchissement automatique"
python3 - "$S/src" <<'PY' || { ko "Endroit introuvable dans le code, je ne touche à rien."; remettre; exit 1; }
import os,re,sys
src=sys.argv[1]
ordre=[f for f in ("app.rs","ui.rs","main.rs","lib.rs") if os.path.exists(os.path.join(src,f))]
ordre+=sorted(f for f in os.listdir(src) if f.endswith(".rs") and f not in ordre)
LIGNE='{c}.request_repaint_after(std::time::Duration::from_millis(16)); // nexchro_rapide : la page s\'affiche sans changer d\'onglet'
# a) fonction update(&mut self, ctx: &egui::Context, ...) d'eframe
for f in ordre:
    p=os.path.join(src,f); t=open(p,encoding="utf-8").read()
    m=re.search(r'fn\s+update\s*\(\s*&\s*mut\s+self\s*,\s*(\w+)\s*:\s*&\s*(?:[\w:]*::)?Context\b[^)]*\)[^{]*\{',t)
    if m:
        c=m.group(1); e=m.end()
        ls=t.rfind("\n",0,m.start())+1; ind=re.match(r'\s*',t[ls:]).group(0)+"    "
        t=t[:e]+"\n"+ind+LIGNE.format(c=c)+t[e:]
        open(p,"w",encoding="utf-8").write(t); print(f"   ajouté au début de update() dans {f} (variable {c})"); sys.exit(0)
# b) sinon : à côté du bouton Extensions de la barre
for f in ordre:
    p=os.path.join(src,f); L=open(p,encoding="utf-8").read().split("\n")
    for i,l in enumerate(L):
        if '"Extensions' not in l or l.strip().startswith(("//",".",")","\"")): continue
        j=i-1
        while j>=0 and not L[j].strip(): j-=1
        if j>=0 and not L[j].rstrip().endswith((";","{","}")): continue
        m=re.search(r'\b(ui|\w*_ui|ui_\w*|bar|barre|toolbar|row|h)\b(?=\s*[\.,)])',l)
        if not m: continue
        ind=l[:len(l)-len(l.lstrip())]
        L.insert(i,ind+LIGNE.format(c=m.group(1)+".ctx()"))
        open(p,"w",encoding="utf-8").write("\n".join(L)); print(f"   ajouté près d'Extensions dans {f}, ligne {i+1}"); sys.exit(0)
sys.exit(1)
PY
ok "Rafraîchissement ajouté"

info "4/5 Compilation"
if [ -x "$P/target/release/nexchro" ]; then MODE=release; FLAG=--release; else MODE=debug; FLAG=; fi
touch /tmp/.nexchro_debut
( cd "$P" && cargo build $FLAG 2>&1 | tee "$LOG" )
NEW="$P/target/$MODE/nexchro"
if ! grep -q "^error" "$LOG" && [ -x "$NEW" ] && [ "$NEW" -nt /tmp/.nexchro_debut ]; then ok "Compilé : $NEW"
else ko "La compilation a échoué : j'ai remis le code, ton Nexchro n'a pas changé."
  grep -E "^error" -A12 "$LOG" | head -40; echo "Envoie-moi ces lignes."; remettre; exit 1; fi

info "5/5 Test de démarrage (une fenêtre s'ouvre 8 s)"
pkill -x nexchro 2>/dev/null; sleep 1
timeout 8 "$NEW" >/tmp/nexchro_rapide_test.log 2>&1
if [ $? -ne 124 ]; then ko "Le nouveau Nexchro s'arrête tout seul : je n'installe rien."; tail -20 /tmp/nexchro_rapide_test.log; remettre; exit 1; fi
ok "Démarrage OK"
[ -f "$BIN.avant_rapide" ] || cp -f "$BIN" "$BIN.avant_rapide"
cp --remove-destination "$NEW" "$BIN" && chmod +x "$BIN" && ok "Installé (ancien binaire : $BIN.avant_rapide)"
nohup "$(lanceur)" >/tmp/nexchro.log 2>&1 &
echo; ok "Nexchro relancé : les pages doivent s'afficher dès qu'elles sont chargées."
echo "   Pour annuler : bash nexchro_rapide.sh --retirer"
