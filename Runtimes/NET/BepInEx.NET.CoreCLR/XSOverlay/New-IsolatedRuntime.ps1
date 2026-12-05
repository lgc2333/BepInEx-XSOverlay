[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$GameDirectory,
    [Parameter(Mandatory)][string]$RuntimeDirectory,
    [Parameter(Mandatory)][string]$LoaderDirectory,
    [Parameter(Mandatory)][string]$Destination
)

$ErrorActionPreference = 'Stop'
$game = (Resolve-Path -LiteralPath $GameDirectory).Path
$runtime = (Resolve-Path -LiteralPath $RuntimeDirectory).Path
$loader = (Resolve-Path -LiteralPath $LoaderDirectory).Path
$destinationPath = [IO.Path]::GetFullPath($Destination, (Get-Location).ProviderPath)
$destinationParent = [IO.DirectoryInfo]::new([IO.Path]::GetDirectoryName($destinationPath))
if (!(Test-Path -LiteralPath $destinationParent.FullName -PathType Container) -or
    (Test-Path -LiteralPath $destinationPath) -or
    $destinationPath.StartsWith($game.TrimEnd('\', '/') + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Choose a new directory outside the Steam installation, under an existing parent.'
}
for ($parent = $destinationParent; $null -ne $parent; $parent = $parent.Parent) {
    if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'Choose a destination whose parent directories are not links.'
    }
}

$source = Join-Path $game 'Modules/ApplicationCore'
$manifest = Get-Content -LiteralPath (Join-Path $source 'XSOverlay.App.deps.json') -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable
$config = Get-Content -LiteralPath (Join-Path $source 'XSOverlay.App.runtimeconfig.json') -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable
$runtimeVersion = ($config.runtimeOptions.includedFrameworks | Where-Object name -eq 'Microsoft.NETCore.App').version
if (!$manifest.runtimeTarget.name.EndsWith('/win-x64') -or
    !$manifest.libraries.Contains('XSOverlay.Settings/1.0.724') -or $runtimeVersion -ne '10.0.10') {
    throw 'This loader supports XSOverlay Beta 724 on Windows x64 with .NET 10.0.10.'
}
foreach ($nativeFile in @('coreclr.dll', 'clrjit.dll', 'hostpolicy.dll')) {
    if ((Get-FileHash -LiteralPath (Join-Path $source $nativeFile)).Hash -ne
        (Get-FileHash -LiteralPath (Join-Path $runtime $nativeFile)).Hash) {
        throw "The .NET runtime does not match XSOverlay. Mismatched file: $nativeFile."
    }
}

$runtimeFiles = @(
    'System.Private.CoreLib.dll', 'System.Runtime.dll', 'netstandard.dll', 'mscorlib.dll', 'System.Runtime.Loader.dll',
    'System.Reflection.Primitives.dll', 'System.Threading.dll', 'System.Threading.Thread.dll', 'System.Text.RegularExpressions.dll',
    'System.Reflection.Emit.dll', 'System.Reflection.Emit.ILGeneration.dll', 'System.Reflection.Emit.Lightweight.dll',
    'System.Collections.Concurrent.dll', 'System.Diagnostics.StackTrace.dll', 'System.Runtime.InteropServices.dll',
    'System.Linq.dll', 'System.Diagnostics.Process.dll', 'System.Net.Requests.dll', 'System.Net.Primitives.dll',
    'System.Text.Json.dll', 'System.Collections.dll', 'System.Memory.dll', 'System.Numerics.Vectors.dll',
    'System.Console.dll', 'System.Diagnostics.TraceSource.dll', 'System.Security.Cryptography.dll',
    'System.Runtime.Intrinsics.dll'
)
foreach ($name in $runtimeFiles) {
    if (!(Test-Path -LiteralPath (Join-Path $runtime $name) -PathType Leaf)) {
        throw "The .NET runtime is incomplete. Missing file: $name."
    }
}
if (!(Test-Path -LiteralPath (Join-Path $loader 'BepInEx.NET.CoreCLR.dll') -PathType Leaf)) {
    throw 'Build the XSOverlay CoreCLR profile first and pass its output directory.'
}

$staging = Join-Path $destinationParent.FullName ('xsoverlay-staging-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -Path $staging -ItemType Directory
foreach ($directory in @('Modules', 'SharedAssets')) {
    Copy-Item -LiteralPath (Join-Path $game $directory) -Destination $staging -Recurse
}
$steamVrActions = Join-Path $game 'XSOverlay_Data/StreamingAssets/SteamVR'
if (Test-Path -LiteralPath $steamVrActions -PathType Container) {
    $streamingAssets = New-Item -Path (Join-Path $staging 'XSOverlay_Data/StreamingAssets') -ItemType Directory
    Copy-Item -LiteralPath $steamVrActions -Destination $streamingAssets.FullName -Recurse
}

$application = Join-Path $staging 'Modules/ApplicationCore'
$additionalAssemblies = [ordered]@{}
foreach ($name in $runtimeFiles) {
    if (!(Test-Path -LiteralPath (Join-Path $application $name))) {
        $additionalAssemblies[$name] = @{}
    }
    Copy-Item -LiteralPath (Join-Path $runtime $name) -Destination $application -Force
}
$target = $manifest.targets[$manifest.runtimeTarget.name]
$target['XSOverlay.Loader.Runtime/1.0.0'] = @{ runtime = $additionalAssemblies }
$target['XSOverlay.App/1.0.0'].dependencies['XSOverlay.Loader.Runtime'] = '1.0.0'
$manifest.libraries['XSOverlay.Loader.Runtime/1.0.0'] = @{ type = 'project'; serviceable = $false; sha512 = '' }
$manifest | ConvertTo-Json -Depth 24 |
    Set-Content -LiteralPath (Join-Path $application 'XSOverlay.App.deps.json') -Encoding UTF8
$config.runtimeOptions.configProperties['System.StartupHookProvider.IsSupported'] = $true
$config | ConvertTo-Json -Depth 12 |
    Set-Content -LiteralPath (Join-Path $application 'XSOverlay.App.runtimeconfig.json') -Encoding UTF8

$core = New-Item -Path (Join-Path $application 'BepInEx/core') -ItemType Directory
$null = New-Item -Path (Join-Path $application 'BepInEx/plugins') -ItemType Directory
Get-ChildItem -LiteralPath $loader -File -Filter '*.dll' | Copy-Item -Destination $core.FullName
[IO.Directory]::Move($staging, $destinationPath)
$destinationPath
