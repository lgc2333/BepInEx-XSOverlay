#requires -Version 7
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$GameDirectory,
    [string]$RuntimeArchive,
    [ValidatePattern('^[0-9][0-9A-Za-z.+-]*$')][string]$Version,
    [string]$OutputDirectory = 'dist'
)

$ErrorActionPreference = 'Stop'
$repo = $PSScriptRoot
$application = Join-Path (Resolve-Path -LiteralPath $GameDirectory).Path 'Modules/ApplicationCore'
$runtimeVersion = '10.0.10'
$rid = 'win-x64'
$runtimeFile = "dotnet-runtime-$runtimeVersion-$rid.zip"
$runtimeHash = '2161DFA1CF027CDC074DE7195B5F206B17EBD829AE415B9E7C9EE5F06D3952B6583030022DBE0D6E9221B5C577C411D7CD5322241F6D2299D9C886641215699B'
$hook = 'BepInEx.NET.CoreCLR'
$manifestName = 'XSOverlay.App.deps.json'
$configName = 'XSOverlay.App.runtimeconfig.json'
$manifest = Get-Content -LiteralPath (Join-Path $application $manifestName) -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable
$config = Get-Content -LiteralPath (Join-Path $application $configName) -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable
$targetName = $manifest.runtimeTarget.name
$framework = $config.runtimeOptions.includedFrameworks | Where-Object name -eq 'Microsoft.NETCore.App'
$settingsAssembly = [Reflection.AssemblyName]::GetAssemblyName((Join-Path $application 'XSOverlay.Settings.dll'))
$settingsVersion = $settingsAssembly.Version.ToString(3)
$gameBuild = $settingsAssembly.Version.Build
if (!$targetName.EndsWith("/$rid") -or !$manifest.libraries.Contains("XSOverlay.Settings/$settingsVersion") -or $framework.version -ne $runtimeVersion) {
    throw "Expected matching XSOverlay assemblies and manifest, $rid and .NET $runtimeVersion. Found XSOverlay.Settings $settingsVersion, $targetName and .NET $($framework.version)."
}
if ($manifest.libraries.Contains('XSOverlay.Loader.Runtime/1.0.0') -or $config.runtimeOptions.configProperties.Contains('STARTUP_HOOKS')) {
    throw 'Use a clean XSOverlay installation to build the loader archive.'
}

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
    $nativeHashes[$name] = (Get-FileHash -LiteralPath (Join-Path $application $name)).Hash
    if ($nativeHashes[$name] -ne (Get-FileHash -LiteralPath (Join-Path $runtime $name)).Hash) {
        throw "The XSOverlay runtime differs from the matching Microsoft runtime: $name."
    }
}

$build = Join-Path $work 'build'
$project = Join-Path $repo "Runtimes/NET/$hook/$hook.csproj"
& dotnet build $project -c Release -p:XSOverlayCoreCLR=true -p:GeneratePackageOnBuild=false "-p:BuildDir=$build" | Out-Host
if ($LASTEXITCODE -ne 0) { throw "The loader build failed ($LASTEXITCODE)." }

$stage = Join-Path $work 'overlay'
$stageApp = Join-Path $stage 'Modules/ApplicationCore'
$stageCore = Join-Path $stageApp 'BepInEx/core'
$licenses = Join-Path $stageApp 'BepInEx/licenses'
$null = New-Item -ItemType Directory -Force -Path $stageCore, $licenses
Get-ChildItem -LiteralPath (Join-Path $build 'NET.CoreCLR/net10.0') -File -Filter '*.dll' | Copy-Item -Destination $stageCore
foreach ($name in "$hook.dll", 'BepInEx.Core.dll', 'BepInEx.NET.Common.dll', '0Harmony.dll') {
    if (!(Test-Path -LiteralPath (Join-Path $stageCore $name) -PathType Leaf)) { throw "The loader build is missing $name." }
}
@{ runtime = $runtimeVersion; files = $nativeHashes } |
    ConvertTo-Json -Depth 4 -Compress |
    Set-Content -LiteralPath (Join-Path $stageCore 'XSOverlayCompatibility.json') -Encoding UTF8
Copy-Item -LiteralPath (Join-Path $repo 'LICENSE') -Destination (Join-Path $licenses 'BepInEx-LICENSE.txt')
Copy-Item -LiteralPath (Join-Path $runtimeRoot 'LICENSE.txt') -Destination (Join-Path $licenses 'dotnet-LICENSE.txt')
Copy-Item -LiteralPath (Join-Path $runtimeRoot 'ThirdPartyNotices.txt') -Destination (Join-Path $licenses 'dotnet-ThirdPartyNotices.txt')

$runtimeFiles = @(
    'System.Private.CoreLib.dll', 'System.Runtime.dll', 'netstandard.dll', 'mscorlib.dll', 'System.Runtime.Loader.dll',
    'System.Reflection.Primitives.dll', 'System.Reflection.Metadata.dll', 'System.Threading.dll', 'System.Threading.Thread.dll', 'System.Text.RegularExpressions.dll',
    'System.Reflection.Emit.dll', 'System.Reflection.Emit.ILGeneration.dll', 'System.Reflection.Emit.Lightweight.dll',
    'System.Collections.Concurrent.dll', 'System.Diagnostics.StackTrace.dll', 'System.Runtime.InteropServices.dll',
    'System.Linq.dll', 'System.Diagnostics.Process.dll', 'System.Net.Requests.dll', 'System.Net.Primitives.dll',
    'System.Text.Json.dll', 'System.Collections.dll', 'System.Memory.dll', 'System.Numerics.Vectors.dll',
    'System.Console.dll', 'System.Diagnostics.TraceSource.dll', 'System.Security.Cryptography.dll', 'System.Runtime.Intrinsics.dll'
)
$additionalAssemblies = [ordered]@{}
foreach ($name in $runtimeFiles) {
    Copy-Item -LiteralPath (Join-Path $runtime $name) -Destination $stageApp
    if (!(Test-Path -LiteralPath (Join-Path $application $name))) { $additionalAssemblies[$name] = @{} }
}
# The default load context locates this hook through the application manifest.
$additionalAssemblies["$hook.dll"] = @{ localPath = "BepInEx/core/$hook.dll" }
$target = $manifest.targets[$targetName]
$target['XSOverlay.Loader.Runtime/1.0.0'] = @{ runtime = $additionalAssemblies }
$target['XSOverlay.App/1.0.0'].dependencies['XSOverlay.Loader.Runtime'] = '1.0.0'
$manifest.libraries['XSOverlay.Loader.Runtime/1.0.0'] = @{ type = 'project'; serviceable = $false; sha512 = '' }
$config.runtimeOptions.configProperties['System.StartupHookProvider.IsSupported'] = $true
$config.runtimeOptions.configProperties['STARTUP_HOOKS'] = $hook
$manifest | ConvertTo-Json -Depth 24 | Set-Content -LiteralPath (Join-Path $stageApp $manifestName) -Encoding UTF8
$config | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $stageApp $configName) -Encoding UTF8

$output = (New-Item -ItemType Directory -Force -Path $OutputDirectory).FullName
$name = "BepInEx-XSOverlay-$Version-Build$gameBuild-$rid.zip"
$pending = Join-Path $work $name
[IO.Compression.ZipFile]::CreateFromDirectory($stage, $pending, [IO.Compression.CompressionLevel]::Optimal, $false)
$archive = Join-Path $output $name
[IO.File]::Move($pending, $archive, $true)
Get-Item -LiteralPath $archive
