#!/usr/bin/env bash
# Nexchro : vidéo fluide (décodage GPU Intel + option DMABuf), SANS recompiler ni toucher au binaire
# bash nexchro_video.sh               installer (codecs + lanceur)
# bash nexchro_video.sh --dmabuf-off  si l'image fige / saccade encore
# bash nexchro_video.sh --dmabuf-on   revenir au rendu DMABuf normal
# bash nexchro_video.sh --retirer     tout enlever
set -u
BIN="$HOME/.local/bin/nexchro"; W="$HOME/.local/bin/nexchro-video"
ENVF="$HOME/.config/nexchro/video.env"; D="$HOME/.local/share/applications/nexchro.desktop"
ok(){ printf '\e[32m✔ %s\e[0m\n' "$*"; }; ko(){ printf '\e[31m✘ %s\e[0m\n' "$*"; }; info(){ printf '\e[33m➜ %s\e[0m\n' "$*"; }
echo -e "\e[35m===== NEXCHRO : VIDÉO FLUIDE =====\e[0m"
relance(){ pkill -x nexchro 2>/dev/null; sleep 1; nohup "$W" >/tmp/nexchro_video.log 2>&1 & ok "Nexchro relancé"; }

case "${1:-}" in
  --dmabuf-off) sed -i 's/^#\?export WEBKIT_DISABLE_DMABUF_RENDERER=.*/export WEBKIT_DISABLE_DMABUF_RENDERER=1/' "$ENVF"; ok "DMABuf désactivé"; relance; exit 0;;
  --dmabuf-on)  sed -i 's/^export WEBKIT_DISABLE_DMABUF_RENDERER=.*/#export WEBKIT_DISABLE_DMABUF_RENDERER=1/' "$ENVF"; ok "DMABuf réactivé"; relance; exit 0;;
  --retirer) rm -f "$W" "$ENVF"; [ -f "$D.avant_video" ] && mv -f "$D.avant_video" "$D"; update-desktop-database "$HOME/.local/share/applications" >/dev/null 2>&1; ok "Tout est enlevé, Nexchro redémarre comme avant"; exit 0;;
esac

[ -x "$BIN" ] || { ko "Nexchro introuvable : $BIN"; exit 1; }
ok "Nexchro : $BIN (le binaire n'est pas modifié)"

info "1/4 Codecs vidéo et décodage GPU (mot de passe sudo)"
PKG="gstreamer1.0-libav gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-plugins-ugly gstreamer1.0-gl intel-media-va-driver vainfo"
apt-cache show gstreamer1.0-vaapi >/dev/null 2>&1 && PKG="$PKG gstreamer1.0-vaapi"
sudo apt-get update -qq && sudo apt-get install -y $PKG && ok "Paquets installés" || ko "Installation incomplète (regarde les lignes au-dessus)"

info "2/4 Test du décodage GPU"
if vainfo 2>&1 | grep -q "VAProfileH264"; then ok "Le GPU décode la vidéo (H.264$(vainfo 2>/dev/null | grep -q VP9 && echo ', VP9')$(vainfo 2>/dev/null | grep -q AV1 && echo ', AV1'))"; GPU=1
else ko "Décodage GPU indisponible : la vidéo sera décodée par le processeur"; vainfo 2>&1 | tail -3; GPU=0; fi

info "3/4 Réglages vidéo"
mkdir -p "$(dirname "$ENVF")"
if [ ! -f "$ENVF" ]; then cat > "$ENVF" <<EOF
# Réglages vidéo Nexchro (lus à chaque lancement)
export GST_VAAPI_ALL_DRIVERS=1
export LIBVA_DRIVER_NAME=iHD
# Retire le # ci-dessous (ou lance --dmabuf-off) si l'image fige encore :
#export WEBKIT_DISABLE_DMABUF_RENDERER=1
EOF
fi
[ $GPU = 0 ] && sed -i 's/^export LIBVA_DRIVER_NAME=iHD/#export LIBVA_DRIVER_NAME=iHD/' "$ENVF"
cat > "$W" <<EOF
#!/usr/bin/env bash
[ -f "$ENVF" ] && . "$ENVF"
exec "$BIN" "\$@"
EOF
chmod +x "$W"; ok "Lanceur : $W"

info "4/4 Raccourci du menu"
mkdir -p "$(dirname "$D")"
[ -f "$D" ] && [ ! -f "$D.avant_video" ] && cp "$D" "$D.avant_video"
if [ -f "$D" ]; then sed -i "s#^Exec=.*#Exec=$W %u#" "$D"
else cat > "$D" <<EOF
[Desktop Entry]
Type=Application
Name=Nexchro
Exec=$W %u
Icon=web-browser
Terminal=false
Categories=Network;WebBrowser;
MimeType=text/html;x-scheme-handler/http;x-scheme-handler/https;
EOF
fi
update-desktop-database "$(dirname "$D")" >/dev/null 2>&1
ok "Le menu lance maintenant Nexchro avec les réglages vidéo"
relance
echo
echo "Teste une vidéo YouTube. Si elle saccade ou fige encore :  bash nexchro_video.sh --dmabuf-off"
echo "Pour tout enlever :  bash nexchro_video.sh --retirer"
