# BrightGauge-helper.ps1
#
# Rainmeter だけではモニターと通信できないので、この常駐プログラムが代わりに明るさを読み書きする。
# - 外付けモニター: DDC/CI（Windows 標準の dxva2.dll）
# - ノートPCの内蔵画面: WMI（root/wmi の WmiMonitorBrightness*）
# スキン（BrightGauge.lua）とは、DataDir の中の小さなテキストファイルでやりとりする。
#   cmd.txt   … スキン → ここ（「seq|種類|…|end」の1行）
#   state.txt … ここ → スキン（key=value の行。最後に end=1）
#   alive.txt … スキンが5秒ごとに書く。30秒以上更新がなければ、スキンが閉じたとみなして終了する
# 追加のソフトは使わない。Windows PowerShell 5.1 でも PowerShell 7 でも動く。

param(
  [Parameter(Mandatory = $true)][string]$DataDir,
  [int]$ExtReadSeconds = 60
)

$ErrorActionPreference = 'Stop'

# ---- 二重起動を防ぐ（スキンの「更新」で古いものが終わるのを少し待つ） ----
$mutex = New-Object System.Threading.Mutex($false, 'Local\BrightGauge-helper')
$owned = $false
try { $owned = $mutex.WaitOne(5000) } catch [System.Threading.AbandonedMutexException] { $owned = $true }
if (-not $owned) { exit 0 }

New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
$cmdPath   = Join-Path $DataDir 'cmd.txt'
$statePath = Join-Path $DataDir 'state.txt'
$alivePath = Join-Path $DataDir 'alive.txt'
$logPath   = Join-Path $DataDir 'helper.log'

Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class BGNative {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct PHYSICAL_MONITOR {
    public IntPtr hPhysicalMonitor;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string szPhysicalMonitorDescription;
  }
  [StructLayout(LayoutKind.Sequential)]
  public struct POINT { public int X; public int Y; }

  delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdc, IntPtr rect, IntPtr data);

  [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorEnumProc cb, IntPtr data);
  [DllImport("dxva2.dll", SetLastError = true)] static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr h, out uint n);
  [DllImport("dxva2.dll", SetLastError = true)] static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr h, uint n, [Out] PHYSICAL_MONITOR[] a);
  [DllImport("dxva2.dll", SetLastError = true)] static extern bool GetMonitorBrightness(IntPtr h, out uint min, out uint cur, out uint max);
  [DllImport("dxva2.dll", SetLastError = true)] static extern bool SetMonitorBrightness(IntPtr h, uint v);
  [DllImport("dxva2.dll", SetLastError = true)] static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr h, byte code, IntPtr type, out uint cur, out uint max);
  [DllImport("dxva2.dll", SetLastError = true)] static extern bool SetVCPFeature(IntPtr h, byte code, uint v);
  [DllImport("dxva2.dll", SetLastError = true)] static extern bool DestroyPhysicalMonitor(IntPtr h);
  [DllImport("user32.dll")] static extern bool GetCursorPos(out POINT p);
  [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vk);
  [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
  [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr value);
  [DllImport("user32.dll")] static extern bool SetProcessDPIAware();

  static IntPtr handle = IntPtr.Zero;
  static uint minV = 0, maxV = 100;

  public static bool HasExt { get { return handle != IntPtr.Zero; } }

  // Rainmeter と同じ「本物の画面ピクセル」で座標を受け取るため
  public static void InitDpi() {
    try { if (!SetProcessDpiAwarenessContext(new IntPtr(-4))) SetProcessDPIAware(); }
    catch { try { SetProcessDPIAware(); } catch { } }
  }

  public static void Release() {
    if (handle != IntPtr.Zero) { DestroyPhysicalMonitor(handle); handle = IntPtr.Zero; }
  }

  // 明るさを読めた最初のモニターを外付けとして覚え、その明るさ（%）を返す。なければ -1
  public static int FindAndRead() {
    Release();
    List<IntPtr> hmons = new List<IntPtr>();
    EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, delegate (IntPtr h, IntPtr dc, IntPtr r, IntPtr d) { hmons.Add(h); return true; }, IntPtr.Zero);
    int result = -1;
    foreach (IntPtr hm in hmons) {
      uint n;
      if (!GetNumberOfPhysicalMonitorsFromHMONITOR(hm, out n) || n == 0) continue;
      PHYSICAL_MONITOR[] arr = new PHYSICAL_MONITOR[n];
      if (!GetPhysicalMonitorsFromHMONITOR(hm, n, arr)) continue;
      foreach (PHYSICAL_MONITOR pm in arr) {
        uint mn, cur, mx;
        if (handle == IntPtr.Zero && TryGet(pm.hPhysicalMonitor, out mn, out cur, out mx)) {
          handle = pm.hPhysicalMonitor; minV = mn; maxV = mx; result = ToPct(cur);
        } else {
          DestroyPhysicalMonitor(pm.hPhysicalMonitor);
        }
      }
    }
    return result;
  }

  // VCP コード 0x10（明るさ）を直接読む。だめなら Windows の簡単な命令で読む
  static bool TryGet(IntPtr h, out uint mn, out uint cur, out uint mx) {
    for (int i = 0; i < 2; i++) {
      if (GetVCPFeatureAndVCPFeatureReply(h, 0x10, IntPtr.Zero, out cur, out mx) && mx > 0) { mn = 0; return true; }
      if (GetMonitorBrightness(h, out mn, out cur, out mx) && mx > mn) return true;
      System.Threading.Thread.Sleep(40);
    }
    mn = 0; cur = 0; mx = 0;
    return false;
  }

  public static int Read() {
    if (handle == IntPtr.Zero) return -1;
    uint mn, cur, mx;
    if (!TryGet(handle, out mn, out cur, out mx)) return -1;
    minV = mn; maxV = mx;
    return ToPct(cur);
  }

  public static bool Set(int pct) {
    if (handle == IntPtr.Zero) return false;
    pct = Math.Max(0, Math.Min(100, pct));
    uint raw = (uint)(minV + Math.Round((maxV - minV) * pct / 100.0));
    // VCP コード 0x10 を直接書く（MF24X3C は SetMonitorBrightness では画面が変わらなかったため）
    for (int i = 0; i < 2; i++) {
      if (SetVCPFeature(handle, 0x10, raw)) return true;
      System.Threading.Thread.Sleep(40);
    }
    return SetMonitorBrightness(handle, raw);
  }

  static int ToPct(uint cur) {
    if (maxV <= minV) return 0;
    double p = ((double)cur - minV) * 100.0 / (maxV - minV);
    return (int)Math.Max(0, Math.Min(100, Math.Round(p)));
  }

  public static bool ShiftDown() { return (GetAsyncKeyState(0x10) & 0x8000) != 0; }

  // 左右ボタンを入れ替えている人でも「左クリック」として扱う
  public static bool PrimaryButtonDown() {
    int vk = GetSystemMetrics(23) != 0 ? 0x02 : 0x01;
    return (GetAsyncKeyState(vk) & 0x8000) != 0;
  }

  public static int CursorX() { POINT p; GetCursorPos(out p); return p.X; }
}
"@

[BGNative]::InitDpi()

function Write-Log([string]$message) {
  try {
    if ((Test-Path $logPath) -and ((Get-Item $logPath).Length -gt 100KB)) { Remove-Item $logPath -Force }
    [IO.File]::AppendAllText($logPath, ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $message) + "`r`n")
  } catch { }
}

# ---- スキンに渡す状態 ----
$st = [ordered]@{ ext_ok = 0; ext = -1; int_ok = 0; int = -1; shift = 0; drag = 0; seq = 0 }
$script:dirty = $true

function Write-State {
  $sb = New-Object System.Text.StringBuilder
  foreach ($k in @($st.Keys)) { [void]$sb.Append("$k=$($st[$k])`n") }
  [void]$sb.Append("end=1`n")
  try { [IO.File]::WriteAllText($statePath, $sb.ToString(), [Text.Encoding]::ASCII); $script:dirty = $false } catch { }
}

# ---- 外付けモニター（DDC/CI） ----
function Read-External {
  $v = [BGNative]::FindAndRead()
  if ($v -ge 0) { $st.ext_ok = 1; $st.ext = $v } else { $st.ext_ok = 0; $st.ext = -1 }
  $script:dirty = $true
}

function Set-External([int]$v) {
  if (-not [BGNative]::HasExt) { Read-External }
  if ([BGNative]::Set($v)) {
    $st.ext_ok = 1; $st.ext = $v
  } else {
    Write-Log "external: set $v failed"
    Read-External
  }
  $script:dirty = $true
}

# ---- 内蔵画面（WMI） ----
$script:intMethods = $null
$script:intEvent = $false

function Register-InternalEvent {
  if ($script:intEvent) { return }
  try {
    Register-CimIndicationEvent -Namespace root/wmi -ClassName WmiMonitorBrightnessEvent -SourceIdentifier 'BGInt' -ErrorAction Stop | Out-Null
    $script:intEvent = $true
  } catch { Write-Log "internal: event registration failed: $_" }
}

function Read-Internal {
  try {
    $i = Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorBrightness -ErrorAction Stop | Where-Object { $_.Active } | Select-Object -First 1
    if ($i) {
      $st.int_ok = 1; $st.int = [int]$i.CurrentBrightness
      Register-InternalEvent
    } else { $st.int_ok = 0; $st.int = -1 }
  } catch { $st.int_ok = 0; $st.int = -1 }
  $script:dirty = $true
}

function Set-Internal([int]$v) {
  for ($try = 0; $try -lt 2; $try++) {
    try {
      if ($null -eq $script:intMethods) {
        $script:intMethods = Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorBrightnessMethods -ErrorAction Stop | Where-Object { $_.Active } | Select-Object -First 1
      }
      if ($null -eq $script:intMethods) { return }
      Invoke-CimMethod -InputObject $script:intMethods -MethodName WmiSetBrightness -Arguments @{ Timeout = [uint32]0; Brightness = [byte]$v } -ErrorAction Stop | Out-Null
      $st.int_ok = 1; $st.int = $v; $script:dirty = $true
      return
    } catch {
      $script:intMethods = $null
      if ($try -eq 1) { Write-Log "internal: set $v failed: $_" }
    }
  }
}

function Set-Targets([int]$te, [int]$ti) {
  if ($te -ge 0) { Set-External $te }
  if ($ti -ge 0) { Set-Internal $ti }
}

function Limit([int]$v) { return [Math]::Max(0, [Math]::Min(100, $v)) }

# ---- ゲージのドラッグ：マウスのボタンが離れるまで、カーソルの位置を追いかける ----
function Invoke-Drag($f) {
  $left = [int]$f[2]; $width = [int]$f[3]; $mode = $f[4]
  $baseExt = [int]$f[5]; $baseInt = [int]$f[6]
  Set-Targets ([int]$f[7]) ([int]$f[8])
  if ($width -le 0) { return }
  $st.drag = 1; Write-State
  $last = -1
  while ([BGNative]::PrimaryButtonDown()) {
    $v = Limit ([int][Math]::Round(([BGNative]::CursorX() - $left) * 100.0 / $width))
    if ($v -ne $last) {
      $last = $v
      switch ($mode) {
        'ext'  { Set-Targets $v -1 }
        'int'  { Set-Targets -1 $v }
        'both' { Set-Targets $v (Limit ($baseInt + ($v - $baseExt))) }
      }
      Write-State
    }
    Start-Sleep -Milliseconds 15
  }
  $st.drag = 0; $script:dirty = $true
}

# ---- スキンからの命令 ----
function Read-Command {
  try { $txt = [IO.File]::ReadAllText($cmdPath) } catch { return $null }
  $f = $txt.Trim().Split('|')
  if ($f.Count -lt 3 -or $f[$f.Count - 1] -ne 'end') { return $null }
  return ,$f
}

function Invoke-Command2($f) {
  switch ($f[1]) {
    'set'  { Set-Targets ([int]$f[2]) ([int]$f[3]); $script:lastUser = Get-Date }
    'drag' { Invoke-Drag $f; $script:lastUser = Get-Date }
    'read' { Read-External; Read-Internal }
  }
}

# ---- メインループ ----
$start = Get-Date
$script:lastUser = [datetime]::MinValue
$lastWrite = [datetime]::MinValue
$lastSeq = ''
$nextExtRead = (Get-Date).AddSeconds([Math]::Max(5, $ExtReadSeconds))
$nextHouseKeep = Get-Date
$selfStamp = (Get-Item -LiteralPath $PSCommandPath).LastWriteTimeUtc

try {
  Write-Log 'started'
  Read-External
  Read-Internal
  Write-State

  while ($true) {
    $now = Get-Date

    # 2秒ごと：Rainmeter が終わった／スキンが閉じたら終了する
    if ($now -ge $nextHouseKeep) {
      $nextHouseKeep = $now.AddSeconds(2)
      if (-not (Get-Process -Name Rainmeter -ErrorAction SilentlyContinue)) { break }
      # このファイルが新しい版に置き換えられたら終わる（スキンの「更新」で新しい版が起動する）
      $stamp = (Get-Item -LiteralPath $PSCommandPath -ErrorAction SilentlyContinue).LastWriteTimeUtc
      if ($null -ne $stamp -and $stamp -ne $selfStamp) { Write-Log 'script updated; exiting'; break }
      if (($now - $start).TotalSeconds -gt 30) {
        $alive = Get-Item $alivePath -ErrorAction SilentlyContinue
        if ($null -eq $alive -or ($now - $alive.LastWriteTime).TotalSeconds -gt 30) { break }
      }
    }

    # Shift の状態（ホイールの刻みを 1% にするかどうか）
    $shift = [int][BGNative]::ShiftDown()
    if ($shift -ne $st.shift) { $st.shift = $shift; $script:dirty = $true }

    # 新しい命令があれば実行（途中までしか書かれていないものは次の周で読み直す）
    $w = [IO.File]::GetLastWriteTimeUtc($cmdPath)
    if ($w -ne $lastWrite) {
      $f = Read-Command
      if ($null -ne $f) {
        $lastWrite = $w
        if ($f[0] -ne $lastSeq) {
          $lastSeq = $f[0]
          $st.seq = $f[0]
          Invoke-Command2 $f
        }
      }
    }

    # 内蔵画面の明るさが変わった知らせ（Fn キーや Windows の設定で変えたとき）
    foreach ($e in @(Get-Event -SourceIdentifier 'BGInt' -ErrorAction SilentlyContinue)) {
      try { $st.int = [int]$e.SourceEventArgs.NewEvent.Brightness; $st.int_ok = 1; $script:dirty = $true } catch { }
      Remove-Event -EventIdentifier $e.EventIdentifier -ErrorAction SilentlyContinue
    }

    # 外付けモニターを定期的に読み直す（操作した直後の3秒は読まない）
    if ($now -ge $nextExtRead -and ($now - $script:lastUser).TotalSeconds -gt 3) {
      $nextExtRead = $now.AddSeconds([Math]::Max(5, $ExtReadSeconds))
      Read-External
      Read-Internal
    }

    if ($script:dirty) { Write-State }
    Start-Sleep -Milliseconds 25
  }
} catch {
  Write-Log "stopped by error: $_"
} finally {
  Write-Log 'stopped'
  [BGNative]::Release()
  if ($script:intEvent) { Unregister-Event -SourceIdentifier 'BGInt' -ErrorAction SilentlyContinue }
  $mutex.ReleaseMutex()
}
