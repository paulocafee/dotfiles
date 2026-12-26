$ErrorActionPreference = 'Stop'
trap {
    $mensagem = "Nao foi possivel ativar o modo Big Picture.`n`n$($_.Exception.Message)"
    $null = (New-Object -ComObject WScript.Shell).Popup($mensagem, 0, "Stream Deck - Big Picture", 16)
    exit 1
}

Add-Type @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class PhilipsDisplay {
    [StructLayout(LayoutKind.Sequential)] public struct Luid { public uint low; public int high; }
    [StructLayout(LayoutKind.Sequential)] public struct Source {
        public Luid adapter;
        public uint id, mode, flags;
    }
    [StructLayout(LayoutKind.Sequential)] public struct Target {
        public Luid adapter;
        public uint id, mode, technology, rotation, scaling, numerator, denominator, scan, available, flags;
    }
    [StructLayout(LayoutKind.Sequential)] public struct Path {
        public Source source;
        public Target target;
        public uint flags;
    }
    [StructLayout(LayoutKind.Sequential, Size = 64)] public struct Mode { }
    [StructLayout(LayoutKind.Sequential)] public struct Header {
        public uint type, size;
        public Luid adapter;
        public uint id;
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct TargetName {
        public Header header;
        public uint flags, technology;
        public ushort manufacturer, product;
        public uint connector;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string friendly;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string path;
    }

    [DllImport("user32.dll")] private static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);
    [DllImport("user32.dll")] private static extern int QueryDisplayConfig(uint flags, ref uint pathCount, [Out] Path[] paths, ref uint modeCount, [Out] Mode[] modes, IntPtr topology);
    [DllImport("user32.dll")] private static extern int DisplayConfigGetDeviceInfo(ref TargetName name);
    [DllImport("user32.dll")] private static extern int SetDisplayConfig(uint pathCount, [In] Path[] paths, uint modeCount, [In] Mode[] modes, uint flags);

    private const uint QDC_ALL_PATHS = 1, QDC_ONLY_ACTIVE_PATHS = 2;
    private const uint SDC_USE_SUPPLIED_DISPLAY_CONFIG = 0x20, SDC_VALIDATE = 0x40;
    private const uint SDC_APPLY = 0x80, SDC_SAVE_TO_DATABASE = 0x200, SDC_ALLOW_CHANGES = 0x400;
    private const uint DISPLAYCONFIG_PATH_ACTIVE = 1, INVALID_MODE = 0xffffffff;

    private static Path[] Consultar(uint flags) {
        for (int attempt = 0; attempt < 3; attempt++) {
            uint pathCount, modeCount;
            int result = GetDisplayConfigBufferSizes(flags, out pathCount, out modeCount);
            if (result != 0) throw new InvalidOperationException("Falha ao consultar monitores. Codigo: " + result);
            var paths = new Path[pathCount];
            var modes = new Mode[modeCount];
            result = QueryDisplayConfig(flags, ref pathCount, paths, ref modeCount, modes, IntPtr.Zero);
            if (result == 122) continue;
            if (result != 0) throw new InvalidOperationException("Falha ao ler monitores. Codigo: " + result);
            Array.Resize(ref paths, (int)pathCount);
            return paths;
        }
        throw new InvalidOperationException("A configuracao dos monitores mudou durante a consulta.");
    }

    private static string Identificador(Path path) {
        var name = new TargetName();
        name.header.type = 2;
        name.header.size = (uint)Marshal.SizeOf(name);
        name.header.adapter = path.target.adapter;
        name.header.id = path.target.id;
        int result = DisplayConfigGetDeviceInfo(ref name);
        if (result != 0) throw new InvalidOperationException("Falha ao identificar monitor. Codigo: " + result);
        return name.path ?? "";
    }

    public static void AtivarApenasTV(string idMonitor) {
        var candidatos = new List<Path>();
        string dispositivo = null;
        string busca = "#" + idMonitor + "#";
        foreach (var path in Consultar(QDC_ALL_PATHS)) {
            if (path.target.available == 0) continue;
            string identificador = Identificador(path);
            if (identificador.IndexOf(busca, StringComparison.OrdinalIgnoreCase) < 0) continue;
            if (dispositivo != null && !string.Equals(dispositivo, identificador, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("Mais de uma TV corresponde ao identificador " + idMonitor + ".");
            dispositivo = identificador;
            candidatos.Add(path);
        }
        if (candidatos.Count == 0)
            throw new InvalidOperationException("A TV Philips nao foi encontrada entre os monitores conectados.");

        int ultimoResultado = 0;
        foreach (var candidato in candidatos) {
            var path = candidato;
            path.flags |= DISPLAYCONFIG_PATH_ACTIVE;
            path.source.mode = INVALID_MODE;
            path.target.mode = INVALID_MODE;
            var paths = new[] { path };
            uint flags = SDC_USE_SUPPLIED_DISPLAY_CONFIG | SDC_ALLOW_CHANGES;
            ultimoResultado = SetDisplayConfig(1, paths, 0, null, flags | SDC_VALIDATE);
            if (ultimoResultado != 0) continue;
            ultimoResultado = SetDisplayConfig(1, paths, 0, null, flags | SDC_APPLY | SDC_SAVE_TO_DATABASE);
            if (ultimoResultado != 0)
                throw new InvalidOperationException("Falha ao aplicar o modo TV. Codigo: " + ultimoResultado);
            return;
        }
        throw new InvalidOperationException("Nenhum modo de video para a TV foi validado. Codigo: " + ultimoResultado);
    }

    public static bool SomenteTVAtiva(string idMonitor) {
        var paths = Consultar(QDC_ONLY_ACTIVE_PATHS);
        return paths.Length == 1 &&
            Identificador(paths[0]).IndexOf("#" + idMonitor + "#", StringComparison.OrdinalIgnoreCase) >= 0;
    }
}
"@

$monitores = @(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID |
    Where-Object {
        $nome = if ($_.UserFriendlyName) { (-join [char[]]$_.UserFriendlyName).Trim([char]0) } else { "" }
        $nome -like "*PHILIPS*"
    })
if ($monitores.Count -ne 1) {
    throw "Nao foi possivel identificar uma unica TV Philips pelo EDID."
}
$idPhilips = ($monitores[0].InstanceName -split "\\")[1]
if (-not $idPhilips) {
    throw "Identificador EDID da TV Philips invalido."
}

[PhilipsDisplay]::AtivarApenasTV($idPhilips)
$limite = [Diagnostics.Stopwatch]::StartNew()
do {
    Start-Sleep -Seconds 1
    $somenteTV = [PhilipsDisplay]::SomenteTVAtiva($idPhilips)
} while (-not $somenteTV -and $limite.Elapsed.TotalSeconds -lt 10)
if (-not $somenteTV) {
    throw "Nao foi possivel confirmar que somente a TV Philips esta ativa."
}
