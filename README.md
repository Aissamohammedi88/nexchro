<div align="center">
🌐 Nexchro Browser

The browser that doesn't gamble on a single engine.

A desktop browser in Rust where the rendering engine is a swappable component, not a foundation.

License: MIT Rust Version LOC

WebKit today. Servo tomorrow. Your choice, always.
</div>
🎯 Why Nexchro Exists

Every mainstream browser is welded to one engine. If the engine crashes, the tab dies. If the engine is slow on a site, you're stuck with it. If a better engine ships tomorrow, you wait years for the vendor to adopt it.

Nexchro flips the model: the orchestrator owns the session, the engines just render. Swap them, route around them, survive their failures.

┌──────────────────────────────────────────────┐
│              YOU (tabs, palette, DevTools)   │
├──────────────────────────────────────────────┤
│         ORCHESTRATOR (session owner)         │
│   routing · failover · policies · state      │
├──────────┬──────────────┬────────────────────┤
│  WebKit  │    Servo     │   Mock Engine      │
│  (wry)   │  (optional)  │ (deterministic)    │
└──────────┴──────────────┴────────────────────┘

⚡ Feature Highlights
Feature	What it does
🔀 Engine-agnostic core	One engine API, three implementations (WebKit/wry, Servo, mock)
🛡️ Auto-failover	Engine crash? The orchestrator reroutes to the fallback and restores the tab — policy persisted in DB
🗺️ Domain routing	Pin specific domains to specific engines (routing_policy.json)
🧰 Full DevTools	Console, REPL, network journal, F12 DOM inspector
⌨️ Ctrl+K palette	Every action, one keystroke away
🧊 Tab freezing	Inactive tabs suspended — RAM stays flat as your tab count grows
📊 Live RAM scoreboard	Per-tab, per-engine memory usage in real time
🤖 Built-in copilot	Contextual assistant plugged into page state
🏗️ Architecture at a Glance

    9 Rust crates, ~9,900 lines — no bloat, every crate has a job
    Orchestrator-first design: sessions, cookies, and scroll state live outside the engine, so a crash costs you nothing
    Deterministic mock engine: run the full UI/UX pipeline in CI without a single network call

# Quick start
lancer.cat > build-siliciumos.sh <<'EOF'
#!/usr/bin/env bash
# build-siliciumos.sh — assemble SiliciumOS + extras (Kasm, akmods-keys)
# Usage : ./build-siliciumos.sh [dossier_des_archives]
set -Eeuo pipefail
shopt -s nullglob

SRC="$(cd "${1:-.}" && pwd)"
OUT="$SRC/build"
STAGE="$OUT/siliciumos-2026"
EXTRAS="$STAGE/opt/extras"
LOG="$OUT/build.log"
DATE="$(date +%Y%m%d-%H%M)"

OS_ZIP="$SRC/siliciumos-2026.zip"
AKM_ZIP="$SRC/silverblue-akmods-keys-master.zip"
KASM_TGZ="$(ls "$SRC"/kasm_release_1.19.0*.tar.gz 2>/dev/null | head -1 || true)"

c_ok()  { printf '\e[32m[OK]\e[0m   %s\n' "$*"; }
c_inf() { printf '\e[36m[..]\e[0m   %s\n' "$*"; }
c_war() { printf '\e[33m[!!]\e[0m   %s\n' "$*"; }
die()   { printf '\e[31m[ERR]\e[0m  %s\n' "$*" >&2; exit 1; }
trap 'die "échec ligne $LINENO : $BASH_COMMAND (voir $LOG)"' ERR

mkdir -p "$OUT"; : > "$LOG"
exec > >(tee -a "$LOG") 2>&1

# 1. outils
for t in unzip tar file sha256sum zip; do
  command -v "$t" >/dev/null || die "outil manquant : $t  →  sudo apt install $t   (ou dnf install $t)"
done
c_ok "outils présents"

# 2. diagnostic d'une archive (c'est là que tes extractions plantaient)
check_archive() {  # $1=fichier  $2=zip|gzip
  local f="$1" want="$2" kind
  [[ -f "$f" ]] || die "introuvable : $f"
  [[ -s "$f" ]] || die "fichier vide (téléchargement raté) : $f"
  kind="$(file -b "$f")"
  case "$kind" in
    *HTML*|*ASCII\ text*) die "$(basename "$f") n'est PAS une archive mais une page web/texte : re-télécharge-le. ($kind)";;
  esac
  if [[ $want == zip ]]; then
    [[ $kind == *Zip* ]] || die "$(basename "$f") n'est pas un zip : $kind"
    unzip -tq "$f" >/dev/null || die "$(basename "$f") est corrompu (unzip -t a échoué)"
  else
    [[ $kind == *gzip* ]] || die "$(basename "$f") n'est pas un .tar.gz : $kind"
    tar -tzf "$f" >/dev/null || die "$(basename "$f") est corrompu ou tronqué (tar -tzf a échoué)"
  fi
  c_ok "$(basename "$f") valide  ($(du -h "$f" | cut -f1), sha256 $(sha256sum "$f" | cut -c1-12)…)"
}

# 3. extraction qui aplatit le dossier racine unique (ex: xxx-master/)
extract_flat() {  # $1=archive  $2=destination
  local a="$1" dest="$2" tmp; tmp="$(mktemp -d)"
  case "$a" in
    *.zip)          unzip -q "$a" -d "$tmp" ;;
    *.tar.gz|*.tgz) tar -xzf "$a" -C "$tmp" --no-same-owner ;;
  esac
  mkdir -p "$dest"
  local items=("$tmp"/* "$tmp"/.[!.]*)
  if (( ${#items[@]} == 1 )) && [[ -d ${items[0]} ]]; then
    cp -a "${items[0]}"/. "$dest"/
  else
    cp -a "$tmp"/. "$dest"/
  fi
  rm -rf "$tmp"
}

c_inf "vérification des archives dans $SRC"
check_archive "$OS_ZIP" zip
[[ -f $AKM_ZIP ]]  && check_archive "$AKM_ZIP" zip    || c_war "akmods-keys absent : ignoré"
[[ -n $KASM_TGZ ]] && check_archive "$KASM_TGZ" gzip  || c_war "Kasm absent : ignoré"

# 4. base SiliciumOS (celle qui compilait déjà)
rm -rf "$STAGE"
c_inf "extraction de SiliciumOS"
extract_flat "$OS_ZIP" "$STAGE"
c_ok "SiliciumOS → $STAGE"

# 5. extras : rangés, PAS compilés dans le système
mkdir -p "$EXTRAS"
if [[ -f $AKM_ZIP ]]; then
  extract_flat "$AKM_ZIP" "$EXTRAS/akmods-keys"
  chmod +x "$EXTRAS/akmods-keys/"*.sh 2>/dev/null || true
  c_ok "akmods-keys → /opt/extras/akmods-keys"
fi
if [[ -n $KASM_TGZ ]]; then
  mkdir -p "$EXTRAS/kasm"
  cp "$KASM_TGZ" "$EXTRAS/kasm/"
  tar -xzf "$KASM_TGZ" -C "$EXTRAS/kasm" --no-same-owner
  c_ok "Kasm → /opt/extras/kasm  ($(basename "$KASM_TGZ"))"
fi

# 6. LISEZMOI en UTF-8 propre (corrige les � de ton aperçu)
cat > "$EXTRAS/LISEZMOI-Extras.md" <<'MD'
<meta charset="utf-8">

# Extras SiliciumOS (optionnels)

Composants fournis au choix de l'utilisateur. Utilisez-les ou ignorez-les.

| Composant | Emplacement | Prérequis pour fonctionner |
|---|---|---|
| Kasm Workspaces 1.19.0 | /opt/extras/kasm | Hôte Linux + Docker : `sudo bash kasm_release/install.sh` |
| akmods-keys | /opt/extras/akmods-keys | Fedora Silverblue/Kinoite + Secure Boot : `sudo bash setup.sh` |

Ces composants ne s'exécutent pas nativement sous SiliciumOS. Ils sont inclus comme ressources, pour usage sur une machine compatible.

SiliciumOS - Aïssa Mohammedi & Szymon Paweł Polak
MD
c_ok "LISEZMOI-Extras.md écrit en UTF-8"

# 7. build de la base avec SON propre script, comme avant
cd "$STAGE"
if   [[ -x ./build.sh ]]; then c_inf "lancement ./build.sh";        ./build.sh
elif [[ -f Makefile ]];   then c_inf "lancement make -j$(nproc)";  make -j"$(nproc)"
elif [[ -f ./build.sh ]]; then c_inf "lancement bash build.sh";     bash ./build.sh
else c_war "aucun build.sh/Makefile dans SiliciumOS : assemblage seul"
fi
cd "$OUT"

# 8. paquet final + empreinte
FINAL="$OUT/siliciumos-2026-full-$DATE.tar.gz"
tar -czf "$FINAL" -C "$OUT" siliciumos-2026
tar -tzf "$FINAL" >/dev/null
sha256sum "$FINAL" > "$FINAL.sha256"
c_ok "paquet : $FINAL ($(du -h "$FINAL" | cut -f1))"
c_ok "empreinte : $FINAL.sha256"
echo; echo "Log complet : $LOG"
EOF
chmod +x build-siliciumos.sh
./build-siliciumos.sh .


🧪 The Demo That Sells It

    Open 3 tabs on WebKit
    Kill the engine process (kill -9 from another terminal)
    Watch tabs reroute to fallback — scroll position preserved, session intact

Try that on a monolithic browser.
📜 Licensing

Deliberately split:

    Core + engine adapters + UI → MIT — fork it, embed it, ship it
    NEXCHRO Orchestrator → proprietary license, held by the author

The interesting ideas (failover, routing, state ownership) stay protected. Everything you need to build on top stays free.
🗺️ Roadmap

    Extension API (v0.2)
    Third-party engine registration
    Per-domain privacy profiles
    Servo promoted from optional to co-equal
    Session sync across devices

<div align="center">

v0.1 — 9 crates, one idea: engines should be replaceable.

⭐ Star it if you believe browsers should compete on architecture, not momentum.
</div>
