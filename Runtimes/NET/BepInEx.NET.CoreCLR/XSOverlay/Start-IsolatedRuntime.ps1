[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Directory,
    [string[]]$ApplicationArguments = @()
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath $Directory).Path
$application = Join-Path $root 'Modules/ApplicationCore'
$hook = Join-Path $application 'BepInEx/core/BepInEx.NET.CoreCLR.dll'
if (!(Test-Path -LiteralPath $hook -PathType Leaf)) {
    throw 'The isolated XSOverlay runtime does not contain the BepInEx startup hook.'
}

$start = [Diagnostics.ProcessStartInfo]::new((Join-Path $application 'XSOverlay.exe'))
$start.WorkingDirectory = $application
$start.UseShellExecute = $false
$start.Environment['DOTNET_STARTUP_HOOKS'] = $hook
$start.ArgumentList.Add('--data-dir')
$start.ArgumentList.Add((Join-Path $root 'UserData'))
foreach ($argument in $ApplicationArguments) {
    $start.ArgumentList.Add($argument)
}
$process = [Diagnostics.Process]::Start($start)
try {
    $process.WaitForExit()
    exit $process.ExitCode
}
finally {
    $process.Dispose()
}
