<#
.SYNOPSIS
  Builds OpenSSL 3 as MSVC x64 DLLs and packages it: the zip, the source tarball, a build-info
  file and SHA256SUMS. Run from PowerShell in an MSVC x64 developer environment (cl, link,
  nmake on PATH) with a native Perl (Strawberry Perl on the GitHub runners);
  .github/workflows/openssl.yml does that.

    openssl/build.ps1 [-Work <dir>]      default: ./work. Assets land in <dir>/dist.
#>
param([string] $Work = 'work')

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$pins = @{}
foreach ($line in Get-Content (Join-Path $PSScriptRoot 'pins.env')) {
  if ($line -match '^\s*([A-Z0-9_]+)=(.*)$') { $pins[$Matches[1]] = $Matches[2].Trim() }
}
$version = $pins.OPENSSL_VERSION
$name = "openssl-$version-r$($pins.OPENSSL_REVISION)"

New-Item -ItemType Directory -Force $Work | Out-Null
$Work = (Resolve-Path $Work).Path
$dl = Join-Path $Work 'dl'
$src = Join-Path $Work 'src'
$destdir = Join-Path $Work 'destdir'
$stage = Join-Path $Work "stage/$name-win64"
$dist = Join-Path $Work 'dist'
foreach ($dir in @($src, $destdir, (Join-Path $Work 'stage'), $dist)) {
  if (Test-Path $dir) { Remove-Item -Recurse -Force $dir }
}
New-Item -ItemType Directory -Force $dl, $src, $stage, $dist | Out-Null

function Get-Pinned([string] $url, [string] $sha256, [string] $file) {
  $out = Join-Path $dl $file
  $ok = { (Test-Path $out) -and (Get-FileHash -Algorithm SHA256 $out).Hash.ToLowerInvariant() -eq $sha256 }
  if (-not (& $ok)) {
    for ($attempt = 1; ; $attempt++) {
      try { Invoke-WebRequest -Uri $url -OutFile $out -MaximumRedirection 5; break }
      catch { if ($attempt -ge 3) { throw }; Start-Sleep -Seconds (5 * $attempt) }
    }
    if (-not (& $ok)) { throw "SHA-256 mismatch for $url (expected $sha256)" }
  }
  Write-Host "$file`: SHA-256 $sha256 OK"
  return $out
}

$tarball = Get-Pinned $pins.OPENSSL_URL $pins.OPENSSL_SHA256 "openssl-$version.tar.gz"
$nasmZip = Get-Pinned $pins.NASM_URL $pins.NASM_SHA256 "nasm-$($pins.NASM_VERSION)-win64.zip"
Expand-Archive -Path $nasmZip -DestinationPath $src
$env:PATH = "$(Join-Path $src "nasm-$($pins.NASM_VERSION)");$env:PATH"
& nasm -v
# A native Perl: OpenSSL's Windows build refuses MSYS's.
$perl = (Get-Command perl).Source
Write-Host "perl: $perl"
& perl -v | Select-String 'This is perl'

tar -xf $tarball -C $src
if ($LASTEXITCODE -ne 0) { throw "tar failed ($LASTEXITCODE)" }
Push-Location (Join-Path $src "openssl-$version")
try {
  # OpenSSL's own defaults for VC-WIN64A: --prefix "C:\Program Files\OpenSSL" and
  # --openssldir "C:\Program Files\Common Files\SSL". Both are writable only by admins, so
  # nothing else can plant a config file or module where libcrypto looks for one. Installed
  # into a DESTDIR here and packaged from there.
  $configure = @('VC-WIN64A', 'shared', 'no-tests', 'no-docs', 'no-makedepend')
  & perl Configure @configure
  if ($LASTEXITCODE -ne 0) { throw "Configure failed ($LASTEXITCODE)" }
  & nmake /nologo
  if ($LASTEXITCODE -ne 0) { throw "nmake failed ($LASTEXITCODE)" }
  & nmake /nologo install_sw "DESTDIR=$destdir"
  if ($LASTEXITCODE -ne 0) { throw "nmake install_sw failed ($LASTEXITCODE)" }
  Copy-Item LICENSE.txt (Join-Path $stage 'LICENSE.txt')
} finally {
  Pop-Location
}

# DESTDIR plus the prefix without its drive.
$installed = Join-Path $destdir 'Program Files/OpenSSL'
foreach ($dir in @('bin', 'include', 'lib')) { Copy-Item -Recurse (Join-Path $installed $dir) $stage }

# What the celerbeam build needs: the headers, libcrypto's import library and its DLL.
$opensslv = Get-Content -Raw (Join-Path $stage 'include/openssl/opensslv.h')
if ($opensslv -notmatch "#\s*define\s+OPENSSL_FULL_VERSION_STR\s+`"$([regex]::Escape($version))`"") {
  throw "include/openssl/opensslv.h isn't OpenSSL $version"
}
foreach ($file in @('lib/libcrypto.lib', 'lib/libssl.lib', 'bin/libcrypto-3-x64.dll', 'bin/libssl-3-x64.dll')) {
  if (-not (Test-Path (Join-Path $stage $file))) { throw "$file is missing" }
}
$reported = (& (Join-Path $stage 'bin/openssl.exe') version -a) -join "`n"
Write-Host $reported
if ($reported -notmatch "^OpenSSL $([regex]::Escape($version)) ") { throw "openssl.exe isn't $version" }

# cl prints its banner, with the version, to stderr.
$compiler = (& cl 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match 'Version' } | Select-Object -First 1).Trim()
@(
  "$name-win64: OpenSSL $version, Apache-2.0, MSVC x64 shared (VC-WIN64A)."
  "Built by https://github.com/$($env:GITHUB_REPOSITORY) at $($env:GITHUB_SHA)"
  "Runner: $($env:ImageOS) $($env:ImageVersion)"
  "Compiler: $compiler"
  ''
  'Sources (SHA-256):'
  "  openssl-$version.tar.gz $($pins.OPENSSL_SHA256) (no patches)"
  "  nasm-$($pins.NASM_VERSION)-win64.zip $($pins.NASM_SHA256) (build tool)"
  ''
  "Configure: perl Configure $($configure -join ' ')"
  ''
  $reported
) | Set-Content -Encoding utf8 (Join-Path $stage 'BUILDINFO.txt')
Copy-Item (Join-Path $stage 'BUILDINFO.txt') (Join-Path $dist "$name-buildinfo.txt")

Compress-Archive -Path (Join-Path $Work "stage/$name-win64") -DestinationPath (Join-Path $dist "$name-win64.zip") -CompressionLevel Optimal
# The source, alongside the binaries.
Copy-Item $tarball $dist

Push-Location $dist
try {
  $sums = Get-ChildItem -File | Sort-Object Name | ForEach-Object {
    "$((Get-FileHash -Algorithm SHA256 $_.FullName).Hash.ToLowerInvariant())  $($_.Name)"
  }
  # LF endings, so `sha256sum -c SHA256SUMS` reads it anywhere.
  [System.IO.File]::WriteAllText((Join-Path $dist 'SHA256SUMS'), (($sums -join "`n") + "`n"))
  Get-Content SHA256SUMS
} finally {
  Pop-Location
}
