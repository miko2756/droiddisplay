# Installs the bundled Virtual Display Driver. Run elevated by Setup.
#   -AppDir          Use That Screen install folder (holds usethatscreen-win.exe and driver\)
#   -AddResolutions  also add common Android tablet & phone resolutions
#   -StartOff        leave the virtual display turned off (it is turned on per stream)
param(
    [Parameter(Mandatory = $true)][string]$AppDir,
    [switch]$AddResolutions,
    [switch]$StartOff
)

$ErrorActionPreference = 'Stop'
if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    # Re-run in 64-bit PowerShell so HKLM paths are the 64-bit registry view the driver reads.
    $ps = Join-Path $env:WINDIR "sysnative\WindowsPowerShell\v1.0\powershell.exe"
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-AppDir', $AppDir)
    if ($AddResolutions) { $argList += '-AddResolutions' }
    if ($StartOff) { $argList += '-StartOff' }
    & $ps @argList
    exit $LASTEXITCODE
}
$log =Join-Path $env:TEMP "UseThatScreen-vdd-install.log"
Start-Transcript -LiteralPath $log -Force | Out-Null

try {
    $driverDir = Join-Path $AppDir "driver"
    $cli = Join-Path $AppDir "usethatscreen-win.exe"
    $inf = Join-Path $driverDir "MttVDD.inf"
    $cat = Join-Path $driverDir "MttVDD.cat"
    $confDir = "C:\VirtualDisplayDriver"
    $vddKey = "HKLM:\SOFTWARE\MikeTheTech\VirtualDisplayDriver"
    # Markers for the uninstaller (files, so registry views and key permissions don't matter).
    $installedFlag = Join-Path $driverDir "setup-installed-driver.flag"
    $configFlag = Join-Path $driverDir "setup-created-config.flag"

    foreach ($p in $cli, $inf, $cat) {
        if (-not (Test-Path -LiteralPath $p)) { throw "Missing $p" }
    }
    if ((Get-AuthenticodeSignature -LiteralPath $cat).Status -ne 'Valid') {
        throw "The driver catalog signature is not valid"
    }

    # Trust the driver's signing certificate so Windows installs it without a prompt.
    $certs = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2Collection
    $certs.Import([IO.File]::ReadAllBytes($cat))
    $store = New-Object System.Security.Cryptography.X509Certificates.X509Store('TrustedPublisher', 'LocalMachine')
    $store.Open('ReadWrite')
    try {
        foreach ($c in $certs) {
            # Only the leaf code-signing certificate, not the CA chain.
            $isCa = $c.Extensions | Where-Object { $_ -is [System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension] -and $_.CertificateAuthority }
            if (-not $isCa -and -not $store.Certificates.Find('FindByThumbprint', $c.Thumbprint, $false).Count) {
                $store.Add($c)
                Write-Host "Trusted publisher certificate added: $($c.Subject)"
            }
        }
    } finally {
        $store.Close()
    }

    # Driver configuration folder and the registry value the driver reads it from.
    if (-not (Test-Path -LiteralPath $confDir)) {
        New-Item -ItemType Directory -Path $confDir | Out-Null
        Set-Content -LiteralPath $configFlag -Value "created $confDir"
    }
    $settings = Join-Path $confDir "vdd_settings.xml"
    if (-not (Test-Path -LiteralPath $settings)) {
        Copy-Item -LiteralPath (Join-Path $driverDir "vdd_settings.xml") -Destination $settings
    }
    # The driver falls back to C:\VirtualDisplayDriver without this value, so failing here is
    # not fatal.
    try {
        if (-not (Test-Path $vddKey)) {
            New-Item -Path $vddKey -Force | Out-Null
        }
        if (-not (Get-ItemProperty -Path $vddKey -Name VDDPATH -ErrorAction SilentlyContinue)) {
            New-ItemProperty -Path $vddKey -Name VDDPATH -Value $confDir -PropertyType String -Force | Out-Null
        }
    } catch {
        Write-Host "Could not set VDDPATH (the driver uses $confDir by default): $_"
    }

    if ($AddResolutions) {
        try {
            & (Join-Path $driverDir "add-vdd-resolutions.ps1") -SettingsPath $settings
        } catch {
            # Not fatal: the driver works with its default modes.
            Write-Host "Could not add resolutions: $_"
        }
    }

    $status = (& $cli vdd status) -join "`n"
    Write-Host $status
    if ($status -match 'not installed') {
        & $cli vdd install $inf
        if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne 3) { throw "Driver install failed ($LASTEXITCODE)" }
        Set-Content -LiteralPath $installedFlag -Value "Use That Screen Setup installed the Virtual Display Driver"
    } elseif ($AddResolutions -and $status -match ': on') {
        # Already installed by the user: reload so new resolutions apply.
        & $cli vdd restart
    }

    if ($StartOff) {
        # Give the device a moment to start before disabling it.
        Start-Sleep -Seconds 3
        & $cli vdd off
    }
    exit 0
} catch {
    Write-Host "ERROR: $_"
    exit 1
} finally {
    Stop-Transcript | Out-Null
}
