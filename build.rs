fn main() {
    // Déclarer les commandes de l'app les soumet aux permissions de `capabilities/` :
    // seule la webview d'interface peut les appeler, jamais la page web affichée.
    let manifest = tauri_build::AppManifest::new().commands(&[
        "navigate",
        "go_back",
        "go_forward",
        "reload",
        "check_update",
        "install_update",
    ]);
    tauri_build::try_build(tauri_build::Attributes::new().app_manifest(manifest))
        .expect("échec de tauri-build");
}
