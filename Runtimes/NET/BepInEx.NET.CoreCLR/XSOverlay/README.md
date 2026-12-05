# XSOverlay Exodus on Windows

This profile supports Beta 724 x64. Install the .NET 10 SDK and extract the official
.NET 10.0.10 Windows x64 runtime archive.

From the fork root, build the loader:

```powershell
dotnet build Runtimes/NET/BepInEx.NET.CoreCLR -c Release -p:XSOverlayCoreCLR=true -p:GeneratePackageOnBuild=false -p:BuildDir="$PWD/bin"
```

Exit XSOverlay in Steam. Run `Install-XSOverlayLoader.ps1` with the Steam installation
as `GameDirectory`, the extracted archive's `shared/Microsoft.NETCore.App/10.0.10`
as `RuntimeDirectory`, and `bin/NET.CoreCLR/net10.0` as `LoaderDirectory`.

Place standard BepInEx 6 CoreCLR plugins under
`Modules/ApplicationCore/BepInEx/plugins`.
Start XSOverlay from Steam.
Check `Modules/ApplicationCore/BepInEx/LogOutput.log` for plugin status.

To verify plugin discovery, build `ExamplePlugin` with `dotnet build -c Release`.
Copy `ExamplePlugin/bin/Release/net10.0/ExamplePlugin.dll` to `BepInEx/plugins`
inside `Modules/ApplicationCore`. The example writes a message to the loader log.

To restore the original runtime, exit XSOverlay and run
`Install-XSOverlayLoader.ps1 -GameDirectory <installation> -Restore`.
The script keeps the original files in `Modules/ApplicationCore/BepInEx/XSOverlayLoaderBackup`.
