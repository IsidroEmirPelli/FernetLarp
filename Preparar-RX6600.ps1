# Run after cargo build. Copy only runtime dependencies from the user's FULL package.
param([Parameter(Mandatory)][string]$Runtime)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$runtimeBin = Join-Path (Resolve-Path -LiteralPath $Runtime).Path 'bin'
Push-Location $root
try {
    $metadata = cargo metadata --locked --no-deps --format-version 1
    if ($LASTEXITCODE -ne 0) { throw 'Cargo no pudo leer el proyecto.' }
    $target = ($metadata | ConvertFrom-Json).target_directory
} finally { Pop-Location }
$exe = Join-Path $target 'release\larp.exe'
$shaders = Join-Path $root 'target\shader-replace'
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
    throw 'Primero ejecuta cargo build --locked --release -p larp.'
}
if (-not (Get-ChildItem -LiteralPath $shaders -Filter '*.dxil' -File -ErrorAction SilentlyContinue)) {
    throw 'Faltan los shaders compilados. Comprueba que el Windows SDK incluya dxc.exe y vuelve a compilar.'
}
$dlls = @('msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')
$runtimeDirs = @('D3D12', 'fsr', 'dlss')
foreach ($name in $dlls + $runtimeDirs) {
    if (-not (Test-Path -LiteralPath (Join-Path $runtimeBin $name))) { throw "Falta bin\$name en el runtime FULL." }
}
$profile = Join-Path $root 'windows\rx6600'
$out = Join-Path $root 'target\rx6600'
$bin = Join-Path $out 'bin'
if (Get-Process -Name larp -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq (Join-Path $bin 'larp.exe') }) {
    throw 'Cierra la partida de este perfil antes de actualizarlo.'
}
New-Item -ItemType Directory -Force -Path $bin | Out-Null
foreach ($name in $dlls) { Copy-Item -LiteralPath (Join-Path $runtimeBin $name) -Destination $bin }
foreach ($name in $runtimeDirs) {
    $to = Join-Path $bin $name
    New-Item -ItemType Directory -Force -Path $to | Out-Null
    Get-ChildItem -LiteralPath (Join-Path $runtimeBin $name) -File -Filter '*.dll' | Copy-Item -Destination $to
}
$shaderOut = Join-Path $bin 'shader-replace'
New-Item -ItemType Directory -Force -Path $shaderOut | Out-Null
Get-ChildItem -LiteralPath $shaders -File | Copy-Item -Destination $shaderOut
Copy-Item -LiteralPath $exe -Destination $bin
Get-ChildItem -LiteralPath (Join-Path $profile 'bin') -File -Filter '*.ps1' | Copy-Item -Destination $bin
Get-ChildItem -LiteralPath $profile -File -Filter '*.cmd' | Copy-Item -Destination $out
if (-not (Test-Path -LiteralPath (Join-Path $out 'options.ini'))) {
    Copy-Item -LiteralPath (Join-Path $profile 'options.ini') -Destination $out
}
$data = Join-Path $out 'data\7952987A'
New-Item -ItemType Directory -Force -Path $data | Out-Null
if (-not (Test-Path -LiteralPath (Join-Path $data 'settings.ini'))) {
    Copy-Item -LiteralPath (Join-Path $profile 'settings.example.ini') -Destination (Join-Path $data 'settings.ini')
}
& (Join-Path $root 'windows\launcher\build.ps1') -OutDir $out
Write-Host "Listo en $out. Abri FernetLarp.exe y elegi Configurar."
