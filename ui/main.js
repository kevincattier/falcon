const { invoke } = window.__TAURI__.core;
const { listen } = window.__TAURI__.event;
const win = window.__TAURI__.window.getCurrentWindow();

const $ = (id) => document.getElementById(id);
const address = $("address");

// Boutons de fenêtre
$("minimize").onclick = () => win.minimize();
$("maximize").onclick = () => win.toggleMaximize();
$("close").onclick = () => win.close();

// Navigation
$("back").onclick = () => invoke("go_back");
$("forward").onclick = () => invoke("go_forward");
$("reload").onclick = () => invoke("reload");

$("toolbar").onsubmit = (event) => {
  event.preventDefault();
  if (!address.value.trim()) return;
  address.blur();
  invoke("navigate", { input: address.value });
};

address.onfocus = () => address.select();

// Pas de menu contextuel WebView2 sur l'interface, sauf dans le champ d'adresse.
document.oncontextmenu = (event) => {
  if (event.target !== address) event.preventDefault();
};

// Mises à jour : vérification au démarrage puis toutes les 6 heures.
// Le bouton n'apparaît qu'une fois la nouvelle version téléchargée.
const update = $("update");
const checkUpdate = () =>
  invoke("check_update")
    .then((version) => {
      if (!version) return;
      update.title = `Installer Falcon ${version} et redémarrer`;
      update.hidden = false;
    })
    .catch(() => {}); // hors ligne ou serveur injoignable : on réessaiera
update.onclick = () => invoke("install_update");
checkUpdate();
setInterval(checkUpdate, 6 * 60 * 60 * 1000);

// Événements émis par le backend Rust
listen("url-changed", ({ payload }) => {
  if (document.activeElement !== address) address.value = payload;
});

listen("title-changed", ({ payload }) => {
  $("title").textContent = payload || "Falcon";
});

listen("maximized", ({ payload }) => {
  const button = $("maximize");
  button.textContent = payload ? "" : "";
  button.setAttribute("aria-label", payload ? "Restaurer" : "Agrandir");
});
