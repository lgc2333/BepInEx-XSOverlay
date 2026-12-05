#requires -Version 7
[CmdletBinding(DefaultParameterSetName = 'Install')]
param(
    [Parameter(Mandatory)][string]$GameDirectory,
    [Parameter(Mandatory, ParameterSetName = 'Install')][string]$RuntimeDirectory,
    [Parameter(Mandatory, ParameterSetName = 'Install')][string]$LoaderDirectory,
    [Parameter(Mandatory, ParameterSetName = 'Restore')][switch]$Restore
)

$ErrorActionPreference = 'Stop'
$game = (Resolve-Path -LiteralPath $GameDirectory).Path
$application = Join-Path $game 'Modules/ApplicationCore'
if (!(Test-Path -LiteralPath (Join-Path $application 'XSOverlay.exe') -PathType Leaf)) {
    throw 'Select the XSOverlay Steam installation.'
}
if (Get-Process -Name XSOverlay, 'XSOverlay Process Manager' -ErrorAction SilentlyContinue) {
    throw 'Exit XSOverlay in Steam before changing its loader.'
}

$backupRoot = Join-Path $application 'BepInEx/XSOverlayLoaderBackup'
$journalPath = Join-Path $backupRoot 'active.json'

function Get-FileDigest([string]$Path) {
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        return (Get-FileHash -LiteralPath $Path).Hash
    }
    if (Test-Path -LiteralPath $Path) {
        throw "Expected a file at $Path."
    }
    return $null
}

function Copy-CompleteFile([string]$Source, [string]$Destination) {
    $directory = [IO.Path]::GetDirectoryName($Destination)
    $null = [IO.Directory]::CreateDirectory($directory)
    $temporary = Join-Path $directory ('.bepinex-' + [Guid]::NewGuid().ToString('N'))
    try {
        [IO.File]::Copy($Source, $temporary)
        [IO.File]::Move($temporary, $Destination, $true)
    }
    finally {
        [IO.File]::Delete($temporary)
    }
}

function Restore-LoaderFiles($Journal) {
    if ($Journal.backup -notmatch '^[0-9a-f]{32}$') {
        throw 'The loader backup record is invalid.'
    }
    $originals = Join-Path $backupRoot "$($Journal.backup)/originals"
    foreach ($file in $Journal.files) {
        if ($file.path -notmatch '^(?:BepInEx/core/)?[a-zA-Z0-9._-]+\.(?:dll|json)$') {
            throw 'The loader backup contains an invalid file path.'
        }
        $target = Join-Path $application $file.path
        $current = Get-FileDigest $target
        if ($current -ne $file.installed -and $current -ne $file.original) {
            throw "XSOverlay changed $($file.path) after installation. Run Steam file verification before reinstalling the loader."
        }
        if ($file.original -and (Get-FileDigest (Join-Path $originals $file.path)) -ne $file.original) {
            throw "The original backup for $($file.path) is missing or invalid."
        }
    }
    foreach ($file in $Journal.files) {
        $target = Join-Path $application $file.path
        if ((Get-FileDigest $target) -eq $file.original) { continue }
        if ($file.original) {
            Copy-CompleteFile (Join-Path $originals $file.path) $target
        }
        else {
            [IO.File]::Delete($target)
        }
    }
    [IO.File]::Delete($journalPath)
}

if ($Restore) {
    if (!(Test-Path -LiteralPath $journalPath -PathType Leaf)) {
        Write-Output 'No loader installation to restore.'
        return
    }
    Restore-LoaderFiles (Get-Content -LiteralPath $journalPath -Raw -Encoding UTF8 | ConvertFrom-Json)
    Write-Output 'Restored the original XSOverlay runtime files.'
    return
}

if (Test-Path -LiteralPath $journalPath) {
    throw 'Restore the previous loader installation before installing again.'
}
$runtime = (Resolve-Path -LiteralPath $RuntimeDirectory).Path
$loader = (Resolve-Path -LiteralPath $LoaderDirectory).Path
$manifestName = 'XSOverlay.App.deps.json'
$configName = 'XSOverlay.App.runtimeconfig.json'
$manifest = Get-Content -LiteralPath (Join-Path $application $manifestName) -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable
$config = Get-Content -LiteralPath (Join-Path $application $configName) -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable
$runtimeVersion = ($config.runtimeOptions.includedFrameworks | Where-Object name -eq 'Microsoft.NETCore.App').version
$settings = @($manifest.libraries.Keys | Where-Object { $_ -like 'XSOverlay.Settings/*' }) -join ', '
$targetName = $manifest.runtimeTarget.name
if (!$targetName.EndsWith('/win-x64') -or $settings -ne 'XSOverlay.Settings/1.0.724' -or $runtimeVersion -ne '10.0.10') {
    throw "Unsupported XSOverlay installation ($settings, $targetName, .NET $runtimeVersion). Expected Beta 724, Windows x64, .NET 10.0.10."
}
if ($manifest.libraries.Contains('XSOverlay.Loader.Runtime/1.0.0') -or
    $config.runtimeOptions.configProperties.Contains('STARTUP_HOOKS')) {
    throw 'Restore the original XSOverlay runtime before installing the loader.'
}
foreach ($name in @('coreclr.dll', 'clrjit.dll', 'hostpolicy.dll')) {
    $installed = Get-FileDigest (Join-Path $application $name)
    if (!$installed -or $installed -ne (Get-FileDigest (Join-Path $runtime $name))) {
        throw "The .NET runtime does not match XSOverlay. Mismatched file: $name."
    }
}

$runtimeFiles = @(
    'System.Private.CoreLib.dll', 'System.Runtime.dll', 'netstandard.dll', 'mscorlib.dll', 'System.Runtime.Loader.dll',
    'System.Reflection.Primitives.dll', 'System.Threading.dll', 'System.Threading.Thread.dll', 'System.Text.RegularExpressions.dll',
    'System.Reflection.Emit.dll', 'System.Reflection.Emit.ILGeneration.dll', 'System.Reflection.Emit.Lightweight.dll',
    'System.Collections.Concurrent.dll', 'System.Diagnostics.StackTrace.dll', 'System.Runtime.InteropServices.dll',
    'System.Linq.dll', 'System.Diagnostics.Process.dll', 'System.Net.Requests.dll', 'System.Net.Primitives.dll',
    'System.Text.Json.dll', 'System.Collections.dll', 'System.Memory.dll', 'System.Numerics.Vectors.dll',
    'System.Console.dll', 'System.Diagnostics.TraceSource.dll', 'System.Security.Cryptography.dll', 'System.Runtime.Intrinsics.dll'
)
$sources = [ordered]@{}
$additionalAssemblies = [ordered]@{}
foreach ($name in $runtimeFiles) {
    $sources[$name] = Join-Path $runtime $name
    if (!(Test-Path -LiteralPath $sources[$name] -PathType Leaf)) {
        throw "The matching .NET runtime is incomplete. Missing file: $name."
    }
    if (!(Test-Path -LiteralPath (Join-Path $application $name))) {
        $additionalAssemblies[$name] = @{}
    }
}
$hookName = 'BepInEx/core/BepInEx.NET.CoreCLR.dll'
foreach ($assembly in Get-ChildItem -LiteralPath $loader -File -Filter '*.dll') {
    $sources["BepInEx/core/$($assembly.Name)"] = $assembly.FullName
}
foreach ($required in @($hookName, 'BepInEx/core/BepInEx.Core.dll', 'BepInEx/core/BepInEx.NET.Common.dll', 'BepInEx/core/0Harmony.dll')) {
    if (!$sources.Contains($required)) {
        throw "The XSOverlay CoreCLR build is incomplete. Missing file: $required."
    }
}

$id = [Guid]::NewGuid().ToString('N')
$backup = Join-Path $backupRoot $id
$null = New-Item -Path $backup -ItemType Directory -Force
$target = $manifest.targets[$targetName]
$target['XSOverlay.Loader.Runtime/1.0.0'] = @{ runtime = $additionalAssemblies }
$target['XSOverlay.App/1.0.0'].dependencies['XSOverlay.Loader.Runtime'] = '1.0.0'
$manifest.libraries['XSOverlay.Loader.Runtime/1.0.0'] = @{ type = 'project'; serviceable = $false; sha512 = '' }
$config.runtimeOptions.configProperties['System.StartupHookProvider.IsSupported'] = $true
$config.runtimeOptions.configProperties['STARTUP_HOOKS'] = Join-Path $application $hookName
$sources[$manifestName] = Join-Path $backup $manifestName
$sources[$configName] = Join-Path $backup $configName
$manifest | ConvertTo-Json -Depth 24 | Set-Content -LiteralPath $sources[$manifestName] -Encoding UTF8
$config | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $sources[$configName] -Encoding UTF8

$files = foreach ($name in $sources.Keys) {
    $location = Join-Path $application $name
    $original = Get-FileDigest $location
    if ($original) {
        Copy-CompleteFile $location (Join-Path $backup "originals/$name")
    }
    @{ path = $name; original = $original; installed = Get-FileDigest $sources[$name] }
}
$journal = @{ backup = $id; files = @($files) }
$journalSource = Join-Path $backup 'record.json'
$journal | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $journalSource -Encoding UTF8
Copy-CompleteFile $journalSource $journalPath

try {
    foreach ($file in $files) {
        Copy-CompleteFile $sources[$file.path] (Join-Path $application $file.path)
    }
}
catch {
    Restore-LoaderFiles ([pscustomobject]$journal)
    throw
}
Write-Output "Installed BepInEx into the XSOverlay Steam installation ($settings, $targetName, .NET $runtimeVersion)."
