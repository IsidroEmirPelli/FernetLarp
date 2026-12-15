param([string]$OutDir = (Join-Path $PSScriptRoot '..\..\target\rx6600'))
$ErrorActionPreference = 'Stop'
$net = "$env:windir\Microsoft.NET\Framework64\v4.0.30319"
$out = (New-Item -ItemType Directory -Force -Path $OutDir).FullName
Push-Location $PSScriptRoot
try {
    & "$net\csc.exe" /nologo /optimize+ /target:winexe /platform:x64 "/r:$net\WPF\PresentationCore.dll" "/r:$net\WPF\PresentationFramework.dll" "/r:$net\WPF\WindowsBase.dll" "/r:$net\System.Xaml.dll" /resource:Home.xaml,Home.xaml /resource:coast.png,coast.png "/out:$out\FernetLarp.exe" App.cs
    if ($LASTEXITCODE) { throw 'No se pudo compilar FernetLarp.exe.' }
} finally { Pop-Location }
