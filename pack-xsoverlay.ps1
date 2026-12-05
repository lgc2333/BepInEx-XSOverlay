#requires -Version 7
[CmdletBinding()]
param(
    [string]$RuntimeArchive,
    [ValidatePattern('^[0-9][0-9A-Za-z.+-]*$')][string]$Version,
    [string]$OutputDirectory = 'dist'
)

$ErrorActionPreference = 'Stop'
$repo = $PSScriptRoot
$runtimeVersion = '10.0.10'
$rid = 'win-x64'
$runtimeFile = "dotnet-runtime-$runtimeVersion-$rid.zip"
$runtimeHash = '2161DFA1CF027CDC074DE7195B5F206B17EBD829AE415B9E7C9EE5F06D3952B6583030022DBE0D6E9221B5C577C411D7CD5322241F6D2299D9C886641215699B'
$hook = 'BepInEx.NET.CoreCLR'

if (!$Version) {
    $commit = & git -C $repo rev-parse --short HEAD
    if ($LASTEXITCODE -ne 0) { throw 'Could not determine the loader source commit. Set -Version explicitly.' }
    $buildProperties = ([xml](Get-Content -LiteralPath (Join-Path $repo 'Directory.Build.props') -Raw -Encoding UTF8)).Project.PropertyGroup
    $versionPrefix = ($buildProperties.VersionPrefix | Where-Object { $_ } | Select-Object -First 1).Trim()
    $Version = "$versionPrefix+$commit"
}

$scratch = (New-Item -ItemType Directory -Force -Path (Join-Path $repo 'temp/xsoverlay-loader')).FullName
$work = (New-Item -ItemType Directory -Path (Join-Path $scratch ([Guid]::NewGuid().ToString('N')))).FullName
if (!$RuntimeArchive) {
    $RuntimeArchive = Join-Path $work $runtimeFile
    Invoke-WebRequest -Uri "https://builds.dotnet.microsoft.com/dotnet/Runtime/$runtimeVersion/$runtimeFile" -OutFile $RuntimeArchive
}
if ((Get-FileHash -LiteralPath $RuntimeArchive -Algorithm SHA512).Hash -ne $runtimeHash) {
    throw "Expected the Microsoft archive $runtimeFile with its published SHA-512."
}
$runtimeRoot = Join-Path $work 'runtime'
Expand-Archive -LiteralPath $RuntimeArchive -DestinationPath $runtimeRoot
$runtime = Join-Path $runtimeRoot "shared/Microsoft.NETCore.App/$runtimeVersion"
$nativeHashes = [ordered]@{}
foreach ($name in 'coreclr.dll', 'clrjit.dll', 'hostpolicy.dll') {
    $nativeHashes[$name] = (Get-FileHash -LiteralPath (Join-Path $runtime $name)).Hash
}

$build = Join-Path $work 'build'
$project = Join-Path $repo "Runtimes/NET/$hook/$hook.csproj"
& dotnet build $project -c Release -p:XSOverlayCoreCLR=true -p:GeneratePackageOnBuild=false "-p:BuildDir=$build" | Out-Host
if ($LASTEXITCODE -ne 0) { throw "The loader build failed ($LASTEXITCODE)." }

$stage = Join-Path $work 'overlay'
$stageApp = Join-Path $stage '.BepInEx-XSOverlay-Payload'
$stageCore = Join-Path $stageApp 'BepInEx/core'
$licenses = Join-Path $stageApp 'BepInEx/licenses'
$null = New-Item -ItemType Directory -Force -Path $stageCore, $licenses
foreach ($extension in 'bat', 'ps1') {
    Copy-Item -LiteralPath (Join-Path $repo "assets/Install-XSOverlayLoader.$extension") -Destination $stage
}
Get-ChildItem -LiteralPath (Join-Path $build 'NET.CoreCLR/net10.0') -File -Filter '*.dll' | Copy-Item -Destination $stageCore
foreach ($name in "$hook.dll", 'BepInEx.Core.dll', 'BepInEx.NET.Common.dll', '0Harmony.dll') {
    if (!(Test-Path -LiteralPath (Join-Path $stageCore $name) -PathType Leaf)) { throw "The loader build is missing $name." }
}
@{ runtime = $runtimeVersion; files = $nativeHashes; verifiedBuild = 724; hook = $hook; platform = $rid } |
    ConvertTo-Json -Depth 4 -Compress |
    Set-Content -LiteralPath (Join-Path $stageCore 'XSOverlayCompatibility.json') -Encoding UTF8
Copy-Item -LiteralPath (Join-Path $repo 'LICENSE') -Destination (Join-Path $licenses 'BepInEx-LICENSE.txt')
Copy-Item -LiteralPath (Join-Path $runtimeRoot 'LICENSE.txt') -Destination (Join-Path $licenses 'dotnet-LICENSE.txt')
Copy-Item -LiteralPath (Join-Path $runtimeRoot 'ThirdPartyNotices.txt') -Destination (Join-Path $licenses 'dotnet-ThirdPartyNotices.txt')

# OSCQuery uses the HTTP proxy and BigInteger, whose trimmed types fail against the full runtime.
# Its process watcher also needs the WaitOrTimerCallback forwarder in System.Threading.ThreadPool.
$runtimeFiles = @(
    'System.Private.CoreLib.dll', 'System.Runtime.dll', 'netstandard.dll', 'mscorlib.dll', 'System.Runtime.Loader.dll',
    'System.Reflection.Primitives.dll', 'System.Reflection.Metadata.dll', 'System.Threading.dll', 'System.Threading.Thread.dll',
    'System.Threading.ThreadPool.dll', 'System.Text.RegularExpressions.dll',
    'System.Reflection.Emit.dll', 'System.Reflection.Emit.ILGeneration.dll', 'System.Reflection.Emit.Lightweight.dll',
    'System.Collections.Concurrent.dll', 'System.Diagnostics.StackTrace.dll', 'System.Runtime.InteropServices.dll',
    'System.Linq.dll', 'System.Diagnostics.Process.dll', 'System.Diagnostics.Tracing.dll',
    'System.Net.Http.dll', 'System.Net.Requests.dll', 'System.Net.Primitives.dll',
    'System.Text.Json.dll', 'System.Collections.dll', 'System.Memory.dll', 'System.Numerics.Vectors.dll', 'System.Runtime.Numerics.dll',
    'System.Console.dll', 'System.Diagnostics.TraceSource.dll', 'System.Security.Cryptography.dll', 'System.Runtime.Intrinsics.dll'
)
foreach ($name in $runtimeFiles) {
    Copy-Item -LiteralPath (Join-Path $runtime $name) -Destination $stageApp
}

$output = (New-Item -ItemType Directory -Force -Path $OutputDirectory).FullName
$name = "BepInEx-XSOverlay-$Version-$rid.zip"
$pending = Join-Path $work $name
[IO.Compression.ZipFile]::CreateFromDirectory($stage, $pending, [IO.Compression.CompressionLevel]::Optimal, $false)
$archive = Join-Path $output $name
[IO.File]::Move($pending, $archive, $true)
Get-Item -LiteralPath $archive
