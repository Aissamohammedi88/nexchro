#!/usr/bin/env bash
# nexchro-extras.sh — ajoute Extensions, Outils, Theme et répare Reculer/Avancer
# dans Nexchro Browser v0.1 (Rust + egui + WebKit). Sauvegarde avant, remise
# automatique du code d'origine si la compilation échoue.
# Nexchro Browser — Copyright (c) 2026 Aissa Mohammedi — MIT.
set -u
P="${NEXCHRO_DIR:-$HOME/nexchro-browser-v0.1}"
cd "$P" 2>/dev/null || { echo "[ERREUR] Dossier introuvable : $P"; exit 1; }
[ -f crates/shell/src/ui.rs ] && [ -f crates/shell/src/main.rs ] || { echo "[ERREUR] crates/shell/src/ui.rs ou main.rs introuvable dans $P"; exit 1; }
[ -s "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"
command -v cargo >/dev/null || { echo "[ERREUR] cargo introuvable"; exit 1; }
command -v python3 >/dev/null || { echo "[ERREUR] python3 introuvable"; exit 1; }

B="$HOME/nexchro-logs/backup-extras-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$B"
cp crates/shell/src/ui.rs crates/shell/src/main.rs "$B"/
[ -e crates/shell/src/extras.rs ] && cp crates/shell/src/extras.rs "$B"/
echo "== Copie de sécurité : $B"
restaurer() {
  cp "$B/ui.rs" "$B/main.rs" crates/shell/src/
  if [ -e "$B/extras.rs" ]; then cp "$B/extras.rs" crates/shell/src/; else rm -f crates/shell/src/extras.rs; fi
  echo "== Ton code d'origine est remis tel quel (copie : $B)."
}

cat > crates/shell/src/extras.rs <<'EOF_RS'
//! extras.rs — Extensions, Outils et Thèmes de Nexchro (ajout v0.1.1).
//!
//! - Reculer / Avancer fiables : le shell tient son propre historique par
//!   onglet, en plus de celui du moteur (marche même si le moteur ne remonte
//!   pas `HistoryChanged`, ou quand la vue WebKit partagée recharge l'onglet).
//! - Extensions : scripts JS et styles CSS injectés dans les pages (façon
//!   Greasemonkey / Stylus), activables une par une, import .user.js / .js / .css.
//! - Outils : page d'accueil, moteur de recherche, zoom des pages, pages
//!   sombres, taille de l'interface, bouton Accueil.
//! - Thèmes : Nexchro, Clair, Minuit, Hacker, Personnalisé.
//!
//! Tout l'état vit dans un `thread_local` (le shell est mono-thread) et se
//! sauvegarde dans ~/.local/share/nexchro/extras.conf. Aucune autre crate
//! n'est modifiée : tout passe par l'API existante de `BrowserApp`.
//!
//! Nexchro Browser — Copyright (c) 2026 Aissa Mohammedi — MIT.

use std::cell::RefCell;
use std::collections::HashMap;
use std::fmt::Write as _;
use std::path::PathBuf;
use std::time::{Duration, Instant};

use engine_api::{EngineKind, TabId};
use url::Url;

use crate::app::BrowserApp;

/// Moteurs de recherche proposés (index 0 = comportement d'origine de Nexchro).
const MOTEURS: [(&str, &str); 6] = [
    ("Par défaut (Nexchro)", ""),
    ("DuckDuckGo", "https://duckduckgo.com/?q="),
    ("Google", "https://www.google.com/search?q="),
    ("Brave Search", "https://search.brave.com/search?q="),
    ("Startpage", "https://www.startpage.com/do/search?q="),
    ("Qwant", "https://www.qwant.com/?q="),
];

const CSS_SOMBRE: &str = "html{filter:invert(0.92) hue-rotate(180deg)!important;background:#111!important}\
img,video,picture,canvas,iframe,svg{filter:invert(1) hue-rotate(180deg)!important}";

fn rgb(r: u8, g: u8, b: u8) -> egui::Color32 {
    egui::Color32::from_rgb(r, g, b)
}

fn weak(text: impl Into<String>) -> egui::RichText {
    egui::RichText::new(text).weak()
}

// ---------------------------------------------------------------------------
// Modèle
// ---------------------------------------------------------------------------

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Onglet {
    Extensions,
    Outils,
    Theme,
}

const ONGLETS: [(Onglet, &str, &str); 3] = [
    (Onglet::Extensions, "Extensions", "Ajouter et gérer vos scripts et styles"),
    (Onglet::Outils, "Outils", "Accueil, recherche, zoom, pages sombres"),
    (Onglet::Theme, "Theme", "Couleurs de Nexchro"),
];

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum ExtKind {
    Js,
    Css,
}

impl ExtKind {
    fn label(self) -> &'static str {
        match self {
            ExtKind::Js => "JS",
            ExtKind::Css => "CSS",
        }
    }
}

#[derive(Clone, Debug)]
pub struct Extension {
    pub nom: String,
    pub actif: bool,
    pub kind: ExtKind,
    /// `*` = tous les sites ; sinon liste séparée par des virgules :
    /// `github.com`, `*://*.wikipedia.org/*`, `https://exemple.com/page`.
    pub cible: String,
    pub code: String,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Theme {
    Nexchro,
    Clair,
    Minuit,
    Hacker,
    Perso,
}

impl Theme {
    const TOUS: [Theme; 5] = [
        Theme::Nexchro,
        Theme::Clair,
        Theme::Minuit,
        Theme::Hacker,
        Theme::Perso,
    ];

    fn label(self) -> &'static str {
        match self {
            Theme::Nexchro => "Nexchro",
            Theme::Clair => "Clair",
            Theme::Minuit => "Minuit",
            Theme::Hacker => "Hacker",
            Theme::Perso => "Personnalise",
        }
    }

    fn description(self) -> &'static str {
        match self {
            Theme::Nexchro => "sombre, accent violet (origine)",
            Theme::Clair => "fond clair pour le jour",
            Theme::Minuit => "bleu nuit, accent bleu",
            Theme::Hacker => "noir et vert terminal",
            Theme::Perso => "sombre, ta couleur d'accent",
        }
    }

    fn cle(self) -> &'static str {
        match self {
            Theme::Nexchro => "nexchro",
            Theme::Clair => "clair",
            Theme::Minuit => "minuit",
            Theme::Hacker => "hacker",
            Theme::Perso => "perso",
        }
    }

    fn depuis_cle(s: &str) -> Theme {
        Theme::TOUS
            .into_iter()
            .find(|t| t.cle() == s)
            .unwrap_or(Theme::Nexchro)
    }
}

#[derive(Default)]
struct Historique {
    urls: Vec<String>,
    pos: usize,
}

pub struct Extras {
    panneau: Option<Onglet>,
    extensions: Vec<Extension>,
    // Formulaire d'extension
    f_nom: String,
    f_kind: ExtKind,
    f_cible: String,
    f_code: String,
    f_fichier: String,
    f_edit: Option<usize>,
    message: String,
    // Outils
    accueil: String,
    recherche: usize,
    zoom_page: f32,
    zoom_ui: f32,
    bouton_accueil: bool,
    pages_sombres: bool,
    // Thème
    theme: Theme,
    accent: egui::Color32,
    // Interne
    theme_applique: bool,
    derniere_injection: Option<(u64, String)>,
    historiques: HashMap<u64, Historique>,
    nav_attendue: Option<(u64, String, Instant)>,
}

impl Default for Extras {
    fn default() -> Self {
        Self {
            panneau: None,
            extensions: Vec::new(),
            f_nom: String::new(),
            f_kind: ExtKind::Js,
            f_cible: "*".into(),
            f_code: String::new(),
            f_fichier: String::new(),
            f_edit: None,
            message: String::new(),
            accueil: "about:nexchro".into(),
            recherche: 0,
            zoom_page: 1.0,
            zoom_ui: 1.0,
            bouton_accueil: true,
            pages_sombres: false,
            theme: Theme::Nexchro,
            accent: crate::ui::ACCENT_PUBLIC,
            theme_applique: false,
            derniere_injection: None,
            historiques: HashMap::new(),
            nav_attendue: None,
        }
    }
}

thread_local! {
    static ETAT: RefCell<Option<Extras>> = const { RefCell::new(None) };
}

/// Accès unique à l'état (ne jamais rappeler `with` depuis l'intérieur).
fn with<R>(f: impl FnOnce(&mut Extras) -> R) -> R {
    ETAT.with(|cell| {
        let mut garde = cell.borrow_mut();
        let ex = garde.get_or_insert_with(Extras::charger);
        f(ex)
    })
}

// ---------------------------------------------------------------------------
// Sauvegarde
// ---------------------------------------------------------------------------

fn chemin_conf() -> PathBuf {
    let home = std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));
    home.join(".local/share/nexchro/extras.conf")
}

fn esc(s: &str) -> String {
    let mut o = String::with_capacity(s.len());
    for c in s.chars() {
        match c {
            '\\' => o.push_str("\\\\"),
            '\n' => o.push_str("\\n"),
            '\r' => o.push_str("\\r"),
            _ => o.push(c),
        }
    }
    o
}

fn unesc(s: &str) -> String {
    let mut o = String::with_capacity(s.len());
    let mut it = s.chars();
    while let Some(c) = it.next() {
        if c != '\\' {
            o.push(c);
            continue;
        }
        match it.next() {
            Some('n') => o.push('\n'),
            Some('r') => o.push('\r'),
            Some('\\') => o.push('\\'),
            Some(x) => {
                o.push('\\');
                o.push(x);
            }
            None => o.push('\\'),
        }
    }
    o
}

fn exemples() -> Vec<Extension> {
    vec![
        Extension {
            nom: "Exemple : barre de defilement fine".into(),
            actif: false,
            kind: ExtKind::Css,
            cible: "*".into(),
            code: "::-webkit-scrollbar{width:8px;height:8px}\n\
                   ::-webkit-scrollbar-thumb{background:#7c5cff;border-radius:4px}\n\
                   ::-webkit-scrollbar-track{background:transparent}"
                .into(),
        },
        Extension {
            nom: "Exemple : mode lecture".into(),
            actif: false,
            kind: ExtKind::Css,
            cible: "*".into(),
            code: "aside,nav,footer,[role=complementary]{display:none!important}\n\
                   main,article{max-width:780px!important;margin:auto!important;\
                   font-size:18px!important;line-height:1.6!important}"
                .into(),
        },
        Extension {
            nom: "Exemple : temps de lecture".into(),
            actif: false,
            kind: ExtKind::Js,
            cible: "*".into(),
            code: "const mots = (document.body.innerText || '').split(/\\s+/).length;\n\
                   const b = document.createElement('div');\n\
                   b.textContent = Math.max(1, Math.round(mots / 230)) + ' min de lecture';\n\
                   b.style.cssText = 'position:fixed;bottom:12px;right:12px;z-index:2147483647;\
                   background:#7c5cff;color:#fff;padding:6px 10px;border-radius:8px;font:13px sans-serif';\n\
                   document.body.appendChild(b);"
                .into(),
        },
    ]
}

impl Extras {
    fn charger() -> Extras {
        let mut ex = Extras::default();
        let Ok(txt) = std::fs::read_to_string(chemin_conf()) else {
            ex.extensions = exemples();
            return ex;
        };
        let mut courante: Option<Extension> = None;
        for ligne in txt.lines() {
            if ligne == "[ext]" {
                if let Some(e) = courante.take() {
                    ex.extensions.push(e);
                }
                courante = Some(Extension {
                    nom: String::new(),
                    actif: true,
                    kind: ExtKind::Js,
                    cible: "*".into(),
                    code: String::new(),
                });
                continue;
            }
            let Some((k, v)) = ligne.split_once('=') else {
                continue;
            };
            if let Some(e) = courante.as_mut() {
                match k {
                    "nom" => e.nom = unesc(v),
                    "actif" => e.actif = v == "1",
                    "type" => {
                        e.kind = if v == "css" { ExtKind::Css } else { ExtKind::Js }
                    }
                    "cible" => e.cible = unesc(v),
                    "code" => e.code = unesc(v),
                    _ => {}
                }
                continue;
            }
            match k {
                "accueil" => ex.accueil = unesc(v),
                "recherche" => {
                    ex.recherche = v.parse::<usize>().unwrap_or(0).min(MOTEURS.len() - 1)
                }
                "zoom_page" => ex.zoom_page = v.parse::<f32>().unwrap_or(1.0).clamp(0.5, 2.0),
                "zoom_ui" => ex.zoom_ui = v.parse::<f32>().unwrap_or(1.0).clamp(0.7, 1.6),
                "bouton_accueil" => ex.bouton_accueil = v == "1",
                "pages_sombres" => ex.pages_sombres = v == "1",
                "theme" => ex.theme = Theme::depuis_cle(v),
                "accent" => {
                    let p: Vec<u8> = v.split(',').filter_map(|x| x.trim().parse().ok()).collect();
                    if p.len() == 3 {
                        ex.accent = rgb(p[0], p[1], p[2]);
                    }
                }
                _ => {}
            }
        }
        if let Some(e) = courante.take() {
            ex.extensions.push(e);
        }
        ex
    }

    fn sauver(&mut self) {
        let mut s = String::from("# Nexchro : extensions, outils et theme\n");
        let _ = writeln!(s, "accueil={}", esc(&self.accueil));
        let _ = writeln!(s, "recherche={}", self.recherche);
        let _ = writeln!(s, "zoom_page={}", self.zoom_page);
        let _ = writeln!(s, "zoom_ui={}", self.zoom_ui);
        let _ = writeln!(s, "bouton_accueil={}", self.bouton_accueil as u8);
        let _ = writeln!(s, "pages_sombres={}", self.pages_sombres as u8);
        let _ = writeln!(s, "theme={}", self.theme.cle());
        let [r, g, b, _] = self.accent.to_array();
        let _ = writeln!(s, "accent={r},{g},{b}");
        for e in &self.extensions {
            s.push_str("[ext]\n");
            let _ = writeln!(s, "nom={}", esc(&e.nom));
            let _ = writeln!(s, "actif={}", e.actif as u8);
            let _ = writeln!(s, "type={}", if e.kind == ExtKind::Css { "css" } else { "js" });
            let _ = writeln!(s, "cible={}", esc(&e.cible));
            let _ = writeln!(s, "code={}", esc(&e.code));
        }
        let p = chemin_conf();
        if let Some(d) = p.parent() {
            let _ = std::fs::create_dir_all(d);
        }
        if let Err(e) = std::fs::write(&p, s) {
            self.message = format!("Sauvegarde impossible : {e}");
        }
    }

    // -----------------------------------------------------------------------
    // Thème
    // -----------------------------------------------------------------------

    fn visuals(&self) -> egui::Visuals {
        let (mut v, accent) = match self.theme {
            Theme::Nexchro => (egui::Visuals::dark(), crate::ui::ACCENT_PUBLIC),
            Theme::Clair => (egui::Visuals::light(), rgb(98, 64, 230)),
            Theme::Minuit => {
                let mut v = egui::Visuals::dark();
                v.panel_fill = rgb(14, 18, 32);
                v.window_fill = rgb(18, 24, 42);
                v.extreme_bg_color = rgb(8, 10, 20);
                v.faint_bg_color = rgb(22, 28, 48);
                (v, rgb(52, 120, 246))
            }
            Theme::Hacker => {
                let mut v = egui::Visuals::dark();
                v.panel_fill = rgb(4, 10, 4);
                v.window_fill = rgb(6, 16, 6);
                v.extreme_bg_color = rgb(0, 0, 0);
                v.faint_bg_color = rgb(10, 24, 10);
                v.override_text_color = Some(rgb(90, 255, 130));
                (v, rgb(0, 210, 90))
            }
            Theme::Perso => (egui::Visuals::dark(), self.accent),
        };
        v.selection.stroke.color = accent;
        v.selection.bg_fill = accent.linear_multiply(0.45);
        v.hyperlink_color = if self.theme == Theme::Hacker {
            accent
        } else {
            rgb(52, 120, 246)
        };
        v
    }

    fn appliquer_theme(&mut self, ctx: &egui::Context) {
        ctx.set_visuals(self.visuals());
        ctx.set_zoom_factor(self.zoom_ui);
        self.theme_applique = true;
    }

    // -----------------------------------------------------------------------
    // Historique du shell (reculer / avancer)
    // -----------------------------------------------------------------------

    fn suivre_historique(&mut self, app: &mut BrowserApp) {
        let Some(t) = app.active_tab() else { return };
        let id = t.id.0;
        let url = t.url.to_string();
        if url.is_empty() {
            return;
        }
        let attendue = self.nav_attendue.clone();
        let h = self.historiques.entry(id).or_default();
        if let Some((i, cible, depuis)) = attendue {
            if i == id {
                if url == cible {
                    self.nav_attendue = None;
                    return;
                }
                if depuis.elapsed() < Duration::from_secs(6) {
                    return; // la page demandée n'est pas encore arrivée
                }
                // Redirection : on remplace l'entrée visée par l'URL finale.
                if let Some(slot) = h.urls.get_mut(h.pos) {
                    *slot = url;
                }
                self.nav_attendue = None;
                return;
            }
        }
        if h.urls.get(h.pos).map(|u| *u == url).unwrap_or(false) {
            return;
        }
        if !h.urls.is_empty() {
            h.urls.truncate(h.pos + 1);
        }
        h.urls.push(url);
        h.pos = h.urls.len() - 1;
    }

    fn etat_nav(&self, app: &mut BrowserApp) -> (bool, bool) {
        let Some(t) = app.active_tab() else {
            return (false, false);
        };
        let (moteur_back, moteur_fwd) = (t.can_back, t.can_forward);
        let (shell_back, shell_fwd) = match self.historiques.get(&t.id.0) {
            Some(h) => (h.pos > 0, h.pos + 1 < h.urls.len()),
            None => (false, false),
        };
        (moteur_back || shell_back, moteur_fwd || shell_fwd)
    }

    /// `pas` = -1 (reculer) ou +1 (avancer). Retourne l'URL à charger.
    fn deplacer(&mut self, app: &mut BrowserApp, pas: i32) -> Option<String> {
        let t = app.active_tab()?;
        let id = t.id.0;
        let h = self.historiques.get_mut(&id)?;
        let cible = if pas < 0 {
            h.pos.checked_sub(1)?
        } else {
            let p = h.pos + 1;
            if p >= h.urls.len() {
                return None;
            }
            p
        };
        h.pos = cible;
        let u = h.urls[cible].clone();
        self.nav_attendue = Some((id, u.clone(), Instant::now()));
        Some(u)
    }

    // -----------------------------------------------------------------------
    // Injection des extensions
    // -----------------------------------------------------------------------

    fn scripts_pour(&self, url: &Url) -> Vec<String> {
        let mut v = vec![format!(
            "document.documentElement.style.zoom={};",
            js_str(&format!("{}", self.zoom_page))
        )];
        if self.pages_sombres {
            v.push(js_style("nexchro-sombre", CSS_SOMBRE));
        } else {
            v.push(js_retirer("nexchro-sombre"));
        }
        for (i, e) in self.extensions.iter().enumerate() {
            let id = format!("nexchro-ext-{i}");
            if !e.actif || !correspond(&e.cible, url) {
                if e.kind == ExtKind::Css {
                    v.push(js_retirer(&id));
                }
                continue;
            }
            match e.kind {
                ExtKind::Css => v.push(js_style(&id, &e.code)),
                ExtKind::Js => v.push(format!(
                    "try{{(function(){{\n{}\n}})();}}catch(err){{console.error({}+err);}}",
                    e.code,
                    js_str(&format!("[extension {}] ", e.nom))
                )),
            }
        }
        v
    }

    fn injecter(&mut self, app: &mut BrowserApp) {
        let Some(t) = app.active_tab() else { return };
        if t.loading || t.kind == EngineKind::Mock || !page_web(&t.url) {
            return;
        }
        let cle = (t.id.0, t.url.to_string());
        if self.derniere_injection.as_ref() == Some(&cle) {
            return;
        }
        let (id, kind, url) = (t.id, t.kind, t.url.clone());
        self.derniere_injection = Some(cle);
        for js in self.scripts_pour(&url) {
            executer(app, kind, id, &js);
        }
    }

    // -----------------------------------------------------------------------
    // Formulaire
    // -----------------------------------------------------------------------

    fn vider_formulaire(&mut self) {
        self.f_nom.clear();
        self.f_kind = ExtKind::Js;
        self.f_cible = "*".into();
        self.f_code.clear();
        self.f_edit = None;
    }

    fn enregistrer_formulaire(&mut self) -> bool {
        let nom = self.f_nom.trim().to_string();
        if nom.is_empty() || self.f_code.trim().is_empty() {
            self.message = "Donne un nom et du code a l'extension.".into();
            return false;
        }
        let cible = if self.f_cible.trim().is_empty() {
            "*".to_string()
        } else {
            self.f_cible.trim().to_string()
        };
        let e = Extension {
            nom: nom.clone(),
            actif: true,
            kind: self.f_kind,
            cible,
            code: self.f_code.clone(),
        };
        match self.f_edit.filter(|i| *i < self.extensions.len()) {
            Some(i) => {
                self.extensions[i] = e;
                self.message = format!("Extension \"{nom}\" mise a jour.");
            }
            None => {
                self.extensions.push(e);
                self.message = format!("Extension \"{nom}\" ajoutee et activee.");
            }
        }
        self.vider_formulaire();
        true
    }

    fn importer_fichier(&mut self) -> bool {
        let brut = self.f_fichier.trim();
        let chemin = match brut.strip_prefix("~/") {
            Some(reste) => std::env::var("HOME").map(|h| format!("{h}/{reste}")).unwrap_or(brut.into()),
            None => brut.to_string(),
        };
        if chemin.is_empty() {
            self.message = "Indique le chemin du fichier a importer.".into();
            return false;
        }
        let code = match std::fs::read_to_string(&chemin) {
            Ok(c) => c,
            Err(e) => {
                self.message = format!("Lecture impossible ({chemin}) : {e}");
                return false;
            }
        };
        let kind = if chemin.to_lowercase().ends_with(".css") {
            ExtKind::Css
        } else {
            ExtKind::Js
        };
        let mut nom = String::new();
        let mut cibles: Vec<String> = Vec::new();
        for ligne in code.lines() {
            let mut mots = ligne.split_whitespace();
            if mots.next() != Some("//") {
                continue;
            }
            match mots.next() {
                Some("@name") if nom.is_empty() => nom = mots.collect::<Vec<_>>().join(" "),
                Some("@match") | Some("@include") => {
                    let m = mots.collect::<Vec<_>>().join(" ");
                    cibles.push(if m == "<all_urls>" { "*".into() } else { m });
                }
                _ => {}
            }
        }
        if nom.is_empty() {
            nom = std::path::Path::new(&chemin)
                .file_stem()
                .map(|s| s.to_string_lossy().into_owned())
                .unwrap_or_else(|| "Extension importee".into());
        }
        let cible = if cibles.is_empty() { "*".to_string() } else { cibles.join(", ") };
        self.message = format!("\"{nom}\" importee ({}, sites : {cible}).", kind.label());
        self.extensions.push(Extension {
            nom,
            actif: true,
            kind,
            cible,
            code,
        });
        self.f_fichier.clear();
        true
    }
}

// ---------------------------------------------------------------------------
// Utilitaires
// ---------------------------------------------------------------------------

fn executer(app: &mut BrowserApp, kind: EngineKind, id: TabId, js: &str) {
    if let Some(engine) = app.engines.get_mut(kind) {
        let _ = engine.eval_js(id, js);
    }
}

fn page_web(u: &Url) -> bool {
    matches!(u.scheme(), "http" | "https" | "file")
}

fn ressemble_url(t: &str) -> bool {
    t.contains("://")
        || t.starts_with("about:")
        || t.starts_with("file:")
        || t.starts_with("localhost")
        || (!t.contains(' ') && t.contains('.'))
}

/// Joker `*` simple (style @match des userscripts).
fn glob(motif: &str, texte: &str) -> bool {
    let p: Vec<char> = motif.chars().collect();
    let t: Vec<char> = texte.chars().collect();
    let (mut i, mut j) = (0usize, 0usize);
    let mut etoile: Option<usize> = None;
    let mut marque = 0usize;
    while j < t.len() {
        if i < p.len() && p[i] == t[j] {
            i += 1;
            j += 1;
        } else if i < p.len() && p[i] == '*' {
            etoile = Some(i);
            marque = j;
            i += 1;
        } else if let Some(s) = etoile {
            i = s + 1;
            marque += 1;
            j = marque;
        } else {
            return false;
        }
    }
    while i < p.len() && p[i] == '*' {
        i += 1;
    }
    i == p.len()
}

fn correspond(cible: &str, url: &Url) -> bool {
    let cible = cible.trim();
    if cible.is_empty() || cible == "*" {
        return true;
    }
    let s = url.as_str();
    let hote = url.host_str().unwrap_or("");
    cible
        .split(',')
        .map(str::trim)
        .filter(|m| !m.is_empty())
        .any(|m| {
            if m.contains('*') {
                glob(m, s)
            } else {
                hote == m || hote.ends_with(&format!(".{m}")) || s.starts_with(m)
            }
        })
}

fn js_str(s: &str) -> String {
    let mut o = String::with_capacity(s.len() + 2);
    o.push('"');
    for c in s.chars() {
        match c {
            '"' => o.push_str("\\\""),
            '\\' => o.push_str("\\\\"),
            '\n' => o.push_str("\\n"),
            '\r' => o.push_str("\\r"),
            '\t' => o.push_str("\\t"),
            '<' => o.push_str("\\u003c"),
            '\u{2028}' => o.push_str("\\u2028"),
            '\u{2029}' => o.push_str("\\u2029"),
            c if (c as u32) < 0x20 => {
                let _ = write!(o, "\\u{:04x}", c as u32);
            }
            c => o.push(c),
        }
    }
    o.push('"');
    o
}

fn js_style(id: &str, css: &str) -> String {
    format!(
        "(function(){{var s=document.getElementById({id});if(!s){{s=document.createElement('style');\
         s.id={id};(document.head||document.documentElement).appendChild(s);}}s.textContent={css};}})();",
        id = js_str(id),
        css = js_str(css)
    )
}

fn js_retirer(id: &str) -> String {
    format!(
        "(function(){{var s=document.getElementById({});if(s)s.remove();}})();",
        js_str(id)
    )
}

// ---------------------------------------------------------------------------
// API appelée par ui.rs
// ---------------------------------------------------------------------------

/// À chaque frame : thème au premier passage, historique, injections.
pub fn frame(app: &mut BrowserApp, ui: &mut egui::Ui) {
    let ctx = ui.ctx().clone();
    with(|ex| {
        if !ex.theme_applique {
            ex.appliquer_theme(&ctx);
        }
        ex.suivre_historique(app);
        ex.injecter(app);
    });
}

pub fn etat_navigation(app: &mut BrowserApp) -> (bool, bool) {
    with(|ex| ex.etat_nav(app))
}

pub fn reculer(app: &mut BrowserApp) {
    naviguer_historique(app, -1);
}

pub fn avancer(app: &mut BrowserApp) {
    naviguer_historique(app, 1);
}

fn naviguer_historique(app: &mut BrowserApp, pas: i32) {
    match with(|ex| ex.deplacer(app, pas)) {
        Some(u) => match Url::parse(&u) {
            Ok(url) => app.navigate_active(url),
            Err(_) => app.navigate_active_text(&u),
        },
        // Rien dans l'historique du shell : on laisse le moteur essayer.
        None if pas < 0 => app.go_back(),
        None => app.go_forward(),
    }
}

/// Barre d'adresse : recherche avec le moteur choisi dans Outils.
pub fn naviguer_texte(app: &mut BrowserApp, texte: &str) {
    let base = with(|ex| MOTEURS[ex.recherche.min(MOTEURS.len() - 1)].1);
    let t = texte.trim();
    if base.is_empty() || ressemble_url(t) {
        app.navigate_active_text(texte);
        return;
    }
    let q: String = url::form_urlencoded::byte_serialize(t.as_bytes()).collect();
    match Url::parse(&format!("{base}{q}")) {
        Ok(u) => app.navigate_active(u),
        Err(_) => app.navigate_active_text(texte),
    }
}

pub fn aller_accueil(app: &mut BrowserApp) {
    let accueil = with(|ex| ex.accueil.clone());
    match Url::parse(accueil.trim()) {
        Ok(u) => app.navigate_active(u),
        Err(_) => naviguer_texte(app, &accueil),
    }
}

pub fn bouton_accueil(app: &mut BrowserApp, ui: &mut egui::Ui) {
    let (montrer, accueil) = with(|ex| (ex.bouton_accueil, ex.accueil.clone()));
    if montrer
        && ui
            .button("Accueil")
            .on_hover_text(format!("Page d'accueil : {accueil} (Alt+Origine)"))
            .clicked()
    {
        aller_accueil(app);
    }
}

pub fn boutons_barre(ui: &mut egui::Ui) {
    with(|ex| {
        for (o, label, aide) in ONGLETS {
            let on = ex.panneau == Some(o);
            let couleur = if on {
                ui.visuals().selection.stroke.color
            } else {
                ui.visuals().text_color()
            };
            if ui
                .add(egui::Button::new(egui::RichText::new(label).color(couleur)))
                .on_hover_text(aide)
                .clicked()
            {
                ex.panneau = if on { None } else { Some(o) };
            }
        }
    });
}

pub fn panneau_ouvert() -> bool {
    with(|ex| ex.panneau.is_some())
}

/// Applique tout de suite les extensions sur l'onglet actif.
pub fn appliquer_maintenant(app: &mut BrowserApp) {
    let lot = with(|ex| {
        let t = app.active_tab()?;
        if t.kind == EngineKind::Mock {
            ex.message = "Le moteur Mock ne lit pas les extensions : passe l'onglet sur WebKit.".into();
            return None;
        }
        if !page_web(&t.url) {
            ex.message = "Les extensions s'appliquent aux pages web (http, https, file).".into();
            return None;
        }
        let (id, kind, url) = (t.id, t.kind, t.url.clone());
        ex.derniere_injection = Some((id.0, url.to_string()));
        ex.message = "Applique sur l'onglet actif.".into();
        Some((id, kind, ex.scripts_pour(&url)))
    });
    if let Some((id, kind, scripts)) = lot {
        for js in scripts {
            executer(app, kind, id, &js);
        }
    }
}

fn executer_sur_actif(app: &mut BrowserApp, scripts: &[String]) {
    let Some(t) = app.active_tab() else { return };
    if t.kind == EngineKind::Mock || !page_web(&t.url) {
        return;
    }
    let (id, kind) = (t.id, t.kind);
    for js in scripts {
        executer(app, kind, id, js);
    }
}

/// Panneau latéral Extensions / Outils / Thème.
pub fn panneau(app: &mut BrowserApp, ui: &mut egui::Ui) {
    let ctx = ui.ctx().clone();
    let mut appliquer = false;
    let mut scripts: Vec<String> = Vec::new();
    with(|ex| {
        ui.horizontal(|ui| {
            for (o, label, _) in ONGLETS {
                if ui.selectable_label(ex.panneau == Some(o), label).clicked() {
                    ex.panneau = Some(o);
                }
            }
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if ui.small_button("x").on_hover_text("Fermer").clicked() {
                    ex.panneau = None;
                }
            });
        });
        ui.separator();
        if !ex.message.is_empty() {
            let c = ui.visuals().selection.stroke.color;
            ui.add(egui::Label::new(egui::RichText::new(&ex.message).color(c)).wrap());
            ui.add_space(4.0);
        }
        egui::ScrollArea::vertical()
            .id_salt("extras-scroll")
            .auto_shrink([false, false])
            .show(ui, |ui| match ex.panneau {
                Some(Onglet::Extensions) => appliquer = vue_extensions(ex, ui),
                Some(Onglet::Outils) => scripts = vue_outils(ex, app, ui, &ctx),
                Some(Onglet::Theme) => vue_theme(ex, ui, &ctx),
                None => {}
            });
    });
    if appliquer {
        appliquer_maintenant(app);
    }
    if !scripts.is_empty() {
        executer_sur_actif(app, &scripts);
    }
}

fn vue_extensions(ex: &mut Extras, ui: &mut egui::Ui) -> bool {
    let mut appliquer = false;
    let mut change = false;
    let mut suppr = None;
    let mut modif = None;
    ui.heading("Extensions");
    ui.add(
        egui::Label::new(weak(
            "Scripts JS et styles CSS injectes dans les pages WebKit, comme Greasemonkey \
             ou Stylus. Les extensions Chrome (.crx) ne sont pas compatibles.",
        ))
        .wrap(),
    );
    ui.add_space(6.0);
    if ex.extensions.is_empty() {
        ui.label(weak("Aucune extension pour l'instant."));
    }
    for (i, e) in ex.extensions.iter_mut().enumerate() {
        ui.horizontal(|ui| {
            if ui.checkbox(&mut e.actif, "").on_hover_text("Activer / couper").changed() {
                change = true;
            }
            ui.label(egui::RichText::new(&e.nom).strong());
            ui.label(weak(format!("[{}] {}", e.kind.label(), e.cible)));
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if ui.small_button("Suppr").clicked() {
                    suppr = Some(i);
                }
                if ui.small_button("Modifier").clicked() {
                    modif = Some(i);
                }
            });
        });
    }
    if let Some(i) = suppr {
        let e = ex.extensions.remove(i);
        ex.message = format!("Extension \"{}\" supprimee (recharge la page pour l'enlever).", e.nom);
        ex.f_edit = None;
        change = true;
    }
    if let Some(i) = modif {
        if let Some(e) = ex.extensions.get(i) {
            ex.f_nom = e.nom.clone();
            ex.f_kind = e.kind;
            ex.f_cible = e.cible.clone();
            ex.f_code = e.code.clone();
            ex.f_edit = Some(i);
        }
    }

    ui.separator();
    ui.strong(if ex.f_edit.is_some() {
        "Modifier l'extension"
    } else {
        "Nouvelle extension"
    });
    ui.add(
        egui::TextEdit::singleline(&mut ex.f_nom)
            .hint_text("Nom, ex. Mode lecture")
            .desired_width(f32::INFINITY)
            .id_salt("ext-nom"),
    );
    ui.horizontal(|ui| {
        ui.label("Type :");
        ui.selectable_value(&mut ex.f_kind, ExtKind::Js, "Script JS");
        ui.selectable_value(&mut ex.f_kind, ExtKind::Css, "Style CSS");
    });
    ui.add(
        egui::TextEdit::singleline(&mut ex.f_cible)
            .hint_text("Sites : * = tous, github.com, *://*.wikipedia.org/*")
            .desired_width(f32::INFINITY)
            .id_salt("ext-cible"),
    );
    ui.add(
        egui::TextEdit::multiline(&mut ex.f_code)
            .code_editor()
            .desired_rows(8)
            .desired_width(f32::INFINITY)
            .hint_text("document.body.style.background = '#111';")
            .id_salt("ext-code"),
    );
    let mut enregistrer = false;
    let mut annuler = false;
    ui.horizontal(|ui| {
        if ui.button("Enregistrer").clicked() {
            enregistrer = true;
        }
        if ex.f_edit.is_some() && ui.button("Annuler").clicked() {
            annuler = true;
        }
    });
    if enregistrer && ex.enregistrer_formulaire() {
        change = true;
    }
    if annuler {
        ex.vider_formulaire();
    }

    ui.separator();
    ui.strong("Importer un fichier (.user.js, .js ou .css)");
    let mut importer = false;
    ui.horizontal(|ui| {
        ui.add(
            egui::TextEdit::singleline(&mut ex.f_fichier)
                .hint_text("~/mon-script.user.js")
                .desired_width((ui.available_width() - 80.0).max(120.0))
                .id_salt("ext-fichier"),
        );
        if ui.button("Importer").clicked() {
            importer = true;
        }
    });
    if importer && ex.importer_fichier() {
        change = true;
    }

    ui.separator();
    if ui
        .button("Appliquer maintenant sur l'onglet")
        .on_hover_text("Les extensions s'appliquent aussi seules a chaque page chargee")
        .clicked()
    {
        appliquer = true;
    }
    if change {
        ex.sauver();
        ex.derniere_injection = None; // réinjecte sur la page actuelle
    }
    appliquer
}

fn vue_outils(
    ex: &mut Extras,
    app: &mut BrowserApp,
    ui: &mut egui::Ui,
    ctx: &egui::Context,
) -> Vec<String> {
    let mut change = false;
    let mut scripts = Vec::new();
    ui.heading("Outils");

    ui.strong("Page d'accueil");
    ui.horizontal(|ui| {
        if ui
            .add(
                egui::TextEdit::singleline(&mut ex.accueil)
                    .desired_width((ui.available_width() - 120.0).max(120.0))
                    .id_salt("outil-accueil"),
            )
            .changed()
        {
            change = true;
        }
        if ui.button("Page actuelle").clicked() {
            if let Some(t) = app.active_tab() {
                ex.accueil = t.url.to_string();
                change = true;
            }
        }
    });
    if ui
        .checkbox(&mut ex.bouton_accueil, "Bouton Accueil dans la barre")
        .changed()
    {
        change = true;
    }

    ui.separator();
    ui.strong("Moteur de recherche de la barre d'adresse");
    egui::ComboBox::from_id_salt("outil-recherche")
        .selected_text(MOTEURS[ex.recherche.min(MOTEURS.len() - 1)].0)
        .width(220.0)
        .show_ui(ui, |ui| {
            for (i, (nom, _)) in MOTEURS.iter().enumerate() {
                if ui.selectable_value(&mut ex.recherche, i, *nom).clicked() {
                    change = true;
                }
            }
        });

    ui.separator();
    ui.strong("Zoom des pages");
    ui.horizontal(|ui| {
        let r = ui.add(egui::Slider::new(&mut ex.zoom_page, 0.5..=2.0).step_by(0.05));
        let mut zoom = r.changed();
        if ui.button("100 %").clicked() {
            ex.zoom_page = 1.0;
            zoom = true;
        }
        if zoom {
            change = true;
            scripts.push(format!(
                "document.documentElement.style.zoom={};",
                js_str(&format!("{}", ex.zoom_page))
            ));
        }
    });

    if ui
        .checkbox(&mut ex.pages_sombres, "Pages sombres (assombrit les sites clairs)")
        .changed()
    {
        change = true;
        scripts.push(if ex.pages_sombres {
            js_style("nexchro-sombre", CSS_SOMBRE)
        } else {
            js_retirer("nexchro-sombre")
        });
    }

    ui.separator();
    ui.strong("Taille de l'interface Nexchro");
    ui.horizontal(|ui| {
        let r = ui.add(egui::Slider::new(&mut ex.zoom_ui, 0.7..=1.6).step_by(0.05));
        let mut appliquer = r.drag_stopped() || (r.changed() && !r.dragged());
        if ui.button("100 %").clicked() {
            ex.zoom_ui = 1.0;
            appliquer = true;
        }
        if appliquer {
            ctx.set_zoom_factor(ex.zoom_ui);
            change = true;
        }
    });

    ui.separator();
    ui.strong("Raccourcis");
    ui.label(weak(
        "Alt+Gauche / Alt+Droite : reculer / avancer. Alt+Origine : accueil. \
         Boutons lateraux de la souris : reculer / avancer (sur la barre Nexchro).",
    ));

    if change {
        ex.sauver();
    }
    scripts
}

fn vue_theme(ex: &mut Extras, ui: &mut egui::Ui, ctx: &egui::Context) {
    let mut change = false;
    ui.heading("Theme");
    for t in Theme::TOUS {
        ui.horizontal(|ui| {
            if ui.radio_value(&mut ex.theme, t, t.label()).clicked() {
                change = true;
            }
            ui.label(weak(t.description()));
        });
    }
    if ex.theme == Theme::Perso {
        ui.horizontal(|ui| {
            ui.label("Couleur d'accent :");
            if ui.color_edit_button_srgba(&mut ex.accent).changed() {
                change = true;
            }
        });
    }
    ui.add_space(6.0);
    ui.add(
        egui::Label::new(weak(
            "Le theme change les couleurs de Nexchro. Pour assombrir les sites eux-memes, \
             active \"Pages sombres\" dans Outils.",
        ))
        .wrap(),
    );
    if change {
        ex.appliquer_theme(ctx);
        ex.sauver();
    }
}
EOF_RS

python3 - "$PWD" <<'EOF_PY'
import re, sys, pathlib
racine = pathlib.Path(sys.argv[1])
ui = racine / "crates/shell/src/ui.rs"
mn = racine / "crates/shell/src/main.rs"
s = ui.read_text(encoding="utf-8")
m = mn.read_text(encoding="utf-8")
if "crate::extras::" in s:
    print("[INFO] ui.rs contient déjà les ajouts : seul extras.rs est mis à jour")
    sys.exit(3)

def flex(snip):
    return r"\s*".join(re.escape(t) for t in snip.split())

def rep(txt, snip, nouveau, nom):
    trouve = list(re.finditer(flex(snip), txt))
    if len(trouve) != 1:
        print(f"[ERREUR] repère « {nom} » trouvé {len(trouve)} fois (attendu 1) : rien n'a été modifié")
        sys.exit(2)
    a, b = trouve[0].span()
    return txt[:a] + nouveau + txt[b:]

s = rep(s, 'shortcuts(app, ui); egui::Panel::top("tabbar")',
        'shortcuts(app, ui);\n    crate::extras::frame(app, ui);\n    egui::Panel::top("tabbar")', "draw/frame")
s = rep(s, 'egui::Panel::bottom("statusbar").show(ui, |ui| statusbar(app, ui));',
        'if crate::extras::panneau_ouvert() {\n'
        '        egui::Panel::right("extras")\n'
        '            .default_size(360.0)\n'
        '            .resizable(true)\n'
        '            .show(ui, |ui| crate::extras::panneau(app, ui));\n'
        '    }\n'
        '    egui::Panel::bottom("statusbar").show(ui, |ui| statusbar(app, ui));', "draw/panneau")
s = rep(s, '''let can_back = app.active_tab().map(|t| t.can_back).unwrap_or(false);
        let can_fwd = app.active_tab().map(|t| t.can_forward).unwrap_or(false);
        if ui
            .add_enabled(can_back, egui::Button::new("<"))
            .on_hover_text("Précédent (Alt+Gauche)")
            .clicked()
        {
            app.go_back();
        }
        if ui
            .add_enabled(can_fwd, egui::Button::new(">"))
            .on_hover_text("Suivant (Alt+Droite)")
            .clicked()
        {
            app.go_forward();
        }''', '''let (can_back, can_fwd) = crate::extras::etat_navigation(app);
        if ui
            .add_enabled(can_back, egui::Button::new("<"))
            .on_hover_text("Précédent (Alt+Gauche)")
            .clicked()
        {
            crate::extras::reculer(app);
        }
        if ui
            .add_enabled(can_fwd, egui::Button::new(">"))
            .on_hover_text("Suivant (Alt+Droite)")
            .clicked()
        {
            crate::extras::avancer(app);
        }''', "boutons < >")
s = rep(s, 'if ui.button("R").on_hover_text("Recharger (F5)").clicked() { app.reload(); }',
        'if ui.button("R").on_hover_text("Recharger (F5)").clicked() {\n            app.reload();\n        }\n        crate::extras::bouton_accueil(app, ui);', "bouton R")
s = rep(s, '.desired_width(ui.available_width() - 420.0)',
        '.desired_width((ui.available_width() - 640.0).max(200.0))', "largeur adresse")
s = rep(s, 'app.address_dirty = false; app.navigate_active_text(&text);',
        'app.address_dirty = false;\n            crate::extras::naviguer_texte(app, &text);', "barre d'adresse")
s = rep(s, 'if ui .small_button("Ctrl+K")',
        'crate::extras::boutons_barre(ui);\n        if ui\n            .small_button("Ctrl+K")', "boutons Extensions/Outils/Theme")
s = rep(s, 'if alt_left { app.go_back(); } if alt_right { app.go_forward(); }',
        '''if alt_left {
        crate::extras::reculer(app);
    }
    if alt_right {
        crate::extras::avancer(app);
    }
    if ui.input(|i| i.pointer.button_pressed(egui::PointerButton::Extra1)) {
        crate::extras::reculer(app);
    }
    if ui.input(|i| i.pointer.button_pressed(egui::PointerButton::Extra2)) {
        crate::extras::avancer(app);
    }
    if ui.input(|i| i.modifiers.alt && i.key_pressed(egui::Key::Home)) {
        crate::extras::aller_accueil(app);
    }''', "raccourcis")

if len(re.findall(r"^mod app;$", m, flags=re.M)) != 1:
    print("[ERREUR] « mod app; » introuvable dans main.rs : rien n'a été modifié")
    sys.exit(2)
if not re.search(r"^mod extras;$", m, flags=re.M):
    m = re.sub(r"^mod app;$", "mod app;\nmod extras;", m, count=1, flags=re.M)

ui.write_text(s, encoding="utf-8")
mn.write_text(m, encoding="utf-8")
print("[OK] ui.rs et main.rs modifiés (8 points + mod extras)")
EOF_PY
r=$?
if [ "$r" -ne 0 ] && [ "$r" -ne 3 ]; then restaurer; exit 1; fi

echo "== Compilation (1 à 5 min la première fois)..."
if cargo build --bin nexchro > /tmp/nexchro-build.log 2>&1; then
  echo "== COMPILATION OK"
else
  echo "[ERREUR] La compilation a échoué :"
  grep -E -A14 '^error' /tmp/nexchro-build.log | head -80
  restaurer
  echo "Envoie ces lignes d'erreur (journal complet : /tmp/nexchro-build.log)."
  exit 1
fi

pkill -f 'target/debug/nexchro' 2>/dev/null; sleep 1
nohup ./target/debug/nexchro about:nexchro > /tmp/nexchro.log 2>&1 &
echo "== Nexchro relancé (journal : /tmp/nexchro.log)"
echo "   Nouveaux boutons : Accueil, Extensions, Outils, Theme. < et > réparés."
echo "   Pour revenir en arrière : cp $B/ui.rs $B/main.rs $P/crates/shell/src/ && rm -f $P/crates/shell/src/extras.rs && cd $P && cargo build --bin nexchro"
