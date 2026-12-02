using System.Reflection;
using System.Runtime.Loader;
using System.Security.Cryptography;
using System.Text.Json;

internal static class StartupHook
{
    public static void Initialize()
    {
        var target = Environment.GetEnvironmentVariable("CODEX_MUTATION_MODULE");
        var expectedHost = Environment.GetEnvironmentVariable("CODEX_MUTATION_TEST_ASSEMBLY");
        if (string.IsNullOrEmpty(target) || string.IsNullOrEmpty(expectedHost))
            return;

        var seen = new HashSet<Assembly>();
        AppDomain.CurrentDomain.AssemblyLoad += (_, args) => Observe(args.LoadedAssembly);
        foreach (var assembly in AppDomain.CurrentDomain.GetAssemblies())
            Observe(assembly);

        void Observe(Assembly assembly)
        {
            if (!string.Equals(assembly.GetName().Name, target, StringComparison.Ordinal))
                return;
            lock (seen)
            {
                if (!seen.Add(assembly))
                    return;
                var testAssembly = Assembly.GetEntryAssembly()?.Location;
                if (string.IsNullOrEmpty(testAssembly) ||
                    !Path.GetFullPath(testAssembly).Equals(expectedHost, OperatingSystem.IsWindows()
                        ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal))
                    return;
                if (assembly.IsDynamic || string.IsNullOrEmpty(assembly.Location) ||
                    AssemblyLoadContext.GetLoadContext(assembly) != AssemblyLoadContext.Default)
                {
                    Console.Error.WriteLine($"MUTATION-MODULE-ERROR {Environment.ProcessId}");
                    return;
                }

                try
                {
                    using var stream = File.OpenRead(assembly.Location);
                    var observation = new
                    {
                        pid = Environment.ProcessId,
                        assemblyName = target,
                        path = Path.GetFullPath(assembly.Location).Replace('\\', '/'),
                        sha256 = Convert.ToHexStringLower(SHA256.HashData(stream)),
                        mvid = assembly.ManifestModule.ModuleVersionId,
                    };
                    Console.WriteLine("MUTATION-MODULE " + JsonSerializer.Serialize(observation));
                }
                catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
                {
                    Console.Error.WriteLine($"MUTATION-MODULE-ERROR {Environment.ProcessId}");
                }
            }
        }
    }
}
