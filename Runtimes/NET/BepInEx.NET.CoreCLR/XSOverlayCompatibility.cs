#if XSOVERLAY_CORECLR
using System;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.Json;

namespace BepInEx.NET.CoreCLR;

internal static class XSOverlayCompatibility
{
    internal static bool Check(string gameDirectory, string coreDirectory)
    {
        var detected = $".NET {Environment.Version}";
        try
        {
            var settings = AssemblyName.GetAssemblyName(Path.Combine(gameDirectory, "XSOverlay.Settings.dll")).Version.ToString(3);
            detected = $"XSOverlay.Settings {settings}, {detected}";
            using var dependencies = JsonDocument.Parse(File.ReadAllText(Path.Combine(gameDirectory, "XSOverlay.App.deps.json")));
            var libraries = dependencies.RootElement.GetProperty("libraries");
            if (!libraries.TryGetProperty($"XSOverlay.Settings/{settings}", out _))
                throw new InvalidDataException("XSOverlay.Settings.dll does not match the application dependency manifest.");

            using var manifest = JsonDocument.Parse(File.ReadAllText(Path.Combine(coreDirectory, "XSOverlayCompatibility.json")));
            var expected = manifest.RootElement;
            var runtime = Version.Parse(expected.GetProperty("runtime").GetString());
            if (Environment.Version != runtime)
                throw new InvalidDataException($"Expected .NET {runtime}.");

            foreach (var file in expected.GetProperty("files").EnumerateObject())
            {
                using var stream = File.OpenRead(Path.Combine(gameDirectory, file.Name));
                var hash = Convert.ToHexString(SHA256.HashData(stream));
                if (!hash.Equals(file.Value.GetString(), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"{file.Name} has unexpected SHA-256 {hash}.");
            }
            return true;
        }
        catch (Exception error) when (error is IOException or InvalidDataException or UnauthorizedAccessException or BadImageFormatException or
                                      JsonException or InvalidOperationException or System.Collections.Generic.KeyNotFoundException or
                                      ArgumentException or FormatException or OverflowException)
        {
            var message = $"BepInEx-XSOverlay did not start. Detected {detected}. {error.Message}";
            Console.Error.WriteLine(message);
            try
            {
                File.WriteAllText(Path.Combine(coreDirectory, "..", "XSOverlayCompatibility.log"), message + Environment.NewLine);
            }
            catch (Exception logError) when (logError is IOException or UnauthorizedAccessException)
            {
                Console.Error.WriteLine(logError.Message);
            }
            return false;
        }
    }
}
#endif
