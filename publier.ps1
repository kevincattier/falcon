# Publie une nouvelle version de Falcon sur GitHub. Les Falcon déjà installés la
# détectent seuls (au démarrage, puis toutes les 6 heures) et proposent de l'installer.
#
#   powershell -ExecutionPolicy Bypass -File .\publier.ps1 0.1.1
#   powershell -ExecutionPolicy Bypass -File .\publier.ps1 0.1.2 "Correctif de sécurité Tauri"
#
# Étapes : numéro de version, dépendances à jour, installeur signé, commit + push,
# puis publication de l'installeur et de latest.json (le fichier que Falcon consulte).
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

# 2. Installeur signé avec la clé privée.
$env:TAURI_SIGNING_PRIVATE_KEY = $key
$env:CI = "true" # aucune question interactive pendant le build
cargo tauri build; Check "cargo tauri build"

# 3. latest.json : version, signature et adresse de l'installeur.
$target = (cargo metadata --format-version 1 --no-deps | ConvertFrom-Json).target_directory
$bundle = Join-Path $target "release\bundle\nsis"
$setup = "Falcon_${Version}_x64-setup.exe"
$latest = @{
    version   = $Version
    notes     = $Notes
    pub_date  = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    platforms = @{
        "windows-x86_64" = @{
            signature = [IO.File]::ReadAllText("$bundle\$setup.sig")
            url       = "https://github.com/$repo/releases/download/$tag/$setup"
        }
    }
}
[IO.File]::WriteAllText("$bundle\latest.json", ($latest | ConvertTo-Json -Depth 4), $utf8)

# 4. Code source sur GitHub, puis publication de la version.
if (git status --porcelain) {
    git add -A; Check "git add"
    git commit -m "Falcon $Version"; Check "git commit"
}
git push origin HEAD; Check "git push"
gh release create $tag "$bundle\$setup" "$bundle\latest.json" --repo $repo --title "Falcon $Version" --notes $Notes
Check "gh release create"

"Falcon $Version est publié : https://github.com/$repo/releases/tag/$tag"
