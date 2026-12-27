<#
.SYNOPSIS
    Graphics Driver Checker - Tells you when a newer driver is out for your Nvidia or Intel graphics.

.DESCRIPTION
    PowerShell/WPF tool for checking whether a newer graphics driver is out for your Nvidia or Intel graphics.

    Finds the graphics cards in the PC and the driver each one has. For Nvidia cards it asks Nvidia's
    free driver list (the one the Nvidia app uses, by the card's device ID) for the newest driver and
    says whether it's newer. Intel and AMD don't let apps ask, so for those it opens the right driver
    page. It can check quietly when Windows starts and only open when there's something new.

.PARAMETER AtStartup
    Used by the "Check when Windows starts" shortcut: checks without a window, and only opens one
    when there's a newer driver you haven't said to skip.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Graphics Driver Checker v<version>\" release folders, their zips and
                                        "Graphics Driver Checker.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Graphics Driver Checker

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1
[CmdletBinding()]
param([switch]$AtStartup)

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Graphics Driver Checker v<version>".
$script:AppName     = 'Graphics Driver Checker'
$script:AppVersion  = '1.02'
$script:Description = 'PowerShell/WPF tool for checking whether a newer graphics driver is out for your Nvidia or Intel graphics'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Graphics-Driver-Checker'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Graphics-Driver-Checker'   # taskbar ID; the shortcut made by New-GraphicsDriverCheckerShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Graphics Driver Checker v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"") + @(if ($AtStartup) { '-AtStartup' }))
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
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git) or a
       release folder (each version has its own, so data kept there would be left behind by the next
       version). GDC_DATA_DIR overrides it (for tests). #>
    if ($env:GDC_DATA_DIR) { return $env:GDC_DATA_DIR }
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.IO.Compression, System.IO.Compression.FileSystem

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look      = 'System'   # Light, Dark or System (the same as Windows)
        LastCheck = ''         # yyyy-MM-dd HH:mm
        Ignore    = ''         # drivers you said not to be reminded about: DeviceId=version;...
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($s.Contains($p.Name)) { $s[$p.Name] = [string]$p.Value } }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 3 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows), used from the next start.
#  The colour is fixed: it's chosen when the app is built, not in Settings.
#  The light and dark shades are worked out from it. (GDC_PREVIEW_ACCENT is only for making colour previews.)
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # no Windows look setting saved: use the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:AccentColour = '#4A5A70'   # Slate, picked by Jason 2026-12-14
if ($env:GDC_PREVIEW_ACCENT -match '^#[0-9A-Fa-f]{6}$') { $script:AccentColour = $env:GDC_PREVIEW_ACCENT }
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$tint = if ($script:Dark) {
    @{ Accent = (Get-Mix $script:AccentColour '#FFFFFF' 0.55); Select = (Get-Mix $script:AccentColour '#121418' 0.45); Hover = (Get-Mix $script:AccentColour '#121418' 0.22); Band = (Get-Mix $script:AccentColour '#121418' 0.16) }
} else {
    @{ Accent = $script:AccentColour; Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.16); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.07); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.12) }
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#121418'; Card = '#1A1D23'; Line = '#2C313A'; ScrollThumb = '#2C313A'; Ink = '#E6E9EF'; Soft = '#9AA2B1'; AccentInk = '#FFFFFF'
       Field = '#101216'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D' }
} else {
    @{ Page = '#F4F5F8'; Card = '#FFFFFF'; Line = '#D9DCE4'; ScrollThumb = '#858B97'; Ink = '#1B1F27'; Soft = '#5A6170'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F' }
}
foreach ($k in $tint.Keys) { $script:Palette[$k] = $tint[$k] }
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('GdcDwm' -as [type])) { Add-Type -Namespace '' -Name 'GdcDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][GdcDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'Graphics-Driver-Checker.ico'

# The little x inside a type-in box empties it (any TextBox using the ClearBox style).
[Windows.EventManager]::RegisterClassHandler([Windows.Controls.TextBox], [Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{
        param($s, $e)
        if ($e.OriginalSource -is [Windows.Controls.Button] -and $e.OriginalSource.Name -eq 'ClearX') { $s.Clear(); [void]$s.Focus(); $e.Handled = $true }
    })

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes (ClearBox has
# its own clear button), tick boxes, round choice buttons, drop-down lists, list rows, menus and the calendar.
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
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="9,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="8,5"/><Setter Property="Margin" Value="0,0,4,0"/><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/>
    </Style>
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
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,4,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="B" Background="Transparent" Padding="12,7" CornerRadius="4"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,10,0,4"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <!-- The date calendar, in the app's own look (Windows' one stays light in the dark look) -->
    <Style x:Key="CalNav" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Padding="8,5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalDay" TargetType="CalendarDayButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarDayButton">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="4" Margin="1" MinWidth="32" MinHeight="30">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/><Setter TargetName="T" Property="Opacity" Value="0.55"/></Trigger>
          <Trigger Property="IsToday" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Accent}"/><Setter TargetName="T" Property="Foreground" Value="{AccentInk}"/><Setter TargetName="T" Property="Opacity" Value="1"/></Trigger>
          <Trigger Property="IsBlackedOut" Value="True"><Setter TargetName="T" Property="Opacity" Value="0.3"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalMonth" TargetType="CalendarButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarButton">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Margin="2" MinWidth="54" MinHeight="44">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="HasSelectedDays" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalItem" TargetType="CalendarItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarItem">
        <ControlTemplate.Resources>
          <DataTemplate x:Key="{x:Static CalendarItem.DayTitleTemplateResourceKey}">
            <TextBlock Text="{Binding}" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" Margin="0,4,0,4"/>
          </DataTemplate>
        </ControlTemplate.Resources>
        <Grid x:Name="PART_Root">
          <StackPanel>
            <DockPanel Margin="0,0,0,4">
              <Button x:Name="PART_PreviousButton" DockPanel.Dock="Left" Style="{StaticResource CalNav}" Content="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_NextButton" DockPanel.Dock="Right" Style="{StaticResource CalNav}" Content="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_HeaderButton" Style="{StaticResource CalNav}" FontWeight="SemiBold"/>
            </DockPanel>
            <Grid>
            <Grid x:Name="PART_MonthView" Visibility="Visible">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            <Grid x:Name="PART_YearView" Visibility="Hidden">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            </Grid>
          </StackPanel>
          <Rectangle x:Name="PART_DisabledVisual" Visibility="Collapsed"/>
        </Grid>
        <ControlTemplate.Triggers>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Year">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Decade">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Calendar">
      <Setter Property="CalendarItemStyle" Value="{StaticResource CalItem}"/>
      <Setter Property="CalendarDayButtonStyle" Value="{StaticResource CalDay}"/>
      <Setter Property="CalendarButtonStyle" Value="{StaticResource CalMonth}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Calendar">
        <StackPanel x:Name="PART_Root" Margin="4"><CalendarItem x:Name="PART_CalendarItem" Style="{TemplateBinding CalendarItemStyle}"/></StackPanel>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ClearBox" TargetType="TextBox" BasedOn="{StaticResource {x:Type TextBox}}">
      <Setter Property="Height" Value="32"/><Setter Property="Padding" Value="8,0,30,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <Grid>
            <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
            <Button x:Name="ClearX" Content="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Top"
                    Margin="0,4,4,0" Width="22" Height="22" Padding="0" Cursor="Hand" ToolTip="Clear" Focusable="False">
              <Button.Template><ControlTemplate TargetType="Button">
                <Border x:Name="C" Background="Transparent" CornerRadius="4"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="C" Property="Background" Value="{Hover}"/></Trigger></ControlTemplate.Triggers>
              </ControlTemplate></Button.Template>
            </Button>
          </Grid>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="Text" Value=""><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsReadOnly" Value="True"><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Accent}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style x:Key="MiniList" TargetType="ListBox">
      <Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="Background" Value="{Field}"/><Setter Property="Padding" Value="3"/>
      <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBox">
        <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="{TemplateBinding Padding}">
          <ScrollViewer Focusable="False" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
        </Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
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
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0" TextWrapping="Wrap" Foreground="{Soft}">Not made by or linked to Nvidia, Intel or AMD. Driver versions come from their own websites.</TextBlock>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Graphics-Driver-Checker.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings and log: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Graphics Driver Checker looks at the graphics cards in your PC, sees which driver each one has, and tells you when a newer one is out. It checks every time it opens, and F5 or Check now checks again.
## Check when Windows starts
Tick this at the bottom and the app checks quietly each time Windows starts. It only opens its window when there's a newer Nvidia driver you haven't said to skip; otherwise you won't see it at all. It's a shortcut in your Startup folder: untick it to take it away. Nothing else is changed and it doesn't need admin.

=== Your cards
## Nvidia cards
For Nvidia cards it asks Nvidia's own free driver list (the same one the Nvidia app uses) for the newest driver for your exact card and your version of Windows. No account or key is needed. Windows shows Nvidia drivers with a long number such as 32.0.15.9147; the app turns that into Nvidia's own number (591.47 here), so you can compare them.
- If a newer one is out, Download it opens the driver in your web browser, and What's new opens Nvidia's page about it. Nothing is downloaded or installed by this app itself.
- If you don't want that version, press Don't remind me: the card stops showing it until an even newer driver comes out (Remind me again undoes it).
## Intel and AMD cards
Intel and AMD don't let apps look up their newest drivers, so for those cards the app shows the version you have and a button that opens the right driver page on the maker's website, where you can compare. Intel's Driver & Support Assistant can also check and install Intel drivers for you.

=== More
## Look
Light, Dark or the same as Windows, at the bottom right. The new look is used the next time the app starts.
## Where your settings are kept
On this PC in %APPDATA%\Graphics Driver Checker: settings.json (the look, when it last checked and the drivers you said to skip) and a log. About shows the full path. The only thing sent anywhere is your Nvidia card's ID and your Windows version, to Nvidia, to look up its driver.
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
'@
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


#region DRIVERS
# ---------------------------------------------------------------------------
#  The graphics cards in this PC, and the newest drivers for them.
#  Nvidia: the same free lookup the Nvidia app uses, by the card's device ID (no account, no key).
#  Intel and AMD: their sites don't let apps look it up, so the app opens the right page instead.
# ---------------------------------------------------------------------------
$script:Inv = [Globalization.CultureInfo]::InvariantCulture
$script:UK  = [Globalization.CultureInfo]::GetCultureInfo('en-GB')
$script:Makers = @{ '10DE' = 'Nvidia'; '8086' = 'Intel'; '1002' = 'AMD'; '1022' = 'AMD' }

function Get-GraphicsCard {
    <# The real graphics cards (not remote-desktop or basic display adapters): Name, Maker, DeviceId, Installed, Date. GDC_FAKE_GPUS swaps in a made-up list. #>
    $list = if ($env:GDC_FAKE_GPUS) { Get-Content -LiteralPath $env:GDC_FAKE_GPUS -Raw -Encoding UTF8 | ConvertFrom-Json } else { @(Get-CimInstance Win32_VideoController -ErrorAction Stop) }
    foreach ($v in @($list)) {
        $pnp = [string]$v.PNPDeviceID
        if ($pnp -notmatch '^PCI\\VEN_([0-9A-F]{4})&DEV_([0-9A-F]{4})') { continue }
        $ven = $Matches[1].ToUpperInvariant(); $dev = $Matches[2].ToUpperInvariant()
        $date = $null
        if ($v.DriverDate -is [datetime]) { $date = $v.DriverDate }
        elseif ("$($v.DriverDate)" -match '^(\d{4})-(\d{2})-(\d{2})') { $date = New-Object DateTime ([int]$Matches[1]), ([int]$Matches[2]), ([int]$Matches[3]) }
        [pscustomobject]@{
            Name = [string]$v.Name; Maker = $(if ($script:Makers.ContainsKey($ven)) { $script:Makers[$ven] } else { 'Other' })
            Vendor = $ven; DeviceId = $dev; Windows = [string]$v.DriverVersion; Date = $date
            Installed = $(if ($ven -eq '10DE') { ConvertTo-NvidiaVersion ([string]$v.DriverVersion) } else { [string]$v.DriverVersion })
            Latest = $null; LatestName = ''; LatestDate = $null; Details = ''; Download = ''; State = 'Unknown'; Note = ''
        }
    }
}

function ConvertTo-NvidiaVersion([string]$WindowsVersion) {
    <# Windows writes Nvidia's 591.47 as 32.0.15.9147: Nvidia's number is the last five figures of the last two parts. #>
    $p = $WindowsVersion.Split('.')
    if ($p.Count -lt 4) { return $WindowsVersion }
    $d = ($p[2] + $p[3].PadLeft(4, '0'))
    if ($d.Length -lt 5) { return $WindowsVersion }
    $d = $d.Substring($d.Length - 5)
    return "$([int]$d.Substring(0, 3)).$($d.Substring(3))"
}

function Compare-DriverVersion([string]$A, [string]$B) {
    <# Like 591.47 vs 475.14: 1 if A is newer, -1 if B is, 0 if the same. #>
    $x = @($A.Split('.') | ForEach-Object { [int]("0$_" -replace '\D', '') }); $y = @($B.Split('.') | ForEach-Object { [int]("0$_" -replace '\D', '') })
    for ($i = 0; $i -lt [Math]::Max($x.Count, $y.Count); $i++) {
        $a = if ($i -lt $x.Count) { $x[$i] } else { 0 }; $b = if ($i -lt $y.Count) { $y[$i] } else { 0 }
        if ($a -gt $b) { return 1 }; if ($a -lt $b) { return -1 }
    }
    return 0
}

function Test-Laptop {
    try { return [bool](@(Get-CimInstance Win32_Battery -ErrorAction Stop).Count) } catch { return $false }   # no battery information: treat it as a desktop PC
}

function Get-NvidiaLatest($Card) {
    <# Asks Nvidia for the newest driver for this card. Fills in Latest, LatestName, LatestDate, Details, Download and State. #>
    $json = if ($env:GDC_NV_DIR) {
        $f = Join-Path $env:GDC_NV_DIR "$($Card.DeviceId).json"
        if (Test-Path -LiteralPath $f) { [IO.File]::ReadAllText($f) } else { throw 'test: no internet' }
    } else {
        $build = [Environment]::OSVersion.Version.Build
        $ask = [ordered]@{ dIDa = @("$($Card.DeviceId)_10DE"); osC = '10.0'; osB = "$build"; is6 = '1'; lg = '1033'; iLp = $(if ($script:IsLaptop) { '1' } else { '0' })
            prvMd = '0'; gcV = '3.27.0.112'; gIsB = '0'; dID = "$($Card.DeviceId)_10DE"; osV = "10.0.$build"; isDCH = '1' }
        $url = 'https://gfwsl.geforce.com/nvidia_web_services/controller.gfeclientcontent.NG.php/com.nvidia.services.GFEClientContent_NG.getDispDrvrByDevid/' +
            [Uri]::EscapeDataString((ConvertTo-Json -InputObject ([pscustomobject]$ask) -Compress))
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $req = [Net.HttpWebRequest]::Create($url)
        $req.UserAgent = "GraphicsDriverChecker/$script:AppVersion"; $req.Timeout = 20000; $req.ReadWriteTimeout = 20000
        $resp = $req.GetResponse()
        try { (New-Object IO.StreamReader ($resp.GetResponseStream(), [Text.Encoding]::UTF8)).ReadToEnd() } finally { $resp.Close() }
    }
    $j = $json | ConvertFrom-Json
    $a = $j.DriverAttributes
    if (-not $a -or -not $a.Version) { $Card.State = 'NotListed'; return }
    $Card.Latest = [string]$a.Version
    $Card.LatestName = [string]$a.Name
    $d = [datetime]::MinValue
    if ("$($a.ReleaseDateTime)" -match '^\d{4}-\d{2}-\d{2}' -and [datetime]::TryParseExact($Matches[0], 'yyyy-MM-dd', $script:Inv, 'None', [ref]$d)) { $Card.LatestDate = $d }
    $Card.Details = [string]$a.DetailsURL
    $Card.Download = [string]$a.DownloadURLAdmin
    if (-not $Card.Download) { $Card.Download = [string]$a.DownloadURL }
    $Card.State = if ((Compare-DriverVersion $Card.Latest $Card.Installed) -gt 0) { 'Newer' } else { 'UpToDate' }
}

function Get-MakerPage($Card) {
    <# Where to look for Intel and AMD drivers (their sites can't be asked by an app). #>
    switch ($Card.Maker) {
        'Intel' {
            if ($Card.Name -match '\bArc\b') { return 'https://www.intel.com/content/www/us/en/download/785597/intel-arc-graphics-windows.html' }
            if ($Card.Name -match 'Iris.*Xe|UHD Graphics 7\d\d|UHD Graphics(\s*\(|\s*$)') { return 'https://www.intel.com/content/www/us/en/download/864990/intel-11th-14th-gen-processor-graphics-windows.html' }
            return 'https://www.intel.com/content/www/us/en/support/detect.html'
        }
        'AMD' { return 'https://www.amd.com/en/support/download/drivers.html' }
        default { return '' }
    }
}

function Update-Check {
    <# Looks every card up. Returns the cards. #>
    $script:IsLaptop = Test-Laptop
    $cards = @(Get-GraphicsCard)
    foreach ($c in $cards) {
        if ($c.Maker -eq 'Nvidia') {
            try { Get-NvidiaLatest $c }
            catch { $c.State = 'Failed'; $c.Note = $(if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }); Write-AppLog "Nvidia lookup for $($c.Name): $($c.Note)" }
        } elseif ($c.Maker -in 'Intel', 'AMD') { $c.State = 'Manual'; $c.Details = Get-MakerPage $c }
        else { $c.State = 'Manual' }
    }
    $script:Settings.LastCheck = (Get-Date).ToString('yyyy-MM-dd HH:mm', $script:Inv)
    Save-AppSetting
    return , $cards
}

function Test-Ignored($Card) {
    <# "Don't remind me about this version": kept as DeviceId=version pairs. #>
    return (@("$($script:Settings.Ignore)" -split ';') -contains "$($Card.DeviceId)=$($Card.Latest)")
}
function Set-Ignored($Card, [bool]$On) {
    $list = @("$($script:Settings.Ignore)" -split ';' | Where-Object { $_ -and $_ -notlike "$($Card.DeviceId)=*" })
    if ($On) { $list += "$($Card.DeviceId)=$($Card.Latest)" }
    $script:Settings.Ignore = $list -join ';'
    Save-AppSetting
}
#endregion DRIVERS

#region STARTUP
# ---------------------------------------------------------------------------
#  Check when Windows starts: a shortcut in the Startup folder runs the app with -AtStartup. It looks quietly
#  and only opens its window when there's a newer Nvidia driver you haven't said to skip. No admin, nothing else changed.
# ---------------------------------------------------------------------------
function Get-StartupLink {
    $dir = if ($env:GDC_STARTUP_DIR) { $env:GDC_STARTUP_DIR } else { [Environment]::GetFolderPath('Startup') }
    return (Join-Path $dir "$script:AppName (check at start).lnk")
}
function Test-CheckAtStart { return (Test-Path -LiteralPath (Get-StartupLink)) }
function Set-CheckAtStart([bool]$On) {
    $link = Get-StartupLink
    if (-not $On) { if (Test-Path -LiteralPath $link) { Remove-Item -LiteralPath $link -Force }; return }
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $conhost = Join-Path $env:SystemRoot 'System32\conhost.exe'
    $sh = New-Object -ComObject WScript.Shell
    $lnk = $sh.CreateShortcut($link)
    if ([Environment]::OSVersion.Version.Build -ge 22000 -and (Test-Path -LiteralPath $conhost)) {
        $lnk.TargetPath = $conhost
        $lnk.Arguments = "--headless `"$ps`" -NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`" -AtStartup"
    } else {
        $lnk.TargetPath = $ps
        $lnk.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$PSCommandPath`" -AtStartup"
        $lnk.WindowStyle = 7
    }
    $lnk.WorkingDirectory = $script:ProgramDir
    $ico = Join-Path $script:AssetsDir 'Graphics-Driver-Checker.ico'
    if (Test-Path -LiteralPath $ico) { $lnk.IconLocation = "$ico,0" }
    $lnk.Description = 'Checks for a newer graphics driver when Windows starts'
    $lnk.Save()
}
#endregion STARTUP

#region WINDOW
# ---------------------------------------------------------------------------
#  The main window: one card for each graphics card, with what's installed and what's newest.
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="940" Height="660" MinWidth="760" MinHeight="480" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Background="{Page}">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="22,16">
      <DockPanel>
        <Image x:Name="Logo" Width="44" Height="44" Margin="0,0,14,0" RenderOptions.BitmapScalingMode="HighQuality"/>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnCheck" Style="{StaticResource Accent}" Content="Check now" MinWidth="110"/>
          <Button x:Name="BtnHelp" Content="Help" MinWidth="70"/>
          <Button x:Name="BtnAbout" Content="About" MinWidth="70" Margin="0"/>
        </StackPanel>
        <StackPanel VerticalAlignment="Center">
          <TextBlock x:Name="TxtSummary" FontSize="19" FontWeight="SemiBold" TextWrapping="Wrap"/>
          <TextBlock x:Name="TxtChecked" Foreground="{Soft}" Margin="0,2,0,0" TextWrapping="Wrap"/>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="22,10">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <TextBlock Text="Look" VerticalAlignment="Center" Foreground="{Soft}" Margin="0,0,8,0"/>
          <ComboBox x:Name="CmbLook" Width="190">
            <ComboBoxItem Content="Light"/>
            <ComboBoxItem Content="Dark"/>
            <ComboBoxItem Content="The same as Windows"/>
          </ComboBox>
        </StackPanel>
        <CheckBox x:Name="ChkStartup" VerticalAlignment="Center" Content="Check when Windows starts (only opens if there's a newer driver)"/>
      </DockPanel>
    </Border>
    <ScrollViewer VerticalScrollBarVisibility="Auto" Padding="22,16,22,8">
      <StackPanel>
        <StackPanel x:Name="CardList"/>
        <TextBlock x:Name="TxtFooter" Foreground="{Soft}" TextWrapping="Wrap" Margin="2,6,2,10" FontSize="12.5"/>
      </StackPanel>
    </ScrollViewer>
  </DockPanel>
</Window>
'@

function Format-Day($Date) { if ($Date) { return $Date.ToString('d MMMM yyyy', $script:UK) } else { return 'date not known' } }

function Add-Line([Windows.Controls.Panel]$Panel, [string]$Text, [string]$Tone = 'Ink', [double]$Size = 14, [string]$Weight = 'Normal', [string]$Margin = '0,3,0,0') {
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $Text; $t.Foreground = Get-Brush $Tone; $t.FontSize = $Size; $t.FontWeight = $Weight; $t.Margin = $Margin; $t.TextWrapping = 'Wrap'
    [void]$Panel.Children.Add($t)
    return $t
}

function New-LinkButton([string]$Text, [string]$Url, [bool]$Main = $false) {
    $b = New-Object Windows.Controls.Button
    $b.Content = $Text; $b.Tag = $Url; $b.ToolTip = $Url
    if ($Main) { $b.Style = $script:Window.FindResource('Accent') }
    $b.Add_Click({ Invoke-Safely { Start-Process $this.Tag } })
    return $b
}

function Show-Cards {
    $ui = $script:UI
    $ui.CardList.Children.Clear()
    $cards = @($script:Cards)
    if (-not $cards.Count) {
        $ui.TxtSummary.Text = 'No graphics card found'
        $b = New-Object Windows.Controls.Border; $b.Style = $script:Window.FindResource('Card')
        $p = New-Object Windows.Controls.StackPanel; $b.Child = $p
        [void](Add-Line $p "Windows didn't list a graphics card in this PC (only remote-desktop or basic display ones, which have no driver to update)." 'Soft')
        [void]$ui.CardList.Children.Add($b)
        return
    }
    $new = @($cards | Where-Object { $_.State -eq 'Newer' -and -not (Test-Ignored $_) })
    $ui.TxtSummary.Text = if ($new.Count -eq 1) { 'A newer driver is out' }
        elseif ($new.Count -gt 1) { "Newer drivers are out for $($new.Count) cards" }
        elseif (@($cards | Where-Object { $_.State -eq 'Failed' }).Count) { "Couldn't check just now" }
        elseif (@($cards | Where-Object { $_.State -eq 'UpToDate' }).Count -and -not @($cards | Where-Object { $_.State -eq 'Manual' }).Count) { 'Your graphics driver is up to date' }
        else { 'Your graphics cards' }
    foreach ($c in $cards) {
        $border = New-Object Windows.Controls.Border; $border.Style = $script:Window.FindResource('Card'); $border.Margin = '0,0,0,12'
        $dock = New-Object Windows.Controls.DockPanel; $border.Child = $dock
        $badge = New-Object Windows.Controls.Border
        $badge.Width = 8; $badge.CornerRadius = '4'; $badge.Margin = '0,2,16,2'
        $tone = switch ($c.State) { 'Newer' { if (Test-Ignored $c) { 'Soft' } else { 'Warn' } } 'UpToDate' { 'Good' } 'Failed' { 'Bad' } default { 'Accent' } }
        $badge.Background = Get-Brush $tone
        [Windows.Controls.DockPanel]::SetDock($badge, 'Left'); [void]$dock.Children.Add($badge)
        $p = New-Object Windows.Controls.StackPanel; [void]$dock.Children.Add($p)
        [void](Add-Line $p $c.Name 'Ink' 17 'SemiBold' '0')
        $makerText = if ($c.Maker -eq 'Other') { "Made by another company (PCI vendor $($c.Vendor))" } else { $c.Maker }
        [void](Add-Line $p "$makerText  ·  installed driver $($c.Installed)$(if ($c.Maker -eq 'Nvidia') { " (Windows calls it $($c.Windows))" }), dated $(Format-Day $c.Date)" 'Soft')
        $buttons = New-Object Windows.Controls.WrapPanel; $buttons.Margin = '0,10,0,0'
        switch ($c.State) {
            'Newer' {
                $what = if ($c.LatestName) { "$($c.LatestName) " } else { '' }
                if (Test-Ignored $c) {
                    [void](Add-Line $p "Newer driver $($c.Latest) is out, but you said not to remind you about it." 'Soft' 15 'SemiBold' '0,10,0,0')
                } else {
                    [void](Add-Line $p "A newer driver is out: $what$($c.Latest), from $(Format-Day $c.LatestDate)" 'Warn' 15 'SemiBold' '0,10,0,0')
                }
                if ($c.Download) { [void]$buttons.Children.Add((New-LinkButton 'Download it' $c.Download (-not (Test-Ignored $c)))) }
                if ($c.Details) { [void]$buttons.Children.Add((New-LinkButton "What's new" $c.Details)) }
                $skip = New-Object Windows.Controls.Button
                $skip.Content = if (Test-Ignored $c) { 'Remind me again' } else { "Don't remind me about $($c.Latest)" }
                $skip.Tag = $c
                $skip.Add_Click({ Invoke-Safely { Set-Ignored $this.Tag (-not (Test-Ignored $this.Tag)); Show-Cards } })
                [void]$buttons.Children.Add($skip)
            }
            'UpToDate' {
                [void](Add-Line $p "Up to date: $($c.Latest) is the newest driver Nvidia lists for this card$(if ($c.LatestDate) { " ($(Format-Day $c.LatestDate))" })." 'Good' 15 'SemiBold' '0,10,0,0')
                if ($c.Details) { [void]$buttons.Children.Add((New-LinkButton 'About this driver' $c.Details)) }
            }
            'NotListed' {
                [void](Add-Line $p "Nvidia's driver list has nothing for this card and this version of Windows. It may be too old for new drivers." 'Soft' 15 'SemiBold' '0,10,0,0')
                [void]$buttons.Children.Add((New-LinkButton "Nvidia's driver search" 'https://www.nvidia.com/en-gb/drivers/'))
            }
            'Failed' {
                [void](Add-Line $p "Couldn't ask Nvidia just now: $($c.Note)" 'Bad' 15 'SemiBold' '0,10,0,0')
                [void](Add-Line $p 'Check the internet is working, then press Check now.' 'Soft')
            }
            'Manual' {
                if ($c.Maker -eq 'Intel') {
                    [void](Add-Line $p "Intel doesn't let apps look up its newest driver, so this opens Intel's own page: compare its version with $($c.Installed) above." 'Ink' 14.5 'Normal' '0,10,0,0')
                    [void]$buttons.Children.Add((New-LinkButton "Open Intel's driver page" $c.Details $true))
                    [void]$buttons.Children.Add((New-LinkButton 'Intel Driver & Support Assistant' 'https://www.intel.com/content/www/us/en/support/detect.html'))
                } elseif ($c.Maker -eq 'AMD') {
                    [void](Add-Line $p "AMD doesn't let apps look up its newest driver, so this opens AMD's own page: compare its version with $($c.Installed) above." 'Ink' 14.5 'Normal' '0,10,0,0')
                    [void]$buttons.Children.Add((New-LinkButton "Open AMD's driver page" $c.Details $true))
                } else {
                    [void](Add-Line $p "This app checks Nvidia cards and points you to Intel's and AMD's pages. For this card, look on its maker's website." 'Soft' 14.5 'Normal' '0,10,0,0')
                }
            }
        }
        if ($buttons.Children.Count) { [void]$p.Children.Add($buttons) }
        [void]$ui.CardList.Children.Add($border)
    }
}

function Start-Check {
    $ui = $script:UI
    $ui.TxtSummary.Text = 'Checking...'
    $ui.TxtChecked.Text = 'Asking Windows which graphics cards are in this PC, then asking Nvidia for its newest drivers.'
    $ui.BtnCheck.IsEnabled = $false
    $script:Window.Cursor = [Windows.Input.Cursors]::Wait
    # Let the window draw "Checking..." before the lookup starts.
    [void]$script:Window.Dispatcher.Invoke([Action] {}, [Windows.Threading.DispatcherPriority]::Background)
    try { $script:Cards = Update-Check } finally { $script:Window.Cursor = $null; $ui.BtnCheck.IsEnabled = $true }
    Show-Checked
    Show-Cards
}

function Show-Checked {
    $d = [datetime]::MinValue
    $script:UI.TxtChecked.Text = if ([datetime]::TryParseExact("$($script:Settings.LastCheck)", 'yyyy-MM-dd HH:mm', $script:Inv, 'None', [ref]$d)) {
        "Last checked $($d.ToString('dddd d MMMM yyyy', $script:UK)) at $($d.ToString('HH:mm', $script:Inv))"
    } else { 'Not checked yet' }
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch { Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"; [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)") }
}
#endregion WINDOW

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    if ($AtStartup) {
        # Quietly, when Windows starts: only open the window if there's a newer driver not skipped.
        $script:Cards = Update-Check
        $new = @($script:Cards | Where-Object { $_.State -eq 'Newer' -and -not (Test-Ignored $_) })
        Write-AppLog "Checked at start: $(if ($new.Count) { "newer driver for $(($new | ForEach-Object Name) -join ', ')" } else { 'nothing new' })"
        if (-not $new.Count) { exit 0 }
    }
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"
    $window.Icon = Get-AssetImage 'Graphics-Driver-Checker.ico'
    Set-TitleBar $window
    $ui = @{}
    foreach ($n in 'Logo', 'BtnCheck', 'BtnHelp', 'BtnAbout', 'TxtSummary', 'TxtChecked', 'CmbLook', 'ChkStartup', 'CardList', 'TxtFooter') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.Logo.Source = Get-AssetImage 'Graphics-Driver-Checker.png'
    $ui.TxtFooter.Text = "Nvidia: the same free driver list the Nvidia app uses, looked up by your card's ID. Nothing is downloaded or installed by this app: Download opens the driver in your web browser."
    $ui.CmbLook.SelectedIndex = switch ($script:Settings.Look) { 'Light' { 0 } 'Dark' { 1 } default { 2 } }
    $ui.CmbLook.Add_SelectionChanged({
            $script:Settings.Look = @('Light', 'Dark', 'System')[$ui.CmbLook.SelectedIndex]; Save-AppSetting
            $ui.TxtChecked.Text = 'The new look is used the next time the app starts.'
        })
    $ui.ChkStartup.IsChecked = Test-CheckAtStart
    $ui.ChkStartup.Add_Click({ Invoke-Safely { Set-CheckAtStart ([bool]$ui.ChkStartup.IsChecked) }; $ui.ChkStartup.IsChecked = Test-CheckAtStart })
    $ui.BtnCheck.Add_Click({ Invoke-Safely { Start-Check } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About $window })
    $window.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help } elseif ($e.Key -eq 'F5') { $e.Handled = $true; Invoke-Safely { Start-Check } } })
    if ($AtStartup) { Show-Checked; Show-Cards }
    else { $ui.TxtSummary.Text = 'Checking...'; Show-Checked }
    $window.Add_ContentRendered({
            if (-not $AtStartup) { Invoke-Safely { Start-Check } }
            if ($env:GDC_TEST_HOOK) { Invoke-Safely { . $env:GDC_TEST_HOOK } }
        })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir$(if ($AtStartup) { ' (at Windows start)' })"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    if (-not $AtStartup) { [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error') }
    exit 1
}
