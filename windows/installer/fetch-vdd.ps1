# Downloads the pinned, signed Virtual Display Driver package (MIT, VirtualDrivers /
# MikeTheTech) into installer\vdd\ so Setup can bundle it. Run before `iscc`.
# The files are kept byte-for-byte: modifying them would break the driver signature.
param(
    [string]$Version = "26.12.3",
    [string]$Sha256 = "9238068C6288E05445381E7BFB111D71E1A554D44F5F9293D5156D181C83C066"
)

$ErrorActionPreference = 'Stop'
$dest = Join-Path $PSScriptRoot "vdd"
$url = "https://github.com/VirtualDrivers/Virtual-Display-Driver/releases/download/$Version/VirtualDisplayDriver-x64.Driver.Only.zip"
$zip = Join-Path ([IO.Path]::GetTempPath()) "vdd-$Version-$([Guid]::NewGuid()).zip"

try {
    Write-Host "Downloading $url"
    Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
    $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
    if ($hash -ne $Sha256) {
        throw "Checksum mismatch for the driver package: expected $Sha256, got $hash"
    }
    if (Test-Path -LiteralPath $dest) {
        Remove-Item -LiteralPath $dest -Recurse -Force
    }
    Expand-Archive -LiteralPath $zip -DestinationPath $dest
    foreach ($f in 'MttVDD.inf', 'MttVDD.cat', 'MttVDD.dll', 'vdd_settings.xml') {
        if (-not (Test-Path -LiteralPath (Join-Path $dest $f))) {
            throw "The driver package has no $f"
        }
    }
    foreach ($f in 'MttVDD.cat', 'MttVDD.dll') {
        $sig = Get-AuthenticodeSignature -LiteralPath (Join-Path $dest $f)
        if ($sig.Status -ne 'Valid') {
            throw "$f is not validly signed ($($sig.Status))"
        }
    }
    Write-Host "Virtual Display Driver $Version ready in $dest"
} finally {
    if (Test-Path -LiteralPath $zip) {
        Remove-Item -LiteralPath $zip
    }
}
