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
$log = Join-Path $env:TEMP "UseThatScreen-vdd-install.log"
Start-Transcript -LiteralPath $log -Force | Out-Null

try {
    $driverDir = Join-Path $AppDir "driver"
    $cli = Join-Path $AppDir "usethatscreen-win.exe"
    $inf = Join-Path $driverDir "MttVDD.inf"
    $cat = Join-Path $driverDir "MttVDD.cat"
    $confDir = "C:\VirtualDisplayDriver"
    $vddKey = "HKLM:\SOFTWARE\MikeTheTech\VirtualDisplayDriver"
    $ourKey = "HKLM:\SOFTWARE\UseThatScreen"

    foreach ($p in $cli, $inf, $cat) {
        if (-not (Test-Path -LiteralPath $p)) { throw "Missing $p" }
    }
    if ((Get-AuthenticodeSignature -LiteralPath $cat).Status -ne 'Valid') {
        throw "The driver catalog signature is not valid"
    }

    New-Item -Path $ourKey -Force | Out-Null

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
        New-ItemProperty -Path $ourKey -Name "CreatedVddConfig" -Value 1 -PropertyType DWord -Force | Out-Null
    }
    $settings = Join-Path $confDir "vdd_settings.xml"
    if (-not (Test-Path -LiteralPath $settings)) {
        Copy-Item -LiteralPath (Join-Path $driverDir "vdd_settings.xml") -Destination $settings
    }
    if (-not (Test-Path $vddKey)) {
        New-Item -Path $vddKey -Force | Out-Null
    }
    if (-not (Get-ItemProperty -Path $vddKey -Name VDDPATH -ErrorAction SilentlyContinue)) {
        New-ItemProperty -Path $vddKey -Name VDDPATH -Value $confDir -PropertyType String -Force | Out-Null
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
        New-ItemProperty -Path $ourKey -Name "InstalledVdd" -Value 1 -PropertyType DWord -Force | Out-Null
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
