& "$env:SystemRoot\System32\DisplaySwitch.exe" /extend
Start-Sleep -Seconds 2

$monitorPhilips = Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID |
    Where-Object {
        $nome = if ($_.UserFriendlyName) { (-join [char[]]$_.UserFriendlyName).Trim([char]0) } else { "" }
        $nome -like "*PHILIPS*"
    } |
    Select-Object -First 1

if (-not $monitorPhilips) {
    throw "Monitor PHILIPS nao encontrado pelo EDID."
}

$idPhilips = ($monitorPhilips.InstanceName -split "\\")[1]

Add-Type @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class DisplayDeskFull {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public ushort dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
        public uint dmFields;
        public int dmPositionX, dmPositionY;
        public uint dmDisplayOrientation, dmDisplayFixedOutput;
        public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public ushort dmLogPixels;
        public uint dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
    public struct DISPLAY_DEVICE {
        public uint cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public uint StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }

    [DllImport("user32.dll", CharSet = CharSet.Ansi)] public static extern bool EnumDisplaySettings(string dev, int mode, ref DEVMODE dm);
    [DllImport("user32.dll", CharSet = CharSet.Ansi)] public static extern bool EnumDisplayDevices(string lpDevice, uint iDevNum, ref DISPLAY_DEVICE lpDisplayDevice, uint dwFlags);
    [DllImport("user32.dll", CharSet = CharSet.Ansi)] public static extern int ChangeDisplaySettingsEx(string dev, ref DEVMODE dm, IntPtr hwnd, uint flags, IntPtr param);
    [DllImport("user32.dll", CharSet = CharSet.Ansi)] public static extern int ChangeDisplaySettingsEx(string dev, IntPtr dm, IntPtr hwnd, uint flags, IntPtr param);

    const int ENUM_CURRENT_SETTINGS = -1, ENUM_REGISTRY_SETTINGS = -2;
    const uint DM_POSITION = 0x20, DM_PELSWIDTH = 0x80000, DM_PELSHEIGHT = 0x100000;
    const uint CDS_UPDATEREGISTRY = 0x01, CDS_SET_PRIMARY = 0x10, CDS_NORESET = 0x10000000;

    private static bool PegarModo(string dev, out DEVMODE dm) {
        dm = new DEVMODE(); dm.dmSize = (ushort)Marshal.SizeOf(dm);
        if (EnumDisplaySettings(dev, ENUM_CURRENT_SETTINGS, ref dm) && dm.dmPelsWidth > 0) return true;
        dm = new DEVMODE(); dm.dmSize = (ushort)Marshal.SizeOf(dm);
        if (EnumDisplaySettings(dev, ENUM_REGISTRY_SETTINGS, ref dm) && dm.dmPelsWidth > 0) return true;
        dm = new DEVMODE(); dm.dmSize = (ushort)Marshal.SizeOf(dm);
        return EnumDisplaySettings(dev, 0, ref dm) && dm.dmPelsWidth > 0;
    }

    private static List<string> ListarDispositivos() {
        var lista = new List<string>();
        for (uint i = 0; ; i++) {
            var device = new DISPLAY_DEVICE();
            device.cb = (uint)Marshal.SizeOf(device);
            if (!EnumDisplayDevices(null, i, ref device, 0)) break;
            lista.Add(device.DeviceName);
        }
        return lista;
    }

    public static string EncontrarPorIdMonitor(string idMonitor) {
        foreach (string adapter in ListarDispositivos()) {
            for (uint i = 0; ; i++) {
                var monitor = new DISPLAY_DEVICE();
                monitor.cb = (uint)Marshal.SizeOf(monitor);
                if (!EnumDisplayDevices(adapter, i, ref monitor, 1)) break;
                if ((monitor.StateFlags & 1) != 0 &&
                    (monitor.DeviceID ?? "").IndexOf(idMonitor, StringComparison.OrdinalIgnoreCase) >= 0)
                    return adapter;
            }
        }
        return null;
    }

    public static void AbrirMesa(string idMonitorTV) {
        string tv = EncontrarPorIdMonitor(idMonitorTV);
        if (tv == null) return;
        int x = 0;
        bool temPrincipal = false;
        foreach (string dispositivo in ListarDispositivos()) {
            if (string.Equals(dispositivo, tv, StringComparison.OrdinalIgnoreCase)) continue;
            DEVMODE dm;
            if (!PegarModo(dispositivo, out dm)) continue;
            dm.dmPositionX = x; dm.dmPositionY = 0;
            dm.dmFields = DM_POSITION | DM_PELSWIDTH | DM_PELSHEIGHT;
            uint flags = CDS_UPDATEREGISTRY | CDS_NORESET;
            if (!temPrincipal) { flags |= CDS_SET_PRIMARY; temPrincipal = true; }
            ChangeDisplaySettingsEx(dispositivo, ref dm, IntPtr.Zero, flags, IntPtr.Zero);
            x += (int)dm.dmPelsWidth;
        }
        if (!temPrincipal) throw new InvalidOperationException("Nenhum monitor disponivel para ser o principal.");
        ChangeDisplaySettingsEx(null, IntPtr.Zero, IntPtr.Zero, 0, IntPtr.Zero);

        var off = new DEVMODE();
        off.dmSize = (ushort)Marshal.SizeOf(off);
        off.dmFields = DM_POSITION | DM_PELSWIDTH | DM_PELSHEIGHT;
        ChangeDisplaySettingsEx(tv, ref off, IntPtr.Zero, CDS_UPDATEREGISTRY, IntPtr.Zero);
    }
}
"@

[DisplayDeskFull]::AbrirMesa($idPhilips)
