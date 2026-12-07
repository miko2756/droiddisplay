# Removes the Virtual Display Driver if Use That Screen Setup installed it. Run elevated by the
# uninstaller. A driver the user installed separately is left alone.
param(
    [Parameter(Mandatory = $true)][string]$AppDir
)

$ErrorActionPreference = 'Stop'
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    $ps = Join-Path $env:WINDIR "sysnative\WindowsPowerShell\v1.0\powershell.exe"
    & $ps -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -AppDir $AppDir
    exit $LASTEXITCODE
}

$driverDir = Join-Path $AppDir "driver"
$installedFlag = Join-Path $driverDir "setup-installed-driver.flag"
$configFlag = Join-Path $driverDir "setup-created-config.flag"
# Early test builds recorded this in the registry (32-bit view).
$oldKey = "HKLM:\SOFTWARE\WOW6432Node\UseThatScreen"
$old = Get-ItemProperty -Path $oldKey -ErrorAction SilentlyContinue

$installed = (Test-Path -LiteralPath $installedFlag) -or ($old -and $old.InstalledVdd)
$createdConfig = (Test-Path -LiteralPath $configFlag) -or ($old -and $old.CreatedVddConfig)
if (-not $installed) {
    exit 0
}

try {
    $cli = Join-Path $AppDir "usethatscreen-win.exe"
    if (Test-Path -LiteralPath $cli) {
        & $cli vdd uninstall
    }

    # Delete the driver package from the driver store. pnputil labels are localized, so find
    # the published oemNN.inf printed just before the "mttvdd.inf" original name.
    $lines = @(pnputil /enum-drivers)
    for ($i = 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '\bmttvdd\.inf\b' -and $lines[$i - 1] -match '(oem\d+\.inf)') {
            $oem = $Matches[1]
            Write-Host "Deleting driver package $oem"
            pnputil /delete-driver $oem /uninstall /force | Out-Null
        }
    }

    if ($createdConfig) {
        Remove-Item -LiteralPath "C:\VirtualDisplayDriver" -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -Path "HKLM:\SOFTWARE\MikeTheTech\VirtualDisplayDriver" -Recurse -Force -ErrorAction SilentlyContinue
        $parent = "HKLM:\SOFTWARE\MikeTheTech"
        if ((Test-Path $parent) -and -not (Get-ChildItem $parent)) {
            Remove-Item -Path $parent -Force -ErrorAction SilentlyContinue
        }
    }
} finally {
    Remove-Item -LiteralPath $installedFlag, $configFlag -Force -ErrorAction SilentlyContinue
    Remove-Item -Path $oldKey -Recurse -Force -ErrorAction SilentlyContinue
}
exit 0
