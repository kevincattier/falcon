#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use std::sync::Mutex;

use tauri::{
    webview::{NewWindowResponse, WebviewBuilder},
    window::{Effect, EffectsBuilder, WindowBuilder},
    AppHandle, Emitter, LogicalPosition, LogicalSize, Manager, State, Url, Webview, WebviewUrl,
    Window, WindowEvent,
};
use tauri_plugin_updater::{Update, UpdaterExt};

/// Hauteur de l'interface : barre de titre (32) + barre d'adresse (44).
/// Doit rester égale à la hauteur totale définie dans `ui/style.css`.
const CHROME_HEIGHT: f64 = 76.0;
const HOME: &str = "https://fr.wikipedia.org/";
const SEARCH: &str = "https://www.google.com/search";

/// Transforme la saisie en URL : adresse http(s) telle quelle, domaine → https://, sinon recherche.
fn resolve(input: &str) -> Url {
    let input = input.trim();
    if let Ok(url) = Url::parse(input) {
        if matches!(url.scheme(), "http" | "https") {
            return url;
        }
    }
    let local = input.starts_with("localhost") || input.starts_with("127.0.0.1");
    if !input.contains(char::is_whitespace) && (local || input.contains('.')) {
        let scheme = if local { "http" } else { "https" };
        if let Ok(url) = Url::parse(&format!("{scheme}://{input}")) {
            return url;
        }
    }
    Url::parse_with_params(SEARCH, [("q", input)]).expect("URL de recherche valide")
}

fn content(app: &AppHandle) -> Result<Webview, String> {
    app.get_webview("content").ok_or_else(|| "page indisponible".to_string())
}

#[tauri::command]
fn navigate(app: AppHandle, input: String) -> Result<(), String> {
    let page = content(&app)?;
    page.navigate(resolve(&input)).map_err(|e| e.to_string())?;
    page.set_focus().map_err(|e| e.to_string())
}

#[tauri::command]
fn go_back(app: AppHandle) -> Result<(), String> {
    content(&app)?.eval("history.back()").map_err(|e| e.to_string())
}

#[tauri::command]
fn go_forward(app: AppHandle) -> Result<(), String> {
    content(&app)?.eval("history.forward()").map_err(|e| e.to_string())
}

#[tauri::command]
fn reload(app: AppHandle) -> Result<(), String> {
    content(&app)?.reload().map_err(|e| e.to_string())
}

/// Mise à jour téléchargée et vérifiée, en attente d'installation.
#[derive(Default)]
struct PendingUpdate(Mutex<Option<(Update, Vec<u8>)>>);

/// Cherche une nouvelle version (adresse dans `tauri.conf.json`) et la télécharge.
/// Renvoie son numéro quand elle est prête à être installée, `None` si Falcon est à jour.
#[tauri::command]
async fn check_update(
    app: AppHandle,
    pending: State<'_, PendingUpdate>,
) -> Result<Option<String>, String> {
    let ready = pending.0.lock().unwrap().as_ref().map(|(update, _)| update.version.clone());
    if ready.is_some() {
        return Ok(ready);
    }
    let updater = app.updater().map_err(|e| e.to_string())?;
    let Some(update) = updater.check().await.map_err(|e| e.to_string())? else {
        return Ok(None);
    };
    // Le téléchargement est refusé si sa signature ne correspond pas à notre clé publique.
    let bytes = update.download(|_, _| {}, || {}).await.map_err(|e| e.to_string())?;
    let version = update.version.clone();
    *pending.0.lock().unwrap() = Some((update, bytes));
    Ok(Some(version))
}

/// Lance l'installeur de la mise à jour téléchargée : il ferme Falcon puis le relance.
#[tauri::command]
fn install_update(pending: State<'_, PendingUpdate>) -> Result<(), String> {
    let Some((update, bytes)) = pending.0.lock().unwrap().take() else {
        return Err("aucune mise à jour prête".to_string());
    };
    update.install(bytes).map_err(|e| e.to_string())
}

/// Cale les deux webviews sur la taille de la fenêtre : l'interface en haut, la page en dessous.
fn layout(window: &Window) {
    let (Ok(size), Ok(scale)) = (window.inner_size(), window.scale_factor()) else {
        return;
    };
    let size = size.to_logical::<f64>(scale);
    if size.width < 1.0 {
        return; // fenêtre réduite
    }
    if let Some(ui) = window.get_webview("ui") {
        let _ = ui.set_size(LogicalSize::new(size.width, CHROME_HEIGHT));
    }
    if let Some(page) = window.get_webview("content") {
        let height = (size.height - CHROME_HEIGHT).max(0.0);
        let _ = page.set_size(LogicalSize::new(size.width, height));
    }
    let _ = window.emit_to("ui", "maximized", window.is_maximized().unwrap_or(false));
}

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_updater::Builder::new().build())
        .manage(PendingUpdate::default())
        .invoke_handler(tauri::generate_handler![
            navigate,
            go_back,
            go_forward,
            reload,
            check_update,
            install_update
        ])
        .on_window_event(|window, event| {
            if let WindowEvent::Resized(_) | WindowEvent::ScaleFactorChanged { .. } = event {
                layout(window);
            }
        })
        .setup(|app| {
            // Fenêtre sans décorations natives, transparente, avec le matériau Mica de Windows 11.
            let window = WindowBuilder::new(app, "main")
                .title("Falcon")
                .inner_size(1200.0, 800.0)
                .min_inner_size(480.0, 320.0)
                .decorations(false)
                .transparent(true)
                .effects(EffectsBuilder::new().effect(Effect::Mica).build())
                .build()?;

            // Interface locale (ui/), transparente pour laisser voir le Mica.
            let ui = WebviewBuilder::new("ui", WebviewUrl::App("index.html".into())).transparent(true);

            // La page web : informe l'interface de son URL et de son titre,
            // et ouvre les liens « nouvelle fenêtre » dans cette même page.
            let handle = app.handle().clone();
            let page = WebviewBuilder::new("content", WebviewUrl::External(HOME.parse()?))
                .on_page_load(|webview, payload| {
                    let _ = webview.emit_to("ui", "url-changed", payload.url().as_str());
                })
                .on_document_title_changed(|webview, title| {
                    let _ = webview.window().set_title(&title);
                    let _ = webview.emit_to("ui", "title-changed", title);
                })
                .on_new_window(move |url, _| {
                    if let Some(page) = handle.get_webview("content") {
                        let _ = page.navigate(url);
                    }
                    NewWindowResponse::Deny
                });

            let size = window.inner_size()?.to_logical::<f64>(window.scale_factor()?);
            window.add_child(
                ui,
                LogicalPosition::new(0.0, 0.0),
                LogicalSize::new(size.width, CHROME_HEIGHT),
            )?;
            window.add_child(
                page,
                LogicalPosition::new(0.0, CHROME_HEIGHT),
                LogicalSize::new(size.width, size.height - CHROME_HEIGHT),
            )?;
            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("erreur au lancement de l'application");
}
