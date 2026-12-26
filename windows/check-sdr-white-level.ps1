<#
.SYNOPSIS
  Reports the current Windows SDR white level for each active display path.

.DESCRIPTION
  Uses QueryDisplayConfig and DisplayConfigGetDeviceInfo to read the SDR white
  level for every active display path. Each display is reported, including
  displays for which Windows cannot return an SDR white level. The script is
  read-only and does not change HDR, brightness, color profile, or topology.

  Windows expresses SDR white as an 80-nit multiplier scaled by 1000. The report
  also shows an estimated Windows Settings slider position. That slider mapping
  is an empirical convenience, not a documented Windows API contract.

.EXAMPLE
  .\check-sdr-white-level.ps1

  Prints the monitor name, raw SDR white level, calculated nits, and slider
  estimate for each active display path. If the white-level query fails, prints
  the monitor name and the Windows error code.

.OUTPUTS
  Writes a formatted report to the host.
#>

# requires -Version 5.1
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$source = @"
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace DsrServer.Windows
{
  public static class DisplayConfigSdrWhiteLevelReport
  {
    private const uint QDC_ONLY_ACTIVE_PATHS = 0x00000002;
    private const uint DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME = 2;
    private const uint DISPLAYCONFIG_DEVICE_INFO_GET_SDR_WHITE_LEVEL = 11;
    private const int ERROR_INSUFFICIENT_BUFFER = 122;

    [DllImport("user32.dll")]
    private static extern int GetDisplayConfigBufferSizes(
      uint flags,
      out uint numPathArrayElements,
      out uint numModeInfoArrayElements);

    [DllImport("user32.dll")]
    private static extern int QueryDisplayConfig(
      uint flags,
      ref uint numPathArrayElements,
      [In, Out] DISPLAYCONFIG_PATH_INFO[] pathArray,
      ref uint numModeInfoArrayElements,
      [In, Out] DISPLAYCONFIG_MODE_INFO[] modeInfoArray,
      IntPtr topologyId);

    [DllImport("user32.dll")]
    private static extern int DisplayConfigGetDeviceInfo(
      ref DISPLAYCONFIG_SDR_WHITE_LEVEL deviceInfo);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int DisplayConfigGetDeviceInfo(
      ref DISPLAYCONFIG_TARGET_DEVICE_NAME deviceInfo);

    [StructLayout(LayoutKind.Sequential)]
    private struct LUID
    {
      public uint LowPart;
      public int HighPart;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DISPLAYCONFIG_RATIONAL
    {
      public uint Numerator;
      public uint Denominator;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DISPLAYCONFIG_2DREGION
    {
      public uint Cx;
      public uint Cy;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct POINTL
    {
      public int X;
      public int Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RECTL
    {
      public int Left;
      public int Top;
      public int Right;
      public int Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DISPLAYCONFIG_PATH_SOURCE_INFO
    {
      public LUID AdapterId;
      public uint Id;
      public uint ModeInfoIdx;
      public uint StatusFlags;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DISPLAYCONFIG_PATH_TARGET_INFO
    {
      public LUID AdapterId;
      public uint Id;
      public uint ModeInfoIdx;
      public uint OutputTechnology;
      public uint Rotation;
      public uint Scaling;
      public DISPLAYCONFIG_RATIONAL RefreshRate;
      public uint ScanLineOrdering;
      [MarshalAs(UnmanagedType.Bool)]
      public bool TargetAvailable;
      public uint StatusFlags;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DISPLAYCONFIG_PATH_INFO
    {
      public DISPLAYCONFIG_PATH_SOURCE_INFO SourceInfo;
      public DISPLAYCONFIG_PATH_TARGET_INFO TargetInfo;
      public uint Flags;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DISPLAYCONFIG_VIDEO_SIGNAL_INFO
    {
      public ulong PixelRate;
      public DISPLAYCONFIG_RATIONAL HSyncFreq;
      public DISPLAYCONFIG_RATIONAL VSyncFreq;
      public DISPLAYCONFIG_2DREGION ActiveSize;
      public DISPLAYCONFIG_2DREGION TotalSize;
      public uint VideoStandard;
      public uint ScanLineOrdering;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DISPLAYCONFIG_TARGET_MODE
    {
      public DISPLAYCONFIG_VIDEO_SIGNAL_INFO TargetVideoSignalInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DISPLAYCONFIG_SOURCE_MODE
    {
      public uint Width;
      public uint Height;
      public uint PixelFormat;
      public POINTL Position;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DISPLAYCONFIG_DESKTOP_IMAGE_INFO
    {
      public POINTL PathSourceSize;
      public RECTL DesktopImageRegion;
      public RECTL DesktopImageClip;
    }

    [StructLayout(LayoutKind.Explicit)]
    private struct DISPLAYCONFIG_MODE_INFO_UNION
    {
      [FieldOffset(0)]
      public DISPLAYCONFIG_TARGET_MODE TargetMode;
      [FieldOffset(0)]
      public DISPLAYCONFIG_SOURCE_MODE SourceMode;
      [FieldOffset(0)]
      public DISPLAYCONFIG_DESKTOP_IMAGE_INFO DesktopImageInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DISPLAYCONFIG_MODE_INFO
    {
      public uint InfoType;
      public uint Id;
      public LUID AdapterId;
      public DISPLAYCONFIG_MODE_INFO_UNION ModeInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DISPLAYCONFIG_DEVICE_INFO_HEADER
    {
      public uint Type;
      public uint Size;
      public LUID AdapterId;
      public uint Id;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct DISPLAYCONFIG_SDR_WHITE_LEVEL
    {
      public DISPLAYCONFIG_DEVICE_INFO_HEADER Header;
      public uint SdrWhiteLevel;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct DISPLAYCONFIG_TARGET_DEVICE_NAME
    {
      public DISPLAYCONFIG_DEVICE_INFO_HEADER Header;
      public uint Flags;
      public uint OutputTechnology;
      public ushort EdidManufactureId;
      public ushort EdidProductCodeId;
      public uint ConnectorInstance;

      [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]
      public string MonitorFriendlyDeviceName;

      [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
      public string MonitorDevicePath;
    }

    private static void ThrowIfFailed(int errorCode, string operation)
    {
      if (errorCode != 0)
      {
        throw new Win32Exception(errorCode, operation + " failed");
      }
    }

    private static DISPLAYCONFIG_PATH_INFO[] GetActivePaths()
    {
      for (var attempt = 0; attempt < 3; attempt++)
      {
        uint pathCount;
        uint modeCount;
        ThrowIfFailed(
          GetDisplayConfigBufferSizes(
            QDC_ONLY_ACTIVE_PATHS,
            out pathCount,
            out modeCount),
          "GetDisplayConfigBufferSizes");

        var paths = new DISPLAYCONFIG_PATH_INFO[pathCount];
        var modes = new DISPLAYCONFIG_MODE_INFO[modeCount];
        var result = QueryDisplayConfig(
          QDC_ONLY_ACTIVE_PATHS,
          ref pathCount,
          paths,
          ref modeCount,
          modes,
          IntPtr.Zero);

        if (result == ERROR_INSUFFICIENT_BUFFER)
        {
          continue;
        }

        ThrowIfFailed(result, "QueryDisplayConfig");
        if (pathCount != paths.Length)
        {
          Array.Resize(ref paths, (int)pathCount);
        }

        return paths;
      }

      throw new Win32Exception(
        ERROR_INSUFFICIENT_BUFFER,
        "Display topology changed repeatedly while querying active paths");
    }

    private static string GetMonitorName(DISPLAYCONFIG_PATH_TARGET_INFO target)
    {
      var request = new DISPLAYCONFIG_TARGET_DEVICE_NAME();
      request.Header.Type = DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME;
      request.Header.Size =
        (uint)Marshal.SizeOf(typeof(DISPLAYCONFIG_TARGET_DEVICE_NAME));
      request.Header.AdapterId = target.AdapterId;
      request.Header.Id = target.Id;

      var result = DisplayConfigGetDeviceInfo(ref request);
      if (result != 0 || string.IsNullOrWhiteSpace(request.MonitorFriendlyDeviceName))
      {
        return "Generic Monitor";
      }

      return request.MonitorFriendlyDeviceName;
    }

    public static void WriteReport()
    {
      var paths = GetActivePaths();
      if (paths.Length == 0)
      {
        Console.WriteLine("未找到活动显示路径。");
        return;
      }

      foreach (var path in paths)
      {
        var monitorName = GetMonitorName(path.TargetInfo);
        var request = new DISPLAYCONFIG_SDR_WHITE_LEVEL();
        request.Header.Type = DISPLAYCONFIG_DEVICE_INFO_GET_SDR_WHITE_LEVEL;
        request.Header.Size =
          (uint)Marshal.SizeOf(typeof(DISPLAYCONFIG_SDR_WHITE_LEVEL));
        request.Header.AdapterId = path.TargetInfo.AdapterId;
        request.Header.Id = path.TargetInfo.Id;

        Console.WriteLine();
        Console.WriteLine("============== SDR 白值检测 ==============");
        Console.WriteLine("显示器名称: " + monitorName);
        Console.WriteLine("显示器 ID: " + request.Header.Id);

        var result = DisplayConfigGetDeviceInfo(ref request);
        if (result != 0)
        {
          Console.WriteLine(
            "当前显示器不支持 SDR 白值查询，Win32 错误码: " + result);
          Console.WriteLine("==========================================");
          continue;
        }

        // Microsoft documents SdrWhiteLevel as an 80-nit multiplier
        // scaled by 1000.
        var nits = request.SdrWhiteLevel / 1000.0 * 80.0;
        var sliderEstimate =
          Math.Max(0.0, (request.SdrWhiteLevel - 1000.0) / 50.0);
        var reference203Slider =
          Math.Max(0.0, (203.0 / 80.0 * 1000.0 - 1000.0) / 50.0);

        Console.WriteLine("当前系统 SDR 白值: " + request.SdrWhiteLevel);
        Console.WriteLine(
          "当前 SDR 参考亮度: " + nits.ToString("0.0") + " nits");
        Console.WriteLine(
          "Windows 设置滑块估值: " + Math.Round(sliderEstimate));
        Console.WriteLine(
          "203 nits 参考目标的滑块估值: " +
          Math.Round(reference203Slider));
        Console.WriteLine("==========================================");
      }

      Console.WriteLine();
      Console.WriteLine(
        "显示所有活动显示器；滑块数值是经验换算，Windows API 只保证原始白值与 nits 的换算");
    }
  }
}
"@

$typeName = 'DsrServer.Windows.DisplayConfigSdrWhiteLevelReport'
if (-not ($typeName -as [type])) {
  Add-Type -TypeDefinition $source -Language CSharp -ErrorAction Stop
}

[DsrServer.Windows.DisplayConfigSdrWhiteLevelReport]::WriteReport()
