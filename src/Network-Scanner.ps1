<#
.SYNOPSIS
    Network Scanner - Every device on your home network, with its name, IP address and hardware address.

.DESCRIPTION
    PowerShell/WPF tool for listing every device on the home network.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Network Scanner v<version>\" release folders, their zips and
                                        "Network Scanner.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Network Scanner

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).

    Demo mode (for tests and README pictures): -Demo, or NETWORK_SCANNER_DEMO=1. It shows
    made-up devices (192.168.50.x, documentation hardware addresses) and never sends a
    packet: no ping, no name lookup, no neighbour table, no browser. Names you give and
    devices you forget are kept in memory only, so settings.json keeps your real devices.
    NETWORK_SCANNER_TEST_HOOK=<script> is dot-sourced just before the window opens (tests).
#>

#Requires -Version 5.1

param([switch]$Demo)

$ErrorActionPreference = 'Stop'
$script:Demo = $Demo.IsPresent -or ($env:NETWORK_SCANNER_DEMO -eq '1')

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Network Scanner v<version>".
$script:AppName     = 'Network Scanner'
$script:AppVersion  = '1.07'
$script:Description = 'PowerShell/WPF tool for listing every device on the home network'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Network-Scanner'
$script:IsPrivate   = $false  # public tool: settings and data in %APPDATA%\<App Name>
$script:AppId       = 'jason4bury.Network-Scanner'   # taskbar ID; the shortcut made by New-NetworkScannerShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Network Scanner v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $relaunch = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    if ($script:Demo) { $relaunch += '-Demo' }
    Start-Process -FilePath $ps -ArgumentList $relaunch
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Private tools: <project>\Data, beside Source\ and
       Builds\, so nothing is written to the unencrypted drive. Never inside Source\ (keeps
       personal data out of git) or a release folder (each version has its own, so data kept
       there would be left behind by the next version). #>
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    # Source\src\<script> or Builds\<App> v<x.yy>\<script>: <project> is two levels up.
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')   # an unpacked release zip somewhere else
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen BitmapImage for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption  = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}


function Get-AppSetting {
    <# Settings from settings.json in the data folder: the look and the known devices (names by hardware address). #>
    $s = @{ Look = 'Light'; Known = $null }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($p.Name -eq 'Known') { $s.Known = $p.Value } else { $s[$p.Name] = [string]$p.Value } }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { [pscustomobject]$script:Settings | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows). Used from the next start.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # deliberate: the Windows light/dark setting cannot be read, so the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:Palette = if ($script:Dark) {
    @{ Page = '#16191E'; Card = '#1F242B'; Line = '#343B45'; ScrollThumb = '#343B45'; Ink = '#E6E9EE'; Soft = '#9AA3AE'; Accent = '#4C9BE8'; AccentInk = '#FFFFFF'
       Field = '#14171B'; UpdateBack = '#3A3022'; Hover = '#2A313A'; Select = '#24425F'; Good = '#4CC38A'; Warn = '#E0A040'; Bad = '#F07178'; Changed = '#2B3A2E' }
} else {
    @{ Page = '#F3F5F8'; Card = '#FFFFFF'; Line = '#D7DCE3'; ScrollThumb = '#828B96'; Ink = '#1E2530'; Soft = '#5E6875'; Accent = '#1F6FBF'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; UpdateBack = '#FFF4E0'; Hover = '#EAF0F7'; Select = '#D6E6F7'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Changed = '#E7F5EC' }
}
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('NsDwm' -as [type])) { Add-Type -Namespace '' -Name 'NsDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][NsDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...). #>
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}

# Shared styles: rounded buttons (normal and accent), text boxes and the list.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <!-- Slim rounded scroll bars: a thin handle on a clear track, no arrow buttons. It widens a
         little while the pointer is over it and darkens on hover and drag. -->
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="6,4"/><Setter Property="VerticalContentAlignment" Value="Center"/>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="460" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="20"/>
    <TextBox x:Name="MsgInput" Margin="0,12,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="80" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="80" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-AppMessage {
    <# A message, a question (with -NoText: $true for the first button) or, with -Ask,
       a question with a text box (returns the text, or $null when cancelled). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [switch]$Ask, [string]$Default = '', [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo'); $box = $w.FindName('MsgInput')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    if ($Ask) { $box.Visibility = 'Visible'; $box.Text = $Default; $w.Add_ContentRendered({ $box.Focus(); $box.SelectAll() }) }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; $w.Close() })
    $no.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    if ($Ask) { if ($script:MsgAnswer) { return $box.Text.Trim() } else { return $null } }
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="440">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Network-Scanner.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings and data: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

#region SCAN
# ---------------------------------------------------------------------------
#  The scan: a ping to every address on your network at once (C#, in the
#  background), then each answering device's name from the network (reverse
#  DNS). Hardware (MAC) addresses come from Windows' own neighbour table, which
#  also finds devices that don't answer a ping.
# ---------------------------------------------------------------------------
if (-not ('NsDevice' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Threading.Tasks;

public class NsDevice {
    public string Ip { get; set; }
    public long Sort { get; set; }
    public string Name { get; set; }       // your name for it, else its network name
    public string NetName { get; set; }    // from the network (reverse DNS)
    public string Mac { get; set; }
    public string Ping { get; set; }
    public bool Up { get; set; }
    public string State { get; set; }      // Up / Quiet (no ping, but seen) / This PC
    public string Seen { get; set; }
    public bool IsNew { get; set; }
    public string Tag { get; set; }        // "New" for devices not seen before
}

public static class NsScan {
    public static volatile bool Busy;
    public static int Done;
    public static int Total;
    public static List<NsDevice> Result = new List<NsDevice>();
    public static string Failure;
    public static bool Blocked;   // demo mode: set once at start, and no ping or name lookup can ever be sent

    public static void Start(string[] ips) {
        if (Blocked) throw new InvalidOperationException("Demo mode: the scan never touches the network.");
        Busy = true; Done = 0; Total = ips.Length; Failure = null; Result = new List<NsDevice>();
        Task.Run(async () => {
            try {
                var found = new List<NsDevice>();
                var gate = new System.Threading.SemaphoreSlim(64);
                var jobs = ips.Select(async ip => {
                    await gate.WaitAsync();
                    try {
                        using (var p = new Ping()) {
                            var r = await p.SendPingAsync(ip, 900);
                            if (r.Status == IPStatus.Success) {
                                var d = new NsDevice { Ip = ip, Up = true, Ping = r.RoundtripTime + " ms", State = "Up" };
                                d.NetName = await NameOf(ip);
                                lock (found) found.Add(d);
                            }
                        }
                    } catch { /* deliberate: an address that does not answer is left out */ }
                    finally { gate.Release(); System.Threading.Interlocked.Increment(ref Done); }
                }).ToArray();
                await Task.WhenAll(jobs);
                Result = found;
            } catch (Exception e) { Failure = e.Message; }
            finally { Busy = false; }
        });
    }

    public static async Task<string> NameOf(string ip) {
        if (Blocked) return "";
        try {
            var t = Dns.GetHostEntryAsync(ip);
            if (await Task.WhenAny(t, Task.Delay(1500)) == t && t.Status == TaskStatus.RanToCompletion) {
                var n = t.Result.HostName;
                if (!string.IsNullOrEmpty(n) && n != ip) return n;
            }
        } catch { /* deliberate: no name for that address; the IP is shown */ }
        return "";
    }

    public static long SortKey(string ip) {
        long k = 0;
        foreach (var part in ip.Split('.')) { int v; int.TryParse(part, out v); k = k * 256 + v; }
        return k;
    }
}
'@
}
#endregion SCAN
if ($script:Demo) { [NsScan]::Blocked = $true }

#region DEMO
# ---------------------------------------------------------------------------
#  Demo mode: a made-up home network. 192.168.50.x addresses, hardware
#  addresses from the documentation block 00:00:5E:00:53:xx (RFC 7042), and
#  locally administered ones (second digit 2, 6, A or E) for the phones that
#  use a private Wi-Fi address. Nothing here reads or sends anything.
# ---------------------------------------------------------------------------
$script:DemoPc = 'DEMO-PC'
function Get-DemoDevice {
    <# The made-up answers: what a ping sweep would find, plus the neighbour table. #>
    $up = @(
        @{ Ip = '192.168.50.1';  NetName = 'router.home';   Ping = '1 ms' }
        @{ Ip = '192.168.50.12'; NetName = '';              Ping = '18 ms' }
        @{ Ip = '192.168.50.15'; NetName = 'demo-nas.home'; Ping = '2 ms' }
        @{ Ip = '192.168.50.17'; NetName = 'printer.home';  Ping = '6 ms' }
        @{ Ip = '192.168.50.44'; NetName = '';              Ping = '12 ms' }
        @{ Ip = '192.168.50.57'; NetName = '';              Ping = '35 ms' }
    )
    $neigh = @{
        '192.168.50.1'  = @{ Mac = '00:00:5E:00:53:01'; State = 'Reachable' }
        '192.168.50.12' = @{ Mac = '00:00:5E:00:53:12'; State = 'Reachable' }
        '192.168.50.15' = @{ Mac = '00:00:5E:00:53:15'; State = 'Reachable' }
        '192.168.50.17' = @{ Mac = '00:00:5E:00:53:17'; State = 'Reachable' }
        '192.168.50.18' = @{ Mac = '0A:00:5E:00:53:18'; State = 'Stale' }
        '192.168.50.23' = @{ Mac = '6E:00:5E:00:53:23'; State = 'Stale' }
        '192.168.50.31' = @{ Mac = '00:00:5E:00:53:31'; State = 'Stale' }
        '192.168.50.44' = @{ Mac = '00:00:5E:00:53:44'; State = 'Reachable' }
        '192.168.50.57' = @{ Mac = '00:00:5E:00:53:57'; State = 'Reachable' }
    }
    $found = New-Object 'Collections.Generic.List[NsDevice]'
    foreach ($u in $up) { $found.Add((New-Object NsDevice -Property @{ Ip = $u.Ip; Up = $true; State = 'Up'; Ping = $u.Ping; NetName = $u.NetName })) }
    return @{ Found = $found; Neighbours = $neigh }
}
function Get-DemoKnown {
    <# Devices the demo already "knows", so the made-up newcomer (.57) shows as New. #>
    $since = (Get-Date).AddDays(-24).ToString('s')
    $k = @{}
    foreach ($m in @(
            @('00:00:5E:00:53:01', 'Router'), @('00:00:5E:00:53:12', 'Living room TV'), @('00:00:5E:00:53:15', 'NAS'),
            @('00:00:5E:00:53:17', 'Printer'), @('0A:00:5E:00:53:18', ''), @('6E:00:5E:00:53:23', "Sam's phone"),
            @('00:00:5E:00:53:31', 'Smart plug'), @('00:00:5E:00:53:44', 'Games console'), @('00:00:5E:00:53:20', ''))) {
        $k[$m[0]] = [pscustomobject]@{ Name = $m[1]; First = $since; Last = $since; Ip = '' }
    }
    return $k
}
#endregion DEMO

function Get-HomeNetwork {
    <# The network this PC is on: the adapter with a gateway (Wi-Fi or cable), its address and size. #>
    if ($script:Demo) {
        $ips = [string[]](1..254 | ForEach-Object { "192.168.50.$_" })
        return [pscustomobject]@{ Alias = 'Wi-Fi'; Ip = '192.168.50.20'; Prefix = 24; Gateway = '192.168.50.1'; Ips = $ips
                                  Wifi = 'Wi-Fi DemoNet, signal 90%, 5 GHz'; Range = '192.168.50.1 - 192.168.50.254' }
    }
    $cfg =@(Get-NetIPConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' })
    if (-not $cfg.Count) { return $null }
    $c = $cfg[0]
    $ip = @($c.IPv4Address)[0]
    $prefix = [int]$ip.PrefixLength
    if ($prefix -lt 22) { $prefix = 24 }   # a big network: just this PC's /24, so a scan stays quick
    $bytes = [Net.IPAddress]::Parse($ip.IPAddress).GetAddressBytes(); [Array]::Reverse($bytes)
    $addr = [BitConverter]::ToUInt32($bytes, 0)
    $mask = [uint32]([math]::Pow(2, 32) - [math]::Pow(2, 32 - $prefix))
    $net = $addr -band $mask
    $count = [math]::Pow(2, 32 - $prefix) - 2
    $ips = for ($i = 1; $i -le $count; $i++) { $b = [BitConverter]::GetBytes([uint32]($net + $i)); [Array]::Reverse($b); ([Net.IPAddress]$b).ToString() }
    $wifi = $null
    try {
        $w = netsh wlan show interfaces 2>$null
        $ssid = ($w | Select-String '^\s*SSID\s*:\s*(.+)$' | Select-Object -First 1).Matches.Groups[1].Value
        $sig = ($w | Select-String '^\s*Signal\s*:\s*(.+)$' | Select-Object -First 1).Matches.Groups[1].Value
        $band = ($w | Select-String '^\s*Band\s*:\s*(.+)$' | Select-Object -First 1).Matches.Groups[1].Value
        if ($ssid) { $wifi = "Wi-Fi $($ssid.Trim()), signal $($sig.Trim())$(if ($band) { ", $($band.Trim())" })" }
    } catch { Write-Verbose 'no Wi-Fi' }
    return [pscustomobject]@{ Alias = $c.InterfaceAlias; Ip = $ip.IPAddress; Prefix = $prefix; Gateway = $c.IPv4DefaultGateway.NextHop; Ips = [string[]]$ips; Wifi = $wifi
                              Range = '{0}.1 - {0}.{1}' -f ($ip.IPAddress -replace '\.\d+$', ''), $(if ($prefix -eq 24) { 254 } else { '...' }) }
}

function Get-Neighbours {
    <# Windows' neighbour (ARP) table: hardware addresses, and devices that were heard from but don't answer a ping. #>
    if ($script:Demo) { return (Get-DemoDevice).Neighbours }
    $map = @{}
    try {
        foreach ($n in Get-NetNeighbor -AddressFamily IPv4 -ErrorAction Stop) {
            if ($n.State -in 'Unreachable', 'Permanent', 'Incomplete') { continue }
            if (-not $n.LinkLayerAddress -or $n.LinkLayerAddress -match '^(00-){5}00$|^FF-FF') { continue }
            $map[$n.IPAddress] = @{ Mac = $n.LinkLayerAddress.Replace('-', ':').ToUpper(); State = [string]$n.State }
        }
    } catch { Write-AppLog "Neighbour table: $($_.Exception.Message)" }
    return $map
}

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Network Scanner lists every device on your home network: phones, PCs, TVs, the router, smart plugs and so on, with each one's name, IP address and hardware (MAC) address. It only looks; it never changes anything on a device.
## Scanning
Press Scan. It sends a ping to every address on your network at once and asks the network for each answering device's name; it takes a few seconds. It also reads Windows' own list of devices it has heard from, which finds devices that don't answer a ping (shown as Quiet). The top line says which network this is (and your Wi-Fi name and signal when you're on Wi-Fi).

=== Your devices
## Names
Many devices don't give their name (phones and tablets often use a private, made-up hardware address, and show as such), so the list shows the name you give them: select one and press Name... (or double-click it). Names are kept by hardware address, so they stay with the device even when its IP address changes.
## New devices
A device that has never been seen before is marked New (from the second scan on), so you can spot something that shouldn't be there. Known says since when the app has known each device.
## Search
Type in the search box to find a device by its name, IP address or hardware address. Clear (or Esc) empties it.
## Other buttons
- Open in browser opens the device's web page (http://its address), handy for routers, NAS boxes and printers.
- Copy IP copies its address.
- Forget removes a device you no longer have from the list of known devices.

=== More
## Look
The Look button switches between Light, Dark and the same as Windows, from the next start.
## Opening Help
Press F1 (or the Help button) to open this Help.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="700" MinWidth="720" MinHeight="400" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="13" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="StateText" TargetType="TextBlock">
      <Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Good}"/>
      <Style.Triggers>
        <DataTrigger Binding="{Binding State}" Value="Quiet"><Setter Property="Foreground" Value="{Soft}"/></DataTrigger>
        <DataTrigger Binding="{Binding State}" Value="This PC"><Setter Property="Foreground" Value="{Accent}"/></DataTrigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="NewText" TargetType="TextBlock"><Setter Property="Foreground" Value="{Warn}"/><Setter Property="FontWeight" Value="SemiBold"/></Style>
    <Style x:Key="Cell" TargetType="TextBlock"><Setter Property="TextTrimming" Value="CharacterEllipsis"/></Style>
    <Style x:Key="NameCell" TargetType="TextBlock"><Setter Property="TextTrimming" Value="CharacterEllipsis"/><Setter Property="FontWeight" Value="SemiBold"/></Style>
    <Style TargetType="DataGridColumnHeader">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Soft}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Padding" Value="8,7"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="0,0,0,1"/>
    </Style>
    <Style TargetType="DataGridRow">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/>
      <Style.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{Hover}"/></Trigger></Style.Triggers>
    </Style>
    <Style TargetType="DataGridCell">
      <Setter Property="BorderThickness" Value="0"/><Setter Property="Padding" Value="8,6"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="DataGridCell">
        <Border Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}"><ContentPresenter VerticalAlignment="Center"/></Border>
      </ControlTemplate></Setter.Value></Setter>
      <Style.Triggers><Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="{Select}"/><Setter Property="Foreground" Value="{Ink}"/></Trigger></Style.Triggers>
    </Style>
    <Style TargetType="ProgressBar"><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Background" Value="{Line}"/><Setter Property="BorderThickness" Value="0"/></Style>
  </Window.Resources>
  <DockPanel>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,12" MinHeight="60">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnLook"/>
          <Button x:Name="BtnHelp" Content="Help" ToolTip="Help (F1)"/>
          <Button x:Name="BtnAbout" Content="About" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <ProgressBar x:Name="Progress" DockPanel.Dock="Bottom" Height="3" Visibility="Hidden"/>
    <DockPanel DockPanel.Dock="Top" Margin="18,14,18,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Grid Width="200">
          <TextBox x:Name="TxtSearch" ToolTip="Find a device by name, address or hardware address"/>
          <TextBlock x:Name="TxtHint" Text="Search" Foreground="{Soft}" Margin="9,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
        </Grid>
        <Button x:Name="BtnClearSearch" Content="Clear" Margin="8,0,8,0" IsEnabled="False" ToolTip="Empty the search box"/>
        <Button x:Name="BtnScan" Content="Scan" Style="{StaticResource Accent}" MinWidth="90" Margin="0"/>
      </StackPanel>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="TxtSummary" FontSize="16" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
        <TextBlock x:Name="TxtNetwork" Foreground="{Soft}" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
      </StackPanel>
    </DockPanel>
    <DockPanel DockPanel.Dock="Bottom" Margin="18,0,18,12">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnForget" Content="Forget" IsEnabled="False" ToolTip="Remove a device you no longer have from the known devices"/>
        <Button x:Name="BtnCopy" Content="Copy IP" IsEnabled="False"/>
        <Button x:Name="BtnWeb" Content="Open in browser" IsEnabled="False" ToolTip="Open http://its address (routers, NAS boxes, printers)"/>
        <Button x:Name="BtnName" Content="Name..." IsEnabled="False" Style="{StaticResource Accent}" Margin="0" ToolTip="Give this device a name you'll recognise"/>
      </StackPanel>
      <TextBlock x:Name="TxtNote" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,0,12,0"
                 Text="Select a device to name it, open its web page or copy its address."/>
    </DockPanel>
    <DataGrid x:Name="Grid" Margin="18,12,18,12" AutoGenerateColumns="False" IsReadOnly="True" SelectionMode="Single" HeadersVisibility="Column" RowHeaderWidth="0"
              Background="{Card}" RowBackground="{Card}" Foreground="{Ink}" BorderBrush="{Line}" BorderThickness="1"
              GridLinesVisibility="Horizontal" HorizontalGridLinesBrush="{Line}" CanUserResizeRows="False">
      <DataGrid.Columns>
        <DataGridTextColumn Header="" Width="54" Binding="{Binding Tag}" ElementStyle="{StaticResource NewText}"/>
        <DataGridTextColumn Header="Name" Width="2*" Binding="{Binding Name}" ElementStyle="{StaticResource NameCell}"/>
        <DataGridTextColumn Header="IP address" Width="130" Binding="{Binding Ip}" SortMemberPath="Sort"/>
        <DataGridTextColumn Header="Hardware address" Width="160" Binding="{Binding Mac}" ElementStyle="{StaticResource Cell}"/>
        <DataGridTextColumn Header="Network name" Width="1.6*" Binding="{Binding NetName}" ElementStyle="{StaticResource Cell}"/>
        <DataGridTextColumn Header="State" Width="80" Binding="{Binding State}" ElementStyle="{StaticResource StateText}"/>
        <DataGridTextColumn Header="Ping" Width="70" Binding="{Binding Ping}"/>
        <DataGridTextColumn Header="Known" Width="1.3*" Binding="{Binding Seen}" ElementStyle="{StaticResource Cell}"/>
      </DataGrid.Columns>
    </DataGrid>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $script:UI.TxtStatus.Text = $Text
    $script:UI.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch { Write-AppLog "Error: $($_.Exception.Message)"; [void](Show-AppMessage "Something went wrong:`n$($_.Exception.Message)`n`nDetails are in $script:LogPath") }
}

# Known devices, by hardware address: @{ 'AA:BB:..' = @{ Name; First; Last; Ip } }, kept in settings.json.
function Get-Known {
    if ($script:Demo) {   # demo: in memory only, so settings.json keeps your real devices
        if ($null -eq $script:DemoKnown) { $script:DemoKnown = Get-DemoKnown }
        return $script:DemoKnown.Clone()
    }
    $k = @{}
    if ($script:Settings.Known) { foreach ($p in $script:Settings.Known.PSObject.Properties) { $k[$p.Name] = $p.Value } }
    return $k
}
function Save-Known($Known) {
    if ($script:Demo) { $script:DemoKnown = $Known.Clone(); return }
    $o = New-Object PSObject
    foreach ($m in $Known.Keys) { $o | Add-Member -NotePropertyName $m -NotePropertyValue ([pscustomobject]@{ Name = [string]$Known[$m].Name; First = [string]$Known[$m].First; Last = [string]$Known[$m].Last; Ip = [string]$Known[$m].Ip }) }
    $script:Settings.Known = $o
    Save-AppSetting
}

$script:Items = New-Object Collections.ObjectModel.ObservableCollection[NsDevice]

function Format-Seen([string]$When) {
    if (-not $When) { return '' }
    try { $d = [datetime]::Parse($When) } catch { return $When }  # deliberate: not a date we know, so it is shown as written
    if ($d.Date -eq (Get-Date).Date) { return "today $($d.ToString('HH:mm'))" }
    return $d.ToString('d MMM yyyy')
}

function Start-Scan {
    if ([NsScan]::Busy) { return }
    $net = Get-HomeNetwork
    if (-not $net) { Set-Status "This PC isn't connected to a network." 'Bad'; return }
    $script:Net = $net
    $script:UI.TxtNetwork.Text = "$($net.Alias): this PC is $($net.Ip), the router is $($net.Gateway), scanning $($net.Range)$(if ($net.Wifi) { "  ·  $($net.Wifi)" })"
    if ($script:Demo) {
        # Made-up answers, handed straight to Update-Scan: [NsScan]::Start is never called (and would refuse).
        [NsScan]::Result = (Get-DemoDevice).Found; [NsScan]::Failure = $null
        [NsScan]::Total = $net.Ips.Count; [NsScan]::Done = $net.Ips.Count
        $script:ScanStarted = (Get-Date).AddSeconds(-2.1)
        Write-AppLog 'Demo scan: made-up devices, nothing sent on the network'
        return
    }
    [NsScan]::Start($net.Ips)
    $script:UI.BtnScan.IsEnabled = $false; $script:UI.BtnScan.Content = 'Scanning...'
    $script:UI.Progress.Visibility = 'Visible'
    $script:ScanStarted = Get-Date
    Write-AppLog "Scan started: $($net.Ips.Count) addresses"
}

function Update-Scan {
    if (-not $script:ScanStarted) { return }
    if ([NsScan]::Busy) {
        $script:UI.Progress.Maximum = [math]::Max(1, [NsScan]::Total); $script:UI.Progress.Value = [NsScan]::Done
        Set-Status ("Scanning: {0} of {1} addresses..." -f [NsScan]::Done, [NsScan]::Total)
        return
    }
    $secs = [math]::Round(((Get-Date) - $script:ScanStarted).TotalSeconds, 1)
    $script:ScanStarted = $null
    $script:UI.BtnScan.IsEnabled = $true; $script:UI.BtnScan.Content = 'Scan'
    $script:UI.Progress.Visibility = 'Hidden'
    if ([NsScan]::Failure) { Set-Status "The scan stopped: $([NsScan]::Failure)" 'Bad'; return }

    # Join the ping results with the neighbour table and the known devices.
    $neigh = Get-Neighbours
    $known = Get-Known
    $now = (Get-Date).ToString('s')
    $byIp = @{}
    foreach ($d in [NsScan]::Result) { $byIp[$d.Ip] = $d }
    $prefix = $script:Net.Ip -replace '\.\d+$', '.'
    foreach ($ip in $neigh.Keys) {
        if ($byIp.ContainsKey($ip) -or -not $ip.StartsWith($prefix) -or $ip -match '\.255$') { continue }
        if ($neigh[$ip].State -notin 'Reachable', 'Stale', 'Delay', 'Probe') { continue }
        $byIp[$ip] = New-Object NsDevice -Property @{ Ip = $ip; Up = $false; State = 'Quiet'; Ping = '' }
    }
    $pcName = if ($script:Demo) { $script:DemoPc } else { $env:COMPUTERNAME }
    $self = New-Object NsDevice -Property @{ Ip = $script:Net.Ip; Up = $true; State = 'This PC'; Ping = ''; NetName = $pcName }
    if ($script:Demo) { $self.Mac = '00:00:5E:00:53:20' }
    else { try { $self.Mac = ((Get-NetAdapter -Name $script:Net.Alias -ErrorAction Stop).MacAddress).Replace('-', ':') } catch { Write-Verbose 'no mac' } }
    $byIp[$self.Ip] = $self
    $newCount = 0
    $firstScan = ($known.Count -eq 0)   # the first scan doesn't mark everything as new
    foreach ($d in $byIp.Values) {
        $d.Sort = [NsScan]::SortKey($d.Ip)
        if (-not $d.Mac -and $neigh.ContainsKey($d.Ip)) { $d.Mac = $neigh[$d.Ip].Mac }
        $key = if ($d.Mac) { $d.Mac } else { "ip:$($d.Ip)" }
        if ($known.ContainsKey($key)) {
            $k = $known[$key]
            $d.Name = [string]$k.Name
            $d.Seen = "Since $(Format-Seen ([string]$k.First))"
            $k.Last = $now; $k.Ip = $d.Ip
        } else {
            $d.IsNew = -not $firstScan
            if ($d.IsNew) { $d.Tag = 'New'; $newCount++ }
            $known[$key] = [pscustomobject]@{ Name = ''; First = $now; Last = $now; Ip = $d.Ip }
            $d.Seen = 'New today'
        }
        if (-not $d.Name) { $d.Name = Get-DefaultName $d }
        if ($d.State -eq 'This PC' -and -not $known[$key].Name) { $d.Name = "This PC ($pcName)" }
    }
    Save-Known $known
    $script:Items.Clear()
    foreach ($d in ($byIp.Values | Sort-Object @{ e = { -not $_.IsNew } }, Sort)) { $script:Items.Add($d) }
    $up = @($script:Items | Where-Object Up).Count
    $script:UI.TxtSummary.Text = "$($script:Items.Count) devices on your network" + $(if ($newCount) { "  ·  $newCount new" } else { '' })
    $script:UI.TxtSummary.Foreground = Get-Brush $(if ($newCount) { 'Warn' } else { 'Ink' })
    $quiet = $script:Items.Count - $up
    Set-Status ("{4}Scanned at {0:HH:mm} in {1} s: {2} answered a ping{3}." -f (Get-Date), $secs, $up, $(if ($quiet) { ", $quiet more were heard from but don't answer pings (Quiet)" } else { '' }), $(if ($script:Demo) { 'Demo (made-up devices). ' } else { '' }))
    Write-AppLog "Scan: $($script:Items.Count) devices, $newCount new"
    Update-Filter
}

function Update-Filter {
    $q = $script:UI.TxtSearch.Text.Trim()
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Items)
    $test = { param($i) (-not $q) -or ($i.Name -like "*$q*") -or ($i.Ip -like "*$q*") -or ($i.Mac -like "*$q*") -or ($i.NetName -like "*$q*") }.GetNewClosure()
    $view.Filter = [Predicate[object]]$test
}

function Update-Buttons {
    $d = $script:UI.Grid.SelectedItem
    $has = $d -is [NsDevice]
    foreach ($b in 'BtnName', 'BtnCopy', 'BtnWeb') { $script:UI[$b].IsEnabled = $has }
    $script:UI.BtnForget.IsEnabled = $has -and $d.State -ne 'This PC'
    $script:UI.TxtNote.Text = if ($has) { "$($d.Name)  ·  $($d.Ip)$(if ($d.Mac) { "  ·  $($d.Mac)" })" } else { 'Select a device to name it, open its web page or copy its address.' }
}

function Get-DefaultName($d) {
    <# A name when the device hasn't been given one: its network name, Router, or a hint from its hardware address. #>
    if ($d.NetName) { return ($d.NetName -split '\.')[0] }
    if ($d.Ip -eq $script:Net.Gateway) { return 'Router' }
    # Phones and tablets use a made-up ("private") hardware address on Wi-Fi: its second digit is 2, 6, A or E.
    if ($d.Mac -match '^.[26AE]:') { return 'Phone or tablet (private address)' }
    return 'Unknown device'
}

function Get-Key($d) { if ($d.Mac) { $d.Mac } else { "ip:$($d.Ip)" } }

function Rename-Device {
    $d = $script:UI.Grid.SelectedItem
    if (-not ($d -is [NsDevice])) { return }
    $known = Get-Known
    $key = Get-Key $d
    $cur = if ($known.ContainsKey($key)) { [string]$known[$key].Name } else { '' }
    $name = Show-AppMessage "A name for $($d.Ip)$(if ($d.NetName) { " ($($d.NetName))" }):`n(leave it empty to use its network name)" -Title 'Name this device' -Ask -Default $cur -YesText 'Save' -NoText 'Cancel'
    if ($null -eq $name) { return }
    if (-not $known.ContainsKey($key)) { $known[$key] = [pscustomobject]@{ Name = ''; First = (Get-Date).ToString('s'); Last = (Get-Date).ToString('s'); Ip = $d.Ip } }
    $known[$key].Name = $name
    Save-Known $known
    $d.Name = if ($name) { $name } else { Get-DefaultName $d }
    $d.Tag = ''; $d.IsNew = $false
    [Windows.Data.CollectionViewSource]::GetDefaultView($script:Items).Refresh()
    Update-Buttons
    Set-Status "Saved the name for $($d.Ip)."
}

function Remove-KnownDevice {
    $d = $script:UI.Grid.SelectedItem
    if (-not ($d -is [NsDevice])) { return }
    if (-not (Show-AppMessage "Forget $($d.Name) ($($d.Ip))?`n`nIts name is removed, and it shows as New if it's seen again." -YesText 'Forget' -NoText 'Cancel')) { return }
    $known = Get-Known; [void]$known.Remove((Get-Key $d)); Save-Known $known
    [void]$script:Items.Remove($d)
    Set-Status "Forgot $($d.Ip)."
}

try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"
    $icon = Get-AssetImage 'Network-Scanner.ico'
    if ($icon) { $window.Icon = $icon }
    $ui = @{}
    foreach ($n in 'BtnLook', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'Progress', 'TxtSearch', 'TxtHint', 'BtnClearSearch', 'BtnScan', 'TxtSummary', 'TxtNetwork', 'BtnForget', 'BtnCopy', 'BtnWeb', 'BtnName', 'TxtNote', 'Grid') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $setLook = { $ui.BtnLook.Content = switch ($script:Settings.Look) { 'Dark' { 'Look: Dark' } 'System' { 'Look: Auto' } default { 'Look: Light' } } }
    & $setLook
    $ui.BtnLook.ToolTip = 'Light, dark, or the same as Windows. Used the next time the app starts.'
    $ui.BtnLook.Add_Click({
        $script:Settings.Look = switch ($script:Settings.Look) { 'Light' { 'Dark' } 'Dark' { 'System' } default { 'Light' } }
        Save-AppSetting; & $setLook
        Set-Status 'Look saved. It is used the next time the app starts.'
    })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $window.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help } })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })
    $ui.Grid.ItemsSource = $script:Items
    $ui.Grid.Add_SelectionChanged({ Update-Buttons })
    $ui.Grid.Add_MouseDoubleClick({ Invoke-Safely { Rename-Device } })
    $ui.BtnScan.Add_Click({ Invoke-Safely { Start-Scan } })
    $ui.BtnName.Add_Click({ Invoke-Safely { Rename-Device } })
    $ui.BtnForget.Add_Click({ Invoke-Safely { Remove-KnownDevice } })
    $ui.BtnCopy.Add_Click({ $d = $ui.Grid.SelectedItem; if ($d) { [Windows.Clipboard]::SetText($d.Ip); Set-Status "Copied $($d.Ip)." } })
    $ui.BtnWeb.Add_Click({ Invoke-Safely {
        $d = $ui.Grid.SelectedItem
        if ($d -and $script:Demo) { Set-Status "Demo: a made-up device has no web page, so the browser isn't opened."; return }
        if ($d) { Start-Process "http://$($d.Ip)" }
    } })
    $ui.TxtSearch.Add_TextChanged({ $ui.TxtHint.Visibility = if ($ui.TxtSearch.Text) { 'Collapsed' } else { 'Visible' }; $ui.BtnClearSearch.IsEnabled = [bool]$ui.TxtSearch.Text; Update-Filter })
    $ui.BtnClearSearch.Add_Click({ $ui.TxtSearch.Clear(); [void]$ui.TxtSearch.Focus() })
    $ui.TxtSearch.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $ui.TxtSearch.Text) { $e.Handled = $true; $ui.TxtSearch.Clear() } })
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(200)
    $timer.Add_Tick({ try { Update-Scan } catch { Write-AppLog "Update: $($_.Exception.Message)"; $script:ScanStarted = $null; $ui.BtnScan.IsEnabled = $true; $ui.BtnScan.Content = 'Scan' } })
    $window.Add_ContentRendered({ Invoke-Safely { $timer.Start(); Start-Scan } })
    $window.Add_Closed({ $timer.Stop() })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir$(if ($script:Demo) { ' (demo mode: no network traffic)' })"
    if ($env:NETWORK_SCANNER_TEST_HOOK) { . $env:NETWORK_SCANNER_TEST_HOOK }
    [void]$window.ShowDialog()
} catch {
    Write-AppLog "Error: $($_.Exception.Message)"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
