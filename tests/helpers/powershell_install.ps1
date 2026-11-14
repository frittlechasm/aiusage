param([string]$Installer, [string]$Root)
$ErrorActionPreference = 'Stop'
$Source = Join-Path $Root 'source'
Set-Content -LiteralPath $Source -Value '# fixture only'
$InstallDir = Join-Path $Root 'wrapper-$(throw ''wrapper injection'')-space'
$env:AIUSAGE_INSTALL_DIR = $InstallDir
& $Installer --source $Source --dir $InstallDir --no-path-update
$Wrapper = Join-Path $InstallDir 'aiusage.ps1'
$Driver = Join-Path $Root 'driver.ps1'
Set-Content -LiteralPath $Driver -Value @'
param([string]$Wrapper)
function bash {
    if ($args.Count -ne 3) { throw 'argument count' }
    if ($args[0] -cne (Join-Path (Split-Path -LiteralPath $Wrapper) 'aiusage')) { throw 'script path' }
    if ($args[1] -cne 'argument with spaces' -or $args[2] -cne 'literal-$(throw)-`-''') { throw 'argument values' }
    $global:LASTEXITCODE = 7
}
& $Wrapper 'argument with spaces' 'literal-$(throw)-`-'''
exit $LASTEXITCODE
'@
& (Get-Process -Id $PID).Path -NoLogo -NoProfile -NonInteractive -File $Driver $Wrapper
if ($LASTEXITCODE -ne 7) { throw 'wrapper exit code' }
