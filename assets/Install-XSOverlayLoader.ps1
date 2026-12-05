#requires -Version 5.1
[CmdletBinding()]
param([string]$GameDirectory)

$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -ne 'Desktop') { throw 'Start Install-XSOverlayLoader.bat to use Windows PowerShell.' }
$applicationPath = 'Modules/ApplicationCore'
$payload = Join-Path $PSScriptRoot '.BepInEx-XSOverlay-Payload'

function Test-XSOverlayDirectory([string]$Path) {
    return $Path -and (Test-Path -LiteralPath (Join-Path $Path "$applicationPath/XSOverlay.exe") -PathType Leaf)
}

if (!$GameDirectory -and (Test-XSOverlayDirectory $PSScriptRoot)) {
    $GameDirectory = $PSScriptRoot
}
if (!$GameDirectory) {
    foreach ($registryKey in @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 1173510',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 1173510',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 1173510'
    )) {
        $registeredDirectory = (Get-ItemProperty -LiteralPath $registryKey -Name InstallLocation -ErrorAction SilentlyContinue).InstallLocation
        if (Test-XSOverlayDirectory $registeredDirectory) {
            $GameDirectory = $registeredDirectory
            break
        }
    }
}
if (!$GameDirectory) {
    Add-Type -AssemblyName System.Windows.Forms
    $picker = [System.Windows.Forms.FolderBrowserDialog]::new()
    $picker.Description = 'Select the XSOverlay Steam installation folder.'
    $picker.ShowNewFolderButton = $false
    try {
        if ($picker.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { exit 2 }
        $GameDirectory = $picker.SelectedPath
    }
    finally {
        $picker.Dispose()
    }
}

if (!(Test-XSOverlayDirectory $GameDirectory)) {
    throw 'Select the XSOverlay Steam installation root.'
}
$game = (Resolve-Path -LiteralPath $GameDirectory).Path
$application = Join-Path $game $applicationPath
Write-Output "XSOverlay installation: $game"

function Assert-GameStopped {
    if (Get-Process -Name XSOverlay, 'XSOverlay Process Manager' -ErrorAction SilentlyContinue) {
        throw 'Exit XSOverlay in Steam before installing the loader.'
    }
}

function Copy-CompleteFile([string]$Source, [string]$Destination) {
    $directory = [IO.Path]::GetDirectoryName($Destination)
    $null = [IO.Directory]::CreateDirectory($directory)
    $temporary = Join-Path $directory ('.bepinex-' + [Guid]::NewGuid().ToString('N'))
    try {
        [IO.File]::Copy($Source, $temporary)
        if ([IO.File]::Exists($Destination)) {
            [IO.File]::Replace($temporary, $Destination, [System.Management.Automation.Language.NullString]::Value)
        }
        else {
            [IO.File]::Move($temporary, $Destination)
        }
    }
    finally {
        [IO.File]::Delete($temporary)
    }
}

function Get-JsonObject([Collections.IDictionary]$Parent, [string]$Name) {
    if ($null -eq $Parent[$Name]) { $Parent[$Name] = [ordered]@{} }
    return $Parent[$Name]
}

function Get-FileDigest([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    $sha256 = [Security.Cryptography.SHA256]::Create()
    try {
        return [BitConverter]::ToString($sha256.ComputeHash($stream)).Replace('-', '')
    }
    finally {
        $sha256.Dispose()
        $stream.Dispose()
    }
}

Assert-GameStopped
Add-Type -AssemblyName System.Web.Extensions
$json = [System.Web.Script.Serialization.JavaScriptSerializer]::new()
$json.MaxJsonLength = [int]::MaxValue
$compatibilityPath = Join-Path $payload 'BepInEx/core/XSOverlayCompatibility.json'
$compatibility = $json.DeserializeObject((Get-Content -LiteralPath $compatibilityPath -Raw -Encoding UTF8))
$manifestName = 'XSOverlay.App.deps.json'
$configName = 'XSOverlay.App.runtimeconfig.json'
$manifestPath = Join-Path $application $manifestName
$configPath = Join-Path $application $configName
$originalManifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8
$originalConfig = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8
$manifest = $json.DeserializeObject($originalManifest)
$config = $json.DeserializeObject($originalConfig)
$targetName = [string]$manifest.runtimeTarget.name
$runtime = ($config.runtimeOptions.includedFrameworks | Where-Object name -eq 'Microsoft.NETCore.App').version
if (!$targetName.EndsWith("/$($compatibility.platform)") -or $runtime -ne $compatibility.runtime) {
    throw "This loader requires $($compatibility.platform) and .NET $($compatibility.runtime). Detected $targetName and .NET $runtime."
}
foreach ($file in $compatibility.files.GetEnumerator()) {
    if ((Get-FileDigest (Join-Path $application $file.Key)) -ne $file.Value) {
        throw "The XSOverlay .NET runtime does not match the loader package: $($file.Key)."
    }
}

$settingsVersion = [Reflection.AssemblyName]::GetAssemblyName((Join-Path $application 'XSOverlay.Settings.dll')).Version
if (!$manifest.libraries.ContainsKey("XSOverlay.Settings/$($settingsVersion.ToString(3))")) {
    throw 'XSOverlay.Settings.dll does not match the application dependency manifest.'
}
if ($settingsVersion.Build -ne $compatibility.verifiedBuild) {
    Write-Warning "XSOverlay build $($settingsVersion.Build) is unverified. This loader was tested on Beta $($compatibility.verifiedBuild)."
}

$hook = $compatibility.hook
$hookPath = "BepInEx/core/$hook.dll"
if ($hook -notmatch '^[A-Za-z0-9.]+$' -or !(Test-Path -LiteralPath (Join-Path $payload $hookPath) -PathType Leaf)) {
    throw 'The loader package is missing its startup hook.'
}
$target = $manifest.targets[$targetName]
$appLibraries = @($target.Keys | Where-Object { $_ -like 'XSOverlay.App/*' })
if ($appLibraries.Count -ne 1) { throw 'Could not identify XSOverlay.App in its active dependency target.' }
$loaderName = 'XSOverlay.Loader.Runtime'
$loaderVersion = '1.0.0'
$loaderKey = "$loaderName/$loaderVersion"
$app = $target[$appLibraries[0]]
$manifestBefore = $json.Serialize($manifest)
$configBefore = $json.Serialize($config)
$declared = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($entry in $target.Values) {
    foreach ($asset in $entry.runtime.Keys) { $null = $declared.Add([IO.Path]::GetFileName($asset)) }
}

$sources = [ordered]@{}
$loaderAssets = Get-JsonObject (Get-JsonObject $target $loaderKey) 'runtime'
foreach ($file in Get-ChildItem -LiteralPath $payload -File -Filter '*.dll') {
    $sources[$file.Name] = $file.FullName
    if (!$declared.Contains($file.Name)) { $loaderAssets[$file.Name] = @{} }
}
foreach ($folder in 'core', 'licenses', 'plugins') {
    $payloadFolder = Join-Path $payload "BepInEx/$folder"
    if (Test-Path -LiteralPath $payloadFolder -PathType Container) {
        foreach ($file in Get-ChildItem -LiteralPath $payloadFolder -File -Recurse) {
            $relative = $file.FullName.Substring($payload.Length + 1)
            $sources[$relative] = $file.FullName
        }
    }
}
$hookAsset = Get-JsonObject $loaderAssets "$hook.dll"
$hookAsset.localPath = $hookPath
$appDependencies = Get-JsonObject $app 'dependencies'
$appDependencies[$loaderName] = $loaderVersion
if (!$manifest.libraries.ContainsKey($loaderKey)) {
    $manifest.libraries[$loaderKey] = [ordered]@{ type = 'project'; serviceable = $false; sha512 = '' }
}
$configProperties = Get-JsonObject $config.runtimeOptions 'configProperties'
$configProperties['System.StartupHookProvider.IsSupported'] = $true
$hooks = $configProperties['STARTUP_HOOKS']
$separator = [IO.Path]::PathSeparator
if ($null -ne $hooks -and $hooks -isnot [string]) { throw 'STARTUP_HOOKS must be a string.' }
if (!$hooks) {
    $configProperties['STARTUP_HOOKS'] = $hook
}
elseif ($hooks.Split($separator) -notcontains $hook) {
    $configProperties['STARTUP_HOOKS'] = "$hooks$separator$hook"
}

$backupRoot = Join-Path $application 'BepInEx/XSOverlayLoaderBackup'
$null = [IO.Directory]::CreateDirectory($backupRoot)
$lock = [IO.File]::Open((Join-Path $backupRoot 'install.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
try {
    $backup = Join-Path $backupRoot ([Guid]::NewGuid().ToString('N'))
    $manifestAfter = $json.Serialize($manifest)
    $configAfter = $json.Serialize($config)
    foreach ($change in @(@{ name = $manifestName; before = $manifestBefore; after = $manifestAfter }, @{ name = $configName; before = $configBefore; after = $configAfter })) {
        if ($change.before -ceq $change.after) { continue }
        $source = Join-Path $backup "updated/$($change.name)"
        $null = [IO.Directory]::CreateDirectory((Split-Path -Parent $source))
        [IO.File]::WriteAllText($source, $change.after, [Text.UTF8Encoding]::new($false))
        $sources[$change.name] = $source
    }
    $changed = @(foreach ($relative in $sources.Keys) {
        $destination = Join-Path $application $relative
        $exists = Test-Path -LiteralPath $destination -PathType Leaf
        if ($exists -and (Get-FileDigest $destination) -eq (Get-FileDigest $sources[$relative])) { continue }
        if ($exists) { Copy-CompleteFile $destination (Join-Path $backup "originals/$relative") }
        @{ path = $relative; added = !$exists }
    })
    if ($changed.Count -eq 0) { Write-Output 'The loader files are already installed.'; return }

    $null = [IO.Directory]::CreateDirectory($backup)
    [IO.File]::WriteAllText((Join-Path $backup 'files.json'), $json.Serialize(@{ files = $changed }), [Text.UTF8Encoding]::new($false))
    Assert-GameStopped
    if ((Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8) -cne $originalManifest -or
        (Get-Content -LiteralPath $configPath -Raw -Encoding UTF8) -cne $originalConfig) {
        throw 'XSOverlay configuration changed during installation. Run the installer again when the update is finished.'
    }
    $completed = [Collections.Generic.List[hashtable]]::new()
    try {
        foreach ($file in $changed) {
            Copy-CompleteFile $sources[$file.path] (Join-Path $application $file.path)
            $completed.Add($file)
        }
    }
    catch {
        for ($i = $completed.Count - 1; $i -ge 0; $i--) {
            $file = $completed[$i]
            $destination = Join-Path $application $file.path
            if ($file.added) { [IO.File]::Delete($destination) }
            else { Copy-CompleteFile (Join-Path $backup "originals/$($file.path)") $destination }
        }
        throw
    }
    Write-Output "Installed BepInEx-XSOverlay. Backup and file list: $backup"
}
finally {
    $lock.Dispose()
}
