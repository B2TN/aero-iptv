# Compile l'application Windows et prépare sa distribution.
#
# Le fichier .exe ne fonctionne pas seul : il a besoin de ses DLL et du dossier
# data. Le script produit donc une archive prête à décompresser et, si Inno Setup
# est installé, un installeur en un seul fichier .exe.
#
# Usage : powershell -ExecutionPolicy Bypass -File tool\build_windows.ps1 [-Beta]
#
# -Beta compile une préversion, qui propose le journal de diagnostic.

param([switch] $Beta)

. "$PSScriptRoot\common.ps1"
Use-Workshop

$version = Get-AppVersion
$secrets = Get-SecretArguments -Beta:$Beta
$packageName = "aero_iptv-$version-windows-x64"
$packageDir = Join-Path $DistDir $packageName

# À vérifier avant tout : le dossier est vidé plus bas, et seuls les fichiers
# verrouillés survivraient sous une application ouverte.
$packagedExe = Join-Path $packageDir 'aero_iptv.exe'
if (Get-Process -Name 'aero_iptv' -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $packagedExe }) {
    throw "Aero IPTV est ouvert depuis $packageDir : fermez-le, puis relancez."
}

Push-Location $AppDir
try {
    flutter pub get
    Assert-Success 'résolution des dépendances'

    Push-Location (Join-Path $ProjectRoot 'packages\iptv_data')
    try {
        dart run build_runner build
        Assert-Success 'génération Drift'
    } finally { Pop-Location }

    # Une exécution de débogage laisse ici kernel_blob.bin : ce code de 80 Mio
    # finirait dans le paquet, car le build de version ne fait pas le ménage.
    $assets = Join-Path $AppDir 'build\flutter_assets'
    if (Test-Path $assets) { Remove-Item $assets -Recurse -Force }

    flutter build windows --release @secrets
    Assert-Success 'compilation Windows'
} finally { Pop-Location }

# Le paquet est assemblé à côté de la compilation, puis copié dans dist. Un
# dossier dist synchronisé par OneDrive verrouille ses nouveaux fichiers un
# instant, ce qui ferait échouer la création de l'archive.
$stageDir = Join-Path $AppDir "build\package\$packageName"
if (Test-Path $stageDir) { Remove-Item $stageDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $stageDir | Out-Null
Copy-Item (Join-Path $AppDir 'build\windows\x64\runner\Release\*') $stageDir -Recurse

if (Test-Path (Join-Path $stageDir 'data\flutter_assets\kernel_blob.bin')) {
    throw 'Code de débogage présent dans le paquet : distribution annulée.'
}

# Bibliothèques Visual C++ embarquées, pour fonctionner sur un PC qui ne les a
# pas : c'est le déploiement « application-local » recommandé par Flutter.
foreach ($library in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
    Copy-Item (Join-Path $env:WINDIR "System32\$library") $stageDir
}

$stagedArchive = "$stageDir.zip"
if (Test-Path $stagedArchive) { Remove-Item $stagedArchive -Force }
Compress-Archive -Path "$stageDir\*" -DestinationPath $stagedArchive -CompressionLevel Optimal

New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
if (Test-Path $packageDir) { Remove-Item $packageDir -Recurse -Force }
Copy-Item $stageDir $packageDir -Recurse
$archive = "$packageDir.zip"
Copy-Item $stagedArchive $archive -Force
'{0}  {1:N1} Mio' -f $archive, ((Get-Item $archive).Length / 1MB)

$compiler = @(
    (Get-Command ISCC.exe -ErrorAction SilentlyContinue).Source,
    "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
    "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
    "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
    (Join-Path $ToolsDir 'Inno Setup 6\ISCC.exe')
) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1

if ($compiler) {
    & $compiler "/DAppVersion=$version" "/DSourceDir=$stageDir" "/O$DistDir" `
        (Join-Path $PSScriptRoot 'windows_installer.iss')
    Assert-Success 'création de l''installeur'
} else {
    Write-Warning 'Inno Setup absent : seule l''archive a été produite.'
}
