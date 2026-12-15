$ErrorActionPreference = 'Stop'
$dir = Join-Path $PSScriptRoot ("..\..\target\test-ui-" + [guid]::NewGuid())
& "$PSScriptRoot\build.ps1" -OutDir $dir
New-Item -ItemType File -Path "$dir\.test-profile","$dir\game_scarlett_master.exe" | Out-Null
New-Item -ItemType Directory -Path "$dir\data\7952987A" | Out-Null
Copy-Item "$PSScriptRoot\..\rx6600\bin" -Destination $dir -Recurse
Copy-Item "$PSScriptRoot\..\rx6600\settings.example.ini" "$dir\data\7952987A\settings.ini"
Copy-Item "$PSScriptRoot\..\rx6600\options.ini" "$dir\options.ini"
(Resolve-Path $dir).Path | Set-Content "$dir\game-dir.txt" -Encoding utf8
$p = Start-Process "$dir\FernetLarp.exe" -WindowStyle Hidden -ArgumentList '--preview --test-settings' -Wait -PassThru
if ($p.ExitCode) { throw "Settings failed $($p.ExitCode)" }
$profileResult = & "$dir\bin\launch-prueba.ps1" -SeriesS -CheckProfile
if ($profileResult.resolution -ne '1600x900' -or $profileResult.fps -ne '40' -or
    $profileResult.fsr -ne 'balanced' -or $profileResult.generation -ne '2x' -or
    $profileResult.threads -ne '1' -or $profileResult.shadow -ne 'rt_dynamic_shadows = on' -or
    $profileResult.budget -ne '2304' -or $profileResult.adaptive -ne '1') {
    throw "Unexpected values: $($profileResult | ConvertTo-Json)"
}
Write-Host 'OK: Key Lento profile, reset, persistence and eight launch settings.'
