using BepInEx.NET.Common;

namespace BepInEx.Examples.CoreCLR;

[BepInPlugin("bepinex.xsoverlay.example", "XSOverlay Loader Example", "1.0.0")]
public sealed class Plugin : BasePlugin
{
    public override void Load() => Log.LogInfo("The example CoreCLR plugin has loaded.");
}
