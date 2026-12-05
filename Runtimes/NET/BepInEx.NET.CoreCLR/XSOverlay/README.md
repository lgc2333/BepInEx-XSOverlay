# XSOverlay Exodus on Windows

This profile supports Beta 724 x64. Install the .NET 10 SDK and extract the official
.NET 10.0.10 Windows x64 runtime archive.

From the fork root, build the loader:

```powershell
dotnet build Runtimes/NET/BepInEx.NET.CoreCLR -c Release -p:XSOverlayCoreCLR=true -p:GeneratePackageOnBuild=false -p:BuildDir="$PWD/bin"
```

Run `New-IsolatedRuntime.ps1` with the Steam installation as `GameDirectory`, the
extracted archive's `shared/Microsoft.NETCore.App/10.0.10` as `RuntimeDirectory`,
and `bin/NET.CoreCLR/net10.0` as `LoaderDirectory`. Set `Destination` to a new directory.

Place standard BepInEx 6 CoreCLR plugins in the new directory under
`Modules/ApplicationCore/BepInEx/plugins`.
Start the copy with `Start-IsolatedRuntime.ps1 -Directory <destination>`.
Check `Modules/ApplicationCore/BepInEx/LogOutput.log` for plugin status.

The isolated copy uses its own user data directory. Launch XSOverlay through Steam
to use the original installation.
