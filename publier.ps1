# Publie une nouvelle version de Falcon sur GitHub. Les Falcon déjà installés la
# détectent seuls (au démarrage, puis toutes les 6 heures) et proposent de l'installer.
#
#   powershell -ExecutionPolicy Bypass -File .\publier.ps1 0.1.1
#   powershell -ExecutionPolicy Bypass -File .\publier.ps1 0.1.2 "Correctif de sécurité Tauri"
#
# Étapes : numéro de version, dépendances à jour, installeurs signés (x64 et arm64),
# commit + push, puis publication des installeurs et de latest.json (le fichier que
# Falcon consulte).
param(
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version,
    [string]$Notes = "Mise à jour de sécurité et de stabilité."
)
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

$repo = "kevincattier/falcon"
$tag = "v$Version"
$key = "$HOME\.tauri\falcon.key" # clé privée de signature : ne jamais la publier ni la perdre
$utf8 = New-Object System.Text.UTF8Encoding $false

function Check([string]$step) { if ($LASTEXITCODE) { throw "Échec : $step" } }

if (-not (Test-Path $key)) { throw "Clé de signature introuvable : $key" }
$published = gh release list --repo $repo --limit 1000 --json tagName --jq ".[].tagName"
Check "gh release list"
if ($published -contains $tag) { throw "La version $tag est déjà publiée." }

# 1. Numéro de version (Cargo.toml fait foi) et dépendances à jour : c'est ici
#    qu'arrivent les correctifs de sécurité de Tauri et de ses bibliothèques.
$toml = [IO.File]::ReadAllText("$PSScriptRoot\Cargo.toml")
$toml = [regex]::Replace($toml, '(?m)^version = ".*?"', "version = `"$Version`"")
[IO.File]::WriteAllText("$PSScriptRoot\Cargo.toml", $toml, $utf8)
cargo update; Check "cargo update"

# 2. Installeurs signés avec la clé privée : un pour les processeurs Intel/AMD (x64),
#    un pour les processeurs ARM (arm64, par exemple Snapdragon). Chaque Falcon
#    installé reçoit ensuite les mises à jour de son propre type de processeur.
$env:TAURI_SIGNING_PRIVATE_KEY = $key
$env:CI = "true" # aucune question interactive pendant le build
$target = (cargo metadata --format-version 1 --no-deps | ConvertFrom-Json).target_directory
$builds = @(
    @{ rust = "x86_64-pc-windows-msvc";  arch = "x64";   updater = "windows-x86_64" }
    @{ rust = "aarch64-pc-windows-msvc"; arch = "arm64"; updater = "windows-aarch64" }
)
$assets = @()
$platforms = @{}
foreach ($b in $builds) {
    rustup target add $b.rust; Check "rustup target add $($b.rust)"
    cargo tauri build --target $b.rust; Check "cargo tauri build ($($b.arch))"
    $bundle = Join-Path $target "$($b.rust)\release\bundle\nsis"
    $setup = "Falcon_${Version}_$($b.arch)-setup.exe"
    $assets += "$bundle\$setup"
    $platforms[$b.updater] = @{
        signature = [IO.File]::ReadAllText("$bundle\$setup.sig")
        url       = "https://github.com/$repo/releases/download/$tag/$setup"
    }
}

# 3. latest.json : version, puis signature et adresse de chaque installeur.
$latest = @{
    version   = $Version
    notes     = $Notes
    pub_date  = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    platforms = $platforms
}
$json = Join-Path $target "latest.json"
[IO.File]::WriteAllText($json, ($latest | ConvertTo-Json -Depth 4), $utf8)
$assets += $json

# 4. Code source sur GitHub, puis publication de la version.
if (git status --porcelain) {
    git add -A; Check "git add"
    git commit -m "Falcon $Version"; Check "git commit"
}
git push origin HEAD; Check "git push"
gh release create $tag $assets --repo $repo --title "Falcon $Version" --notes $Notes
Check "gh release create"

"Falcon $Version est publié : https://github.com/$repo/releases/tag/$tag"
