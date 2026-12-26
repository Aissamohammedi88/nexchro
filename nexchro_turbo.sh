#!/usr/bin/env bash
# nexchro_turbo.sh v4 : accélère Nexchro (WebKit via wry 0.52.1), le relance, et duel contre Chromium
# Usage : bash nexchro_turbo.sh          -> installe, recompile, lance Nexchro
#         bash nexchro_turbo.sh defi     -> duel de vitesse Nexchro vs Chromium
#         bash nexchro_turbo.sh /chemin/du/projet   -> si le projet n'est pas trouvé tout seul
set -u
ok(){ echo "[OK] $*"; }; ko(){ echo "[!] $*"; }
LANCEUR=/home/nexus/.local/bin/nexchro
echo "=== Nexchro Turbo v4 — démarrage ($(date +%H:%M:%S)) ==="
case "${1:-}" in --def|--defi|-d|def|defi|duel) MODE=defi ;; *) MODE=install ;; esac
echo "Mode : $MODE"
# ---------- Duel ----------
if [ "$MODE" = defi ]; then
  command -v xdotool >/dev/null || { ko "xdotool manque, installation..."; sudo apt install -y xdotool || exit 1; }
  CHR=$(command -v chromium || command -v chromium-browser || command -v google-chrome || true)
  [ -z "$CHR" ] && { ko "Chromium introuvable"; exit 1; }
  URL=${2:-https://duckduckgo.com}
  echo "Chromium : $CHR"
  pss(){ s=0; for q in $(pgrep -f -i "$1"); do v=$(awk '/^Pss:/{print $2}' /proc/$q/smaps_rollup 2>/dev/null); s=$((s+${v:-0})); done; echo $((s/1024)); }
  duel(){ nom=$1; motif=$2; titre=$3; shift 3
    pkill -f -i "$motif"; sleep 2; sync; echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null 2>&1
    t0=$(date +%s%N); "$@" "$URL" >/dev/null 2>&1 &
    for i in $(seq 1 300); do xdotool search --name "$titre" >/dev/null 2>&1 && break; sleep 0.05; done
    t1=$(date +%s%N); sleep 8
    printf "%-10s fenêtre en %5d ms   RAM réelle %5d Mo\n" "$nom" $(( (t1-t0)/1000000 )) "$(pss "$motif")"
    pkill -f -i "$motif"; sleep 2; }
  echo "Duel sur $URL (ferme Firefox avant : il prend ~2,8 Go et fait swapper)"
  for n in 1 2 3; do
    echo "--- manche $n"
    duel Nexchro 'nexchro|WebKitWebProcess|WebKitNetworkProcess' 'Nexchro' "$LANCEUR"
    duel Chromium 'chrom' 'Chrom' "$CHR" --new-window
  done
  echo "Pour le temps de chargement des pages : Scoreboard de Nexchro vs onglet Performance de Chromium, mêmes URL."
  exit 0
fi

# ---------- Installation ----------
echo "Recherche du code source de Nexchro..."
P=""
ARG="${1:-}"; [ "$ARG" = "%u" ] && ARG=""          # %u vient du fichier .desktop, on l'ignore
racine(){ # remonte d'un chemin jusqu'au dossier qui contient crates/engine-wry
  local d=$1; [ -f "$d" ] && d=$(dirname "$d")
  while [ -n "$d" ] && [ "$d" != "/" ]; do
    [ -d "$d/crates/engine-wry" ] && { echo "$d"; return 0; }; d=$(dirname "$d"); done; return 1; }
# 1) chemin donné : dossier du projet OU le binaire
[ -n "$ARG" ] && [ -e "$ARG" ] && P=$(racine "$(readlink -f "$ARG")")
# 2) le binaire compilé garde le chemin de ses sources (infos de debug)
if [ -z "$P" ]; then
  for B in "$ARG" "$LANCEUR" "$(readlink -f "$LANCEUR")"; do
    [ -f "$B" ] || continue
    echo "  lecture des chemins dans $B ..."
    while read -r c; do P=$(racine "$c") && break; done < <(
      { grep -aoE '/[A-Za-z0-9._/+-]*(crates/(engine-wry|shell)|target/(release|debug))' "$B"
        strings -a "$B" 2>/dev/null | grep -E '^/(home|opt|srv|mnt|media)/' ; } \
      | grep -vE '/\.(cargo|rustup)/' | sort -u | head -n 400)
    [ -n "$P" ] && break
  done
fi
# 3) recherche complète sur le disque
if [ -z "$P" ]; then
  echo "  recherche sur tout le disque (peut prendre 30 s)..."
  f=$(find "$HOME" /opt /srv /mnt /media \( -name .cargo -o -name .rustup -o -name target -o -name node_modules -o -name .git \) -prune -o \
        -type f -path '*/crates/engine-wry/Cargo.toml' -print 2>/dev/null | head -n1)
  [ -n "$f" ] && P=${f%/crates/engine-wry/Cargo.toml}
fi
if [ -z "$P" ]; then
  ko "le binaire $LANCEUR existe, mais son code source (dossier avec crates/engine-wry) n'est nulle part sur ce disque."
  ko "Sans le code source, on ne peut pas recompiler. Trouve le dossier avec : find / -name main.rs -path '*crates/shell*' 2>/dev/null"
  exit 1
fi
ok "projet : $P"
E="$P/crates/engine-wry"
[ -f "$E/src/lib.rs.avant_turbo" ] || cp "$E/src/lib.rs" "$E/src/lib.rs.avant_turbo"
[ -f "$E/Cargo.toml.avant_turbo" ] || cp "$E/Cargo.toml" "$E/Cargo.toml.avant_turbo"

cat > "$E/src/turbo.rs" <<'RUST'
//! turbo.rs : réglages de vitesse pour le moteur WebKit de Nexchro.
//! Appel : crate::turbo::turbo(&webview);  juste après build_as_child(...)
use std::ffi::{c_void, CString};
use webkit2gtk::glib::translate::ToGlibPtr;
use webkit2gtk::{
    CacheModel, HardwareAccelerationPolicy, SettingsExt, UserContentManager, WebContextExt,
    WebViewExt,
};
use wry::WebViewExtUnix;

/// Domaines publicitaires / pisteurs : bloqués avant même la requête réseau.
/// C'est le plus gros gain réel face à un Chromium sans bloqueur.
const BLOQUES: &[&str] = &[
    "doubleclick.net", "googlesyndication.com", "googleadservices.com",
    "google-analytics.com", "googletagmanager.com", "googletagservices.com",
    "adservice.google.com", "connect.facebook.net", "scorecardresearch.com",
    "taboola.com", "outbrain.com", "criteo.com", "criteo.net",
    "amazon-adsystem.com", "adnxs.com", "rubiconproject.com", "pubmatic.com",
    "hotjar.com", "quantserve.com", "moatads.com", "casalemedia.com",
    "openx.net", "smartadserver.com", "yieldmo.com", "media.net",
];

/// Domaines résolus à l'avance (DNS prêt avant le clic).
const DNS_AVANCE: &[&str] = &[
    "duckduckgo.com", "links.duckduckgo.com", "improving.duckduckgo.com",
    "duck.ai", "www.google.com", "www.youtube.com", "i.ytimg.com",
    "fonts.gstatic.com", "fonts.googleapis.com", "github.com", "fr.wikipedia.org",
];

pub fn turbo(webview: &wry::WebView) {
    let wv = webview.webview();

    if let Some(s) = WebViewExt::settings(&wv) {
        // GPU Intel Iris Xe de ta Latitude : rendu toujours accéléré.
        s.set_hardware_acceleration_policy(HardwareAccelerationPolicy::Always);
        // Retour / avance instantanés (page gardée en mémoire).
        s.set_enable_page_cache(true);
        // Moins de travail par frame pendant le défilement.
        s.set_enable_smooth_scrolling(false);
        // Pas d'inspecteur ni de console copiée dans le terminal en mode défi.
        s.set_enable_developer_extras(false);
        s.set_enable_write_console_messages_to_stdout(false);
    }

    if let Some(ctx) = wv.context() {
        // Cache disque + mémoire le plus agressif.
        ctx.set_cache_model(CacheModel::WebBrowser);
        for h in DNS_AVANCE {
            ctx.prefetch_dns(h);
        }
    }

    if let Some(ucm) = wv.user_content_manager() {
        bloqueur(&ucm);
    }
}

/// Compile la liste de blocage (format WebKit "content blocker") et l'attache.
/// La compilation est mise en cache sur disque : instantané aux lancements suivants.
fn bloqueur(ucm: &UserContentManager) {
    let regles: Vec<String> = BLOQUES
        .iter()
        .map(|d| {
            let d = d.replace('.', "\\\\.");
            format!(
                r#"{{"trigger":{{"url-filter":"^https?://([^/]*\\.)?{d}[:/]","load-type":["third-party"]}},"action":{{"type":"block"}}}}"#
            )
        })
        .collect();
    let json = format!("[{}]", regles.join(","));

    let dossier = std::env::var("HOME").unwrap_or_else(|_| "/tmp".into())
        + "/.cache/nexchro/filtres";
    let _ = std::fs::create_dir_all(&dossier);

    unsafe {
        use webkit2gtk::gio::ffi as gio;
        use webkit2gtk::glib::ffi as glib;
        use webkit2gtk_sys as wk;

        let chemin = CString::new(dossier).unwrap();
        let store = wk::webkit_user_content_filter_store_new(chemin.as_ptr());
        let id = CString::new("nexchro-turbo").unwrap();
        let octets = glib::g_bytes_new(json.as_ptr() as *const c_void, json.len());

        // Le gestionnaire est gardé vivant jusqu'au rappel.
        let ucm_ptr: *mut wk::WebKitUserContentManager = ucm.to_glib_full();

        unsafe extern "C" fn fini(
            src: *mut webkit2gtk::glib::gobject_ffi::GObject,
            res: *mut gio::GAsyncResult,
            data: glib::gpointer,
        ) {
            let ucm = data as *mut wk::WebKitUserContentManager;
            let mut err: *mut glib::GError = std::ptr::null_mut();
            let filtre = wk::webkit_user_content_filter_store_save_finish(
                src as *mut wk::WebKitUserContentFilterStore, res, &mut err);
            if !filtre.is_null() {
                wk::webkit_user_content_manager_add_filter(ucm, filtre);
                wk::webkit_user_content_filter_unref(filtre);
                eprintln!("[turbo] bloqueur actif");
            } else if !err.is_null() {
                let msg = std::ffi::CStr::from_ptr((*err).message).to_string_lossy();
                eprintln!("[turbo] bloqueur refusé : {msg}");
                glib::g_error_free(err);
            }
            webkit2gtk::glib::gobject_ffi::g_object_unref(ucm as *mut _);
            webkit2gtk::glib::gobject_ffi::g_object_unref(src);
        }

        wk::webkit_user_content_filter_store_save(
            store, id.as_ptr(), octets, std::ptr::null_mut(), Some(fini), ucm_ptr as glib::gpointer);
        glib::g_bytes_unref(octets);
    }
}
RUST
ok "turbo.rs écrit"

# Dépendances, mêmes versions exactes que wry 0.52.1 (aucune lib en double)
grep -q '^webkit2gtk *=' "$E/Cargo.toml" || sed -i '/^\[dependencies\]/a webkit2gtk = { version = "=2.0.1", features = ["v2_38"] }\nwebkit2gtk-sys = "=2.0.1"' "$E/Cargo.toml"
ok "dépendances webkit2gtk ajoutées"

# "mod turbo;" à la fin du fichier (pas avant les commentaires //! du début)
sed -i '/^mod turbo;$/d' "$E/src/lib.rs"; printf '\nmod turbo;\n' >> "$E/src/lib.rs"
ok "mod turbo; placé en fin de lib.rs"

# open_devtools() n'existe en release que si wry a la fonction "devtools"
python3 - "$E/Cargo.toml" "$P/Cargo.toml" <<'PY'
import re,sys
for f in sys.argv[1:]:
    t=open(f).read(); o=t
    def fix(m):
        l=m.group(0)
        if 'devtools' in l or 'workspace' in l and '{' not in l.split('=',1)[1].replace('{ workspace','{workspace'): pass
        if 'devtools' in l: return l
        v=re.match(r'(\s*wry\s*=\s*)"([^"]+)"\s*$',l)
        if v: return f'{v.group(1)}{{ version = "{v.group(2)}", features = ["devtools"] }}'
        if 'features' in l: return re.sub(r'features\s*=\s*\[', 'features = ["devtools", ', l, 1)
        if l.rstrip().endswith('}'): return l.rstrip()[:-1].rstrip()+', features = ["devtools"] }'
        if re.match(r'\s*wry\.workspace\s*=\s*true',l): return 'wry = { workspace = true, features = ["devtools"] }'
        return l
    t=re.sub(r'(?m)^\s*wry(\.workspace)?\s*=.*$',fix,t)
    if t!=o: open(f,'w').write(t); print("[OK] wry + devtools dans",f)
PY

# Appel juste après build_as_child
if grep -q 'turbo::turbo' "$E/src/lib.rs"; then ok "appel déjà présent"
else
  L=$(grep -n 'build_as_child' "$E/src/lib.rs" | head -n1 | cut -d: -f1)
  LIGNE=$(sed -n "${L}p" "$E/src/lib.rs")
  if [[ "$LIGNE" =~ let[[:space:]]+(mut[[:space:]]+)?([a-z_]+)[[:space:]]*=.*build_as_child.*\;[[:space:]]*$ ]]; then
    V=${BASH_REMATCH[2]}
    sed -i "${L}a \        crate::turbo::turbo(&${V});" "$E/src/lib.rs"
    ok "appel ajouté ligne $((L+1)) : crate::turbo::turbo(&$V);"
  else
    ko "ajoute toi-même, juste après la création du WebView (vers la ligne $L) :"
    echo "        crate::turbo::turbo(&TON_WEBVIEW);"
    sed -n "$((L-3)),$((L+6))p" "$E/src/lib.rs"
  fi
fi

# Compilation optimisée au maximum
if ! grep -q '^\[profile.release\]' "$P/Cargo.toml"; then
cat >> "$P/Cargo.toml" <<'TOML'

[profile.release]
opt-level = 3
lto = "fat"
codegen-units = 1
panic = "abort"
strip = true
debug = false
TOML
ok "profil release max ajouté"
else ko "[profile.release] existe déjà dans $P/Cargo.toml, laissé tel quel"; fi

echo "Compilation release optimisée : 3 à 10 min, la progression s affiche ci-dessous..."
cd "$P" && export RUSTFLAGS="-C target-cpu=native" && cargo build --release
BIN="$P/target/release/nexchro"
[ -x "$BIN" ] || { ko "compilation ratée, sauvegardes : *.avant_turbo"; exit 1; }
ok "binaire : $BIN"
if file "$LANCEUR" 2>/dev/null | grep -q ELF; then
  cp "$LANCEUR" "$LANCEUR.avant_turbo" && cp --remove-destination "$BIN" "$LANCEUR" && ok "$LANCEUR remplacé par la version turbo (ancienne : $LANCEUR.avant_turbo)"
else ok "lanceur : $LANCEUR (script, laissé tel quel)"; fi
echo
echo "Lancement de Nexchro optimisé (journal : /tmp/nexchro_turbo.log)..."
pkill -f -i 'target/(release|debug)/nexchro' 2>/dev/null; sleep 1
nohup "$BIN" https://duckduckgo.com >/tmp/nexchro_turbo.log 2>&1 &
sleep 6
if pgrep -f "$BIN" >/dev/null; then ok "Nexchro tourne (PID $(pgrep -f "$BIN" | head -n1))"
  grep -q "bloqueur actif" /tmp/nexchro_turbo.log && ok "bloqueur pub actif" || ko "bloqueur pas encore confirmé, voir /tmp/nexchro_turbo.log"
else ko "Nexchro s'est fermé, fin du journal :"; tail -n 20 /tmp/nexchro_turbo.log; fi
echo; echo "Duel ensuite : bash $0 defi"
