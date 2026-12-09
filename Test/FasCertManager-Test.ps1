<#
.SYNOPSIS
    Citrix FAS User Certificate Manager - modern WPF front-end for the Citrix FAS PowerShell module.

.DESCRIPTION
    - Lists cached FAS user certificates (Get-FasUserCertificate)
    - Refresh with progress bar
    - Connect to any other FAS server (optionally with alternate credentials)
    - Warns when not running as administrator
    - Context menu: Show details / Export / Delete (with confirmation + save dialog)

.NOTES
    Requires Windows PowerShell 5.1 (the Citrix FAS snap-in does not load in PowerShell 7)
    and the Citrix FAS PowerShell snap-in (Citrix.Authentication.FederatedAuthenticationService.V1),
    which is installed with FAS or the FAS administration tools.

.EXAMPLE
    powershell.exe -STA -ExecutionPolicy Bypass -File .\FasCertManager.ps1
    powershell.exe -STA -ExecutionPolicy Bypass -File .\FasCertManager.ps1 -Server fas02.contoso.local
#>
[CmdletBinding()]
param([string]$Server)

# ------------------------------------------------------------------ prerequisites
if ($PSVersionTable.PSEdition -eq 'Core') {
    Write-Error 'The Citrix FAS snap-in needs Windows PowerShell 5.1. Start this script with powershell.exe.'
    exit 1
}
# Are we running as a compiled .exe (PS2EXE) or as a normal .ps1?
$script:SelfPath = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$script:IsCompiled = $script:SelfPath -notmatch '\\(powershell|pwsh)(_ise)?\.exe$'

if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    if ($script:IsCompiled) { Write-Error 'Build the executable with the -STA switch (see Build-Exe.ps1).'; exit 1 }
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$PSCommandPath`"")
    if ($Server) { $a += @('-Server', "`"$Server`"") }
    Start-Process powershell.exe -ArgumentList $a
    exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
Add-Type -AssemblyName System.Security

$script:IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).
    IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

function Get-LocalServerName {
    try { $n = [Net.Dns]::GetHostEntry('').HostName } catch { $n = $null }
    if (-not $n) { $n = $env:COMPUTERNAME }
    return $n
}
function Resolve-ServerName([string]$name) {
    # Never use "localhost" / loopback - always the real server name
    if (-not $name -or $name.Trim() -in @('localhost', '.', '127.0.0.1', '::1')) { return (Get-LocalServerName) }
    return $name.Trim()
}

# --- server history (shown in the Connect dialog drop-down) ---
$script:historyFile = Join-Path $env:APPDATA 'FasCertManager\servers.json'
$script:fasServers  = @()      # servers reported by Get-FasServer
function Get-ServerHistory {
    try { if (Test-Path $script:historyFile) { return @((Get-Content $script:historyFile -Raw | ConvertFrom-Json) | Where-Object { $_ }) } } catch { }
    return @()
}
function Add-ServerHistory([string]$name) {
    if (-not $name) { return }
    try {
        $list = @($name) + @(Get-ServerHistory | Where-Object { $_ -ne $name }) | Select-Object -First 20
        $dir = Split-Path $script:historyFile
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        ConvertTo-Json -InputObject @($list) | Set-Content -Path $script:historyFile -Encoding UTF8
    } catch { }
}
function Get-KnownServers {
    $all = @(Get-ServerHistory) + @($script:fasServers) + @(Get-LocalServerName)
    $seen = @{}; $out = @()
    foreach ($s in $all) {
        $s = [string]$s
        if ($s -and -not $seen.ContainsKey($s.ToLower())) { $seen[$s.ToLower()] = $true; $out += $s }
    }
    return $out
}

$script:FasLoaded = $false
$script:FasLoadError = $null
function Initialize-Fas {
    if ($script:FasLoaded) { return $true }
    if (Get-Command Get-FasUserCertificate -ErrorAction SilentlyContinue) { $script:FasLoaded = $true; return $true }
    try {
        Add-PSSnapin Citrix.Authentication.FederatedAuthenticationService.V1 -ErrorAction Stop
        $script:FasLoaded = $true
    }
    catch {
        try {
            Import-Module Citrix.Authentication.FederatedAuthenticationService.V1 -ErrorAction Stop
            $script:FasLoaded = $true
        }
        catch { $script:FasLoadError = $_.Exception.Message }
    }
    return $script:FasLoaded
}

# ------------------------------------------------------------------ shared XAML styles
$sharedResources = @'
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                    xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
  <SolidColorBrush x:Key="Accent" Color="#2563EB"/>
  <SolidColorBrush x:Key="Bg" Color="#F5F6F8"/>
  <SolidColorBrush x:Key="Card" Color="#FFFFFF"/>
  <SolidColorBrush x:Key="Line" Color="#E5E7EB"/>
  <SolidColorBrush x:Key="Text" Color="#111827"/>
  <SolidColorBrush x:Key="Muted" Color="#6B7280"/>
  <SolidColorBrush x:Key="Danger" Color="#DC2626"/>
  <SolidColorBrush x:Key="DangerBg" Color="#DC2626"/>
  <SolidColorBrush x:Key="Input" Color="#FFFFFF"/>
  <SolidColorBrush x:Key="Hover" Color="#EEF2FF"/>
  <SolidColorBrush x:Key="Sel" Color="#DBEAFE"/>
  <SolidColorBrush x:Key="HeaderBg" Color="#F9FAFB"/>
  <SolidColorBrush x:Key="GridLine" Color="#EEF0F3"/>
  <SolidColorBrush x:Key="RowHover" Color="#F3F6FF"/>
  <SolidColorBrush x:Key="Hint" Color="#9CA3AF"/>
  <SolidColorBrush x:Key="ProgTrack" Color="#E5E7EB"/>
  <SolidColorBrush x:Key="BannerBg" Color="#FFF7E0"/>
  <SolidColorBrush x:Key="BannerBorder" Color="#F5C451"/>
  <SolidColorBrush x:Key="BannerTitle" Color="#78350F"/>
  <SolidColorBrush x:Key="BannerText" Color="#92400E"/>
  <SolidColorBrush x:Key="BannerIcon" Color="#B45309"/>
  <SolidColorBrush x:Key="EmptyIcon" Color="#D1D5DB"/>
  <SolidColorBrush x:Key="Thumb" Color="#C4C9D2"/>

  <Style x:Key="Ico" TargetType="TextBlock">
    <Setter Property="FontFamily" Value="Segoe Fluent Icons, Segoe MDL2 Assets"/>
    <Setter Property="FontSize" Value="16"/>
    <Setter Property="VerticalAlignment" Value="Center"/>
  </Style>

  <Style x:Key="Btn" TargetType="Button">
    <Setter Property="Background" Value="{DynamicResource Card}"/>
    <Setter Property="Foreground" Value="{DynamicResource Text}"/>
    <Setter Property="BorderBrush" Value="{DynamicResource Line}"/>
    <Setter Property="BorderThickness" Value="1"/>
    <Setter Property="Padding" Value="14,8"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                  BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8" Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Opacity" Value="0.86"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Opacity" Value="0.7"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="bd" Property="Opacity" Value="0.45"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key="BtnPrimary" TargetType="Button" BasedOn="{StaticResource Btn}">
    <Setter Property="Background" Value="{DynamicResource Accent}"/>
    <Setter Property="BorderBrush" Value="{DynamicResource Accent}"/>
    <Setter Property="Foreground" Value="White"/>
  </Style>
  <Style x:Key="BtnDanger" TargetType="Button" BasedOn="{StaticResource Btn}">
    <Setter Property="Background" Value="{DynamicResource DangerBg}"/>
    <Setter Property="BorderBrush" Value="{DynamicResource DangerBg}"/>
    <Setter Property="Foreground" Value="White"/>
  </Style>

  <Style TargetType="TextBox">
    <Setter Property="Foreground" Value="{DynamicResource Text}"/>
    <Setter Property="CaretBrush" Value="{DynamicResource Text}"/>
    <Setter Property="MinHeight" Value="38"/>
    <Setter Property="Padding" Value="10,8"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="BorderBrush" Value="{DynamicResource Line}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="TextBox">
          <Border x:Name="bd" Background="{DynamicResource Input}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8">
            <ScrollViewer x:Name="PART_ContentHost" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style TargetType="PasswordBox">
    <Setter Property="Foreground" Value="{DynamicResource Text}"/>
    <Setter Property="CaretBrush" Value="{DynamicResource Text}"/>
    <Setter Property="MinHeight" Value="38"/>
    <Setter Property="Padding" Value="10,8"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="BorderBrush" Value="{DynamicResource Line}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="PasswordBox">
          <Border x:Name="bd" Background="{DynamicResource Input}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8">
            <ScrollViewer x:Name="PART_ContentHost" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- editable drop-down: shows 5 rows, scrolls when there are more -->
  <Style TargetType="ComboBoxItem">
    <Setter Property="Foreground" Value="{DynamicResource Text}"/>
    <Setter Property="Height" Value="34"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ComboBoxItem">
          <Border x:Name="bd" CornerRadius="6" Background="Transparent" Padding="10,0">
            <ContentPresenter VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="bd" Property="Background" Value="{DynamicResource Hover}"/></Trigger>
            <Trigger Property="IsSelected" Value="True"><Setter TargetName="bd" Property="Background" Value="{DynamicResource Sel}"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style TargetType="ComboBox">
    <Setter Property="Foreground" Value="{DynamicResource Text}"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="MaxDropDownHeight" Value="178"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ComboBox">
          <Grid>
            <Border x:Name="bd" Background="{DynamicResource Input}" BorderBrush="{DynamicResource Line}" BorderThickness="1" CornerRadius="8"/>
            <TextBox x:Name="PART_EditableTextBox" Style="{x:Null}" Margin="1,1,36,1" Padding="10,8" Background="Transparent"
                     BorderThickness="0" VerticalContentAlignment="Center" FontSize="13" Foreground="{DynamicResource Text}" CaretBrush="{DynamicResource Text}">
              <TextBox.Template>
                <ControlTemplate TargetType="TextBox"><ScrollViewer x:Name="PART_ContentHost" Background="Transparent"/></ControlTemplate>
              </TextBox.Template>
            </TextBox>
            <ToggleButton HorizontalAlignment="Right" Width="36" Focusable="False" ClickMode="Press" Cursor="Hand"
                          IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
              <ToggleButton.Template>
                <ControlTemplate TargetType="ToggleButton">
                  <Border Background="Transparent">
                    <TextBlock Style="{StaticResource Ico}" Text="&#xE70D;" FontSize="11" Foreground="{DynamicResource Muted}" HorizontalAlignment="Center"/>
                  </Border>
                </ControlTemplate>
              </ToggleButton.Template>
            </ToggleButton>
            <Popup x:Name="PART_Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True"
                   Focusable="False" PopupAnimation="Fade">
              <Grid MinWidth="{TemplateBinding ActualWidth}" MaxHeight="{TemplateBinding MaxDropDownHeight}" Margin="0,4,0,10">
                <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource Line}" BorderThickness="1" CornerRadius="8">
                  <Border.Effect><DropShadowEffect BlurRadius="10" ShadowDepth="2" Opacity="0.18"/></Border.Effect>
                </Border>
                <ScrollViewer Margin="4" VerticalScrollBarVisibility="Auto" CanContentScroll="False">
                  <StackPanel IsItemsHost="True"/>
                </ScrollViewer>
              </Grid>
            </Popup>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsKeyboardFocusWithin" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style TargetType="ProgressBar">
    <Setter Property="Height" Value="6"/>
    <Setter Property="Foreground" Value="{DynamicResource Accent}"/>
    <Setter Property="Background" Value="{DynamicResource ProgTrack}"/>
    <Setter Property="BorderThickness" Value="0"/>
  </Style>

  <Style TargetType="ContextMenu">
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ContextMenu">
          <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource Line}" BorderThickness="1" Padding="4">
            <StackPanel IsItemsHost="True"/>
          </Border>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style TargetType="MenuItem">
    <Setter Property="Foreground" Value="{DynamicResource Text}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="MenuItem">
          <Border x:Name="bd" CornerRadius="6" Padding="10,8" Background="Transparent" MinWidth="190">
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="30"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <ContentPresenter ContentSource="Icon" VerticalAlignment="Center"/>
              <ContentPresenter Grid.Column="1" ContentSource="Header" VerticalAlignment="Center" RecognizesAccessKey="True"/>
            </Grid>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="bd" Property="Background" Value="{DynamicResource Hover}"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="bd" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style TargetType="CheckBox">
    <Setter Property="Foreground" Value="{DynamicResource Text}"/>
  </Style>

  <!-- on/off switch (CheckBox) -->
  <Style x:Key="Switch" TargetType="CheckBox">
    <Setter Property="Foreground" Value="{DynamicResource Text}"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="Focusable" Value="False"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="CheckBox">
          <StackPanel Orientation="Horizontal" Background="Transparent">
            <Border x:Name="track" Width="38" Height="20" CornerRadius="10" Background="{DynamicResource ProgTrack}"
                    BorderBrush="{DynamicResource Line}" BorderThickness="1">
              <Ellipse x:Name="knob" Width="14" Height="14" Fill="White" HorizontalAlignment="Left" Margin="2,0,0,0"/>
            </Border>
            <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
          <ControlTemplate.Triggers>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="track" Property="Background" Value="{DynamicResource Accent}"/>
              <Setter TargetName="track" Property="BorderBrush" Value="{DynamicResource Accent}"/>
              <Setter TargetName="knob" Property="HorizontalAlignment" Value="Right"/>
              <Setter TargetName="knob" Property="Margin" Value="0,0,2,0"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- settings: left navigation item -->
  <Style x:Key="Nav" TargetType="RadioButton">
    <Setter Property="Foreground" Value="{DynamicResource Text}"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="Focusable" Value="False"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Border x:Name="bd" CornerRadius="10" Padding="14,10" Background="Transparent">
            <ContentPresenter x:Name="cp"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="{DynamicResource Hover}"/></Trigger>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="bd" Property="Background" Value="{DynamicResource Sel}"/>
              <Setter TargetName="cp" Property="TextElement.FontWeight" Value="SemiBold"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- settings: segmented control (System / Light / Dark) -->
  <Style x:Key="Seg" TargetType="RadioButton">
    <Setter Property="Foreground" Value="{DynamicResource Muted}"/>
    <Setter Property="Cursor" Value="Hand"/>
    <Setter Property="Focusable" Value="False"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Border x:Name="bd" CornerRadius="8" Padding="16,7" Background="Transparent">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="{DynamicResource Hover}"/></Trigger>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="bd" Property="Background" Value="{DynamicResource Accent}"/>
              <Setter Property="Foreground" Value="White"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- slim, theme-aware scrollbars -->
  <Style TargetType="ScrollBar">
    <Setter Property="Background" Value="Transparent"/>
    <Setter Property="Width" Value="10"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ScrollBar">
          <Grid Background="Transparent">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.DecreaseRepeatButton>
                <RepeatButton Command="ScrollBar.PageUpCommand" Focusable="False" IsTabStop="False">
                  <RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></RepeatButton.Template>
                </RepeatButton>
              </Track.DecreaseRepeatButton>
              <Track.IncreaseRepeatButton>
                <RepeatButton Command="ScrollBar.PageDownCommand" Focusable="False" IsTabStop="False">
                  <RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></RepeatButton.Template>
                </RepeatButton>
              </Track.IncreaseRepeatButton>
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb"><Border x:Name="th" Background="{DynamicResource Thumb}" CornerRadius="4" Margin="2"/>
                      <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="th" Property="Opacity" Value="0.75"/></Trigger></ControlTemplate.Triggers>
                    </ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="Orientation" Value="Horizontal">
              <Setter TargetName="PART_Track" Property="IsDirectionReversed" Value="False"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
    <Style.Triggers>
      <Trigger Property="Orientation" Value="Horizontal">
        <Setter Property="Width" Value="Auto"/>
        <Setter Property="Height" Value="10"/>
      </Trigger>
    </Style.Triggers>
  </Style>

  <Style TargetType="Separator">
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Separator"><Border Height="1" Margin="6,4" Background="{DynamicResource Line}"/></ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style TargetType="DataGridColumnHeader">
    <Setter Property="Background" Value="{DynamicResource HeaderBg}"/>
    <Setter Property="Foreground" Value="{DynamicResource Muted}"/>
    <Setter Property="FontWeight" Value="SemiBold"/>
    <Setter Property="FontSize" Value="12"/>
    <Setter Property="Padding" Value="12,10"/>
    <Setter Property="BorderBrush" Value="{DynamicResource Line}"/>
    <Setter Property="BorderThickness" Value="0,0,0,1"/>
  </Style>
  <Style TargetType="DataGridCell">
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="DataGridCell">
          <Border Background="Transparent" Padding="12,0"><ContentPresenter VerticalAlignment="Center"/></Border>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style TargetType="DataGridRow">
    <Setter Property="Background" Value="{DynamicResource Card}"/>
    <Setter Property="Foreground" Value="{DynamicResource Text}"/>
    <Setter Property="Height" Value="42"/>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{DynamicResource RowHover}"/></Trigger>
      <Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="{DynamicResource Sel}"/></Trigger>
    </Style.Triggers>
  </Style>
</ResourceDictionary>
'@

# ------------------------------------------------------------------ settings + theme
$script:AppVersion   = '0.4.2'
# GitHub repository that publishes the releases ("owner/repo"). Used by Settings > Check for updates.
$script:UpdateRepo   = 'JCuijon/FasCertManager'
$script:settingsFile = Join-Path $env:APPDATA 'FasCertManager\settings.json'
$script:ThemeMode    = 'system'          # system | light | dark
$script:AutoUpdateCheck = $true          # look for a new release when the app starts
$script:activeOwner  = $null             # window that owns popups (main window or the settings window)
$script:lastStatus   = $null

function Read-Settings {
    try {
        if (Test-Path $script:settingsFile) {
            $j = Get-Content $script:settingsFile -Raw | ConvertFrom-Json
            if ($j.theme -in 'system', 'light', 'dark') { $script:ThemeMode = [string]$j.theme }
            if ($null -ne $j.checkUpdatesOnStart) { $script:AutoUpdateCheck = [bool]$j.checkUpdatesOnStart }
        }
    } catch { }
}
function Save-Settings {
    try {
        $dir = Split-Path $script:settingsFile
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        ConvertTo-Json -InputObject @{ theme = $script:ThemeMode; checkUpdatesOnStart = $script:AutoUpdateCheck } | Set-Content -Path $script:settingsFile -Encoding UTF8
    } catch { }
}

$script:Palettes = @{
    light = @{
        Accent = '#2563EB'; Bg = '#F5F6F8'; Card = '#FFFFFF'; Line = '#E5E7EB'; Text = '#111827'; Muted = '#6B7280'
        Danger = '#DC2626'; DangerBg = '#DC2626'; Input = '#FFFFFF'; Hover = '#EEF2FF'; Sel = '#DBEAFE'
        HeaderBg = '#F9FAFB'; GridLine = '#EEF0F3'; RowHover = '#F3F6FF'; Hint = '#9CA3AF'; ProgTrack = '#E5E7EB'
        BannerBg = '#FFF7E0'; BannerBorder = '#F5C451'; BannerTitle = '#78350F'; BannerText = '#92400E'; BannerIcon = '#B45309'
        EmptyIcon = '#D1D5DB'; Thumb = '#C4C9D2'
    }
    dark = @{
        Accent = '#2F6FED'; Bg = '#0F1217'; Card = '#181C23'; Line = '#2A303B'; Text = '#F3F4F6'; Muted = '#9CA3AF'
        Danger = '#F87171'; DangerBg = '#DC2626'; Input = '#1E232C'; Hover = '#242B38'; Sel = '#1F3A68'
        HeaderBg = '#1E232C'; GridLine = '#232A35'; RowHover = '#202737'; Hint = '#6B7280'; ProgTrack = '#2A303B'
        BannerBg = '#33290F'; BannerBorder = '#7A5A14'; BannerTitle = '#FCD34D'; BannerText = '#F3D58A'; BannerIcon = '#FBBF24'
        EmptyIcon = '#3A4252'; Thumb = '#444C5C'
    }
}

function Get-SystemDark {
    try { return ((Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction Stop).AppsUseLightTheme -eq 0) }
    catch { return $false }
}
function Get-EffectiveDark {
    if ($script:ThemeMode -eq 'dark') { return $true }
    if ($script:ThemeMode -eq 'light') { return $false }
    return [bool](Get-SystemDark)
}

try {
    Add-Type -Namespace Fas -Name Dwm -MemberDefinition '[System.Runtime.InteropServices.DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);'
} catch { }
function Set-TitleBarTheme($win, [bool]$dark) {
    try {
        $h = (New-Object Windows.Interop.WindowInteropHelper $win).Handle
        if ($h -eq [IntPtr]::Zero) { return }
        $v = [int]$dark
        [void][Fas.Dwm]::DwmSetWindowAttribute($h, 20, [ref]$v, 4)   # DWMWA_USE_IMMERSIVE_DARK_MODE
        [void][Fas.Dwm]::DwmSetWindowAttribute($h, 19, [ref]$v, 4)   # same flag on early Windows 10 builds
    } catch { }
}

$script:themedWindows = New-Object System.Collections.ArrayList
function Set-WindowTheme($win) {
    $pal = if ($script:IsDark) { $script:Palettes.dark } else { $script:Palettes.light }
    $bc = New-Object Windows.Media.BrushConverter
    foreach ($k in @($pal.Keys)) { $win.Resources[$k] = $bc.ConvertFromString($pal[$k]) }
    Set-TitleBarTheme $win $script:IsDark
}
function Update-Theme {
    $script:IsDark = [bool](Get-EffectiveDark)
    foreach ($w in @($script:themedWindows)) { Set-WindowTheme $w }
    if ($script:lastStatus) { Set-Status $script:lastStatus[0] $script:lastStatus[1] $script:lastStatus[2] }
}

Read-Settings
$script:IsDark = [bool](Get-EffectiveDark)

function New-Window([string]$xaml) {
    $xaml = $xaml.Replace('<!--RES-->', $sharedResources)
    $reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
    $w = [Windows.Markup.XamlReader]::Load($reader)
    [void]$script:themedWindows.Add($w)
    Set-WindowTheme $w
    $w.Add_SourceInitialized({ param($s, $ev) Set-TitleBarTheme $s $script:IsDark })
    $w.Add_Closed({ param($s, $ev) $script:themedWindows.Remove($s) })
    return $w
}

# ------------------------------------------------------------------ main window
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="FAS Certificate Manager" Width="1180" Height="720" MinWidth="860" MinHeight="480"
        WindowStartupLocation="CenterScreen" Background="{DynamicResource Bg}" Foreground="{DynamicResource Text}" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
  <Window.Resources><!--RES--></Window.Resources>
  <Grid Margin="20">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <!-- header -->
    <Grid Grid.Row="0" Margin="0,0,0,16">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <StackPanel Orientation="Horizontal">
        <Border Width="44" Height="44" CornerRadius="12" Background="{DynamicResource Accent}">
          <TextBlock Style="{StaticResource Ico}" Text="&#xEB95;" Foreground="White" FontSize="22" HorizontalAlignment="Center"/>
        </Border>
        <StackPanel Margin="14,0,0,0" VerticalAlignment="Center">
          <TextBlock Text="FAS Certificate Manager" FontSize="20" FontWeight="SemiBold" Foreground="{DynamicResource Text}"/>
          <StackPanel Orientation="Horizontal" Margin="0,2,0,0">
            <TextBlock Style="{StaticResource Ico}" Text="&#xE968;" FontSize="12" Foreground="{DynamicResource Muted}" Margin="0,0,6,0"/>
            <TextBlock x:Name="ServerLabel" Text="Not connected" Foreground="{DynamicResource Muted}"/>
          </StackPanel>
        </StackPanel>
      </StackPanel>
      <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
        <Button x:Name="BtnConnect" Style="{StaticResource Btn}" Margin="0,0,8,0">
          <StackPanel Orientation="Horizontal">
            <TextBlock Style="{StaticResource Ico}" Text="&#xE839;" Margin="0,0,8,0"/><TextBlock Text="Connect"/>
          </StackPanel>
        </Button>
        <Button x:Name="BtnRefresh" Style="{StaticResource BtnPrimary}">
          <StackPanel Orientation="Horizontal">
            <TextBlock Style="{StaticResource Ico}" Text="&#xE72C;" Margin="0,0,8,0"/><TextBlock Text="Refresh"/>
          </StackPanel>
        </Button>
        <Button x:Name="BtnSettings" Style="{StaticResource Btn}" Margin="8,0,0,0" Padding="11,8" ToolTip="Settings">
          <TextBlock Style="{StaticResource Ico}" Text="&#xE713;"/>
        </Button>
      </StackPanel>
    </Grid>

    <!-- admin banner -->
    <Border x:Name="AdminBanner" Grid.Row="1" Visibility="Collapsed" Background="{DynamicResource BannerBg}" BorderBrush="{DynamicResource BannerBorder}"
            BorderThickness="1" CornerRadius="10" Padding="14,10" Margin="0,0,0,14">
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <TextBlock Style="{StaticResource Ico}" Text="&#xE7BA;" Foreground="{DynamicResource BannerIcon}" FontSize="20" Margin="0,0,12,0"/>
        <StackPanel Grid.Column="1" VerticalAlignment="Center">
          <TextBlock Text="Not running as administrator" FontWeight="SemiBold" Foreground="{DynamicResource BannerTitle}"/>
          <TextBlock Text="Start this app as administrator to see all user certificates on the FAS server." Foreground="{DynamicResource BannerText}" TextWrapping="Wrap"/>
        </StackPanel>
        <Button x:Name="BtnElevate" Grid.Column="2" Style="{StaticResource Btn}" Margin="12,0,0,0" Padding="12,6">
          <StackPanel Orientation="Horizontal">
            <TextBlock Style="{StaticResource Ico}" Text="&#xEA18;" Margin="0,0,8,0" FontSize="14"/><TextBlock Text="Restart as administrator"/>
          </StackPanel>
        </Button>
        <Button x:Name="BtnCloseBanner" Grid.Column="3" Style="{StaticResource Btn}" Margin="6,0,0,0" Padding="9,6" Background="Transparent" BorderBrush="Transparent">
          <TextBlock Style="{StaticResource Ico}" Text="&#xE711;" FontSize="12"/>
        </Button>
      </Grid>
    </Border>

    <!-- grid card -->
    <Border Grid.Row="2" Background="{DynamicResource Card}" BorderBrush="{DynamicResource Line}" BorderThickness="1" CornerRadius="12">
      <Grid>
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
        <Grid Margin="14,12">
          <Grid.ColumnDefinitions><ColumnDefinition Width="320"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Grid>
            <TextBox x:Name="SearchBox" Padding="34,8,10,8"/>
            <TextBlock Style="{StaticResource Ico}" Text="&#xE721;" Foreground="{DynamicResource Muted}" Margin="12,0,0,0" FontSize="14" IsHitTestVisible="False"/>
            <TextBlock x:Name="SearchHint" Text="Search user, rule, definition..." Foreground="{DynamicResource Hint}" Margin="36,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          </Grid>
          <TextBlock x:Name="CountLabel" Grid.Column="1" HorizontalAlignment="Right" VerticalAlignment="Center" Foreground="{DynamicResource Muted}"/>
        </Grid>
        <Grid Grid.Row="1">
          <DataGrid x:Name="Grid" AutoGenerateColumns="False" IsReadOnly="True" CanUserAddRows="False" CanUserDeleteRows="False"
                    SelectionMode="Extended" SelectionUnit="FullRow" HeadersVisibility="Column" GridLinesVisibility="Horizontal"
                    HorizontalGridLinesBrush="{DynamicResource GridLine}" BorderThickness="0" Background="{DynamicResource Card}" RowHeaderWidth="0"
                    CanUserResizeRows="False" ColumnWidth="*">
            <DataGrid.Columns>
              <DataGridTextColumn Header="USER (UPN)" Binding="{Binding UserPrincipalName}" Width="2*"/>
              <DataGridTextColumn Header="RULE" Binding="{Binding Rule}" Width="*"/>
              <DataGridTextColumn Header="CERTIFICATE DEFINITION" Binding="{Binding CertificateDefinition}" Width="1.4*"/>
              <DataGridTextColumn Header="SECURITY CONTEXT" Binding="{Binding SecurityContext}" Width="1.2*"/>
              <DataGridTextColumn Header="EXPIRES" Binding="{Binding Expiry}" Width="1.2*"/>
              <DataGridTextColumn Header="SERIAL NUMBER" Binding="{Binding Serial}" Width="1.6*"/>
            </DataGrid.Columns>
            <DataGrid.ContextMenu>
              <ContextMenu x:Name="Ctx">
                <MenuItem x:Name="MiShow" Header="Show certificate">
                  <MenuItem.Icon><TextBlock Style="{StaticResource Ico}" Text="&#xE7B3;"/></MenuItem.Icon>
                </MenuItem>
                <MenuItem x:Name="MiExport" Header="Export certificate...">
                  <MenuItem.Icon><TextBlock Style="{StaticResource Ico}" Text="&#xE78C;"/></MenuItem.Icon>
                </MenuItem>
                <Separator/>
                <MenuItem x:Name="MiDelete" Header="Delete certificate">
                  <MenuItem.Icon><TextBlock Style="{StaticResource Ico}" Text="&#xE74D;" Foreground="{DynamicResource Danger}"/></MenuItem.Icon>
                </MenuItem>
              </ContextMenu>
            </DataGrid.ContextMenu>
          </DataGrid>
          <StackPanel x:Name="EmptyState" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed" IsHitTestVisible="False">
            <TextBlock Style="{StaticResource Ico}" Text="&#xEB95;" FontSize="42" Foreground="{DynamicResource EmptyIcon}" HorizontalAlignment="Center"/>
            <TextBlock x:Name="EmptyText" Text="No certificates found" Foreground="{DynamicResource Muted}" Margin="0,10,0,0" HorizontalAlignment="Center"/>
          </StackPanel>
        </Grid>
      </Grid>
    </Border>

    <!-- status bar -->
    <Grid Grid.Row="3" Margin="2,14,2,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="260"/></Grid.ColumnDefinitions>
      <StackPanel Orientation="Horizontal">
        <TextBlock x:Name="StatusIcon" Style="{StaticResource Ico}" Text="&#xE73E;" FontSize="13" Foreground="{DynamicResource Muted}" Margin="0,0,8,0"/>
        <TextBlock x:Name="StatusText" Text="Ready" Foreground="{DynamicResource Muted}" VerticalAlignment="Center"/>
      </StackPanel>
      <ProgressBar x:Name="Progress" Grid.Column="1" Minimum="0" Maximum="100" Value="0" Visibility="Hidden" VerticalAlignment="Center"/>
    </Grid>

    <!-- update notification -->
    <Border x:Name="UpdateToast" Grid.RowSpan="4" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,0,46"
            Visibility="Collapsed" MaxWidth="340" Background="{DynamicResource Card}" BorderBrush="{DynamicResource Line}"
            BorderThickness="1" CornerRadius="12" Padding="14,12">
      <Border.Effect><DropShadowEffect BlurRadius="18" ShadowDepth="3" Opacity="0.25"/></Border.Effect>
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <Border Width="34" Height="34" CornerRadius="10" Background="{DynamicResource Sel}" VerticalAlignment="Top">
          <TextBlock Style="{StaticResource Ico}" Text="&#xE896;" Foreground="{DynamicResource Accent}" HorizontalAlignment="Center"/>
        </Border>
        <StackPanel Grid.Column="1" Margin="12,0,10,0">
          <TextBlock Text="Update available" FontWeight="SemiBold"/>
          <TextBlock x:Name="UpdToastText" Foreground="{DynamicResource Muted}" TextWrapping="Wrap" Margin="0,2,0,10"/>
          <StackPanel Orientation="Horizontal">
            <Button x:Name="BtnToastDownload" Style="{StaticResource BtnPrimary}" Padding="12,6" Content="Download"/>
          </StackPanel>
        </StackPanel>
        <Button x:Name="BtnToastClose" Grid.Column="2" Style="{StaticResource Btn}" Padding="7,5" Background="Transparent"
                BorderBrush="Transparent" VerticalAlignment="Top" ToolTip="Dismiss">
          <TextBlock Style="{StaticResource Ico}" Text="&#xE711;" FontSize="11"/>
        </Button>
      </Grid>
    </Border>
  </Grid>
</Window>
'@

$window       = New-Window $mainXaml
$ui = @{}
foreach ($n in 'ServerLabel','BtnConnect','BtnRefresh','BtnSettings','AdminBanner','BtnElevate','BtnCloseBanner','SearchBox','SearchHint',
               'UpdateToast','UpdToastText','BtnToastDownload','BtnToastClose','CountLabel','Grid','MiShow','MiExport','MiDelete','EmptyState','EmptyText','StatusIcon','StatusText','Progress') {
    $ui[$n] = $window.FindName($n)
}

# ------------------------------------------------------------------ state
$script:conn    = @{ Address = (Resolve-ServerName $Server); UserName = $null; Password = $null; Max = 5000 }
$script:rows    = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$script:phase   = 'idle'
$script:ps      = $null
$script:async   = $null
$script:pending = @()
$script:fillIdx = 0
$ui.Grid.ItemsSource = $script:rows

# ------------------------------------------------------------------ helpers
function Get-Prop($obj, [string[]]$names) {
    foreach ($n in $names) {
        $p = $obj.PSObject.Properties[$n]
        if ($p -and $null -ne $p.Value -and "$($p.Value)" -ne '') { return $p.Value }
    }
    return ''
}

function Get-CertInfo($raw) {
    # Returns @{ Bytes = byte[]; Cert = X509Certificate2 } or $null when FAS did not return certificate data.
    try {
        $data = Get-Prop $raw @('Certificate', 'CertificateData', 'RawData', 'Data')
        if (-not $data) { return $null }
        $bytes = $null
        if ($data -is [byte[]]) {
            $bytes = $data
            if ($bytes.Length -gt 0 -and $bytes[0] -ne 0x30) { $data = [Text.Encoding]::ASCII.GetString($bytes); $bytes = $null }
        }
        if (-not $bytes) {
            $b64 = ([string]$data) -replace '-----[A-Z ]+-----', '' -replace '\s', ''
            $bytes = [Convert]::FromBase64String($b64)
        }
        $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2 (, $bytes)
        return @{ Bytes = $cert.RawData; Cert = $cert }
    }
    catch { return $null }
}

function ConvertTo-Row($o) {
    $info       = Get-CertInfo $o
    $expiry     = Get-Prop $o @('Expiry', 'ExpiryDate', 'NotAfter', 'ValidTo')
    $serial     = Get-Prop $o @('SerialNumber', 'Serial')
    $thumb      = Get-Prop $o @('Thumbprint')
    if ($info) {
        if (-not $expiry) { $expiry = $info.Cert.NotAfter }
        if (-not $serial) { $serial = $info.Cert.SerialNumber }
        if (-not $thumb)  { $thumb  = $info.Cert.Thumbprint }
    }
    if ($expiry -is [datetime]) { $expiry = $expiry.ToString('yyyy-MM-dd HH:mm') }
    [pscustomobject]@{
        UserPrincipalName     = [string](Get-Prop $o @('UserPrincipalName', 'UPN'))
        Rule                  = [string](Get-Prop $o @('Rule', 'Role'))
        CertificateDefinition = [string](Get-Prop $o @('CertificateDefinition'))
        SecurityContext       = [string](Get-Prop $o @('SecurityContext'))
        Expiry                = [string]$expiry
        Serial                = [string]$serial
        Thumbprint            = [string]$thumb
        Raw                   = $o
    }
}

function Set-Status([string]$text, [string]$glyph = [string][char]0xE73E, [string]$color = '#6B7280') {
    $script:lastStatus = @($text, $glyph, $color)
    if ($script:IsDark) {
        $lift = @{ '#6B7280' = '#9CA3AF'; '#059669' = '#34D399'; '#DC2626' = '#F87171'; '#2563EB' = '#60A5FA' }
        if ($lift.ContainsKey($color)) { $color = $lift[$color] }
    }
    $ui.StatusText.Text = $text
    $ui.StatusIcon.Text = $glyph
    $brush = [Windows.Media.BrushConverter]::new().ConvertFromString($color)
    $ui.StatusText.Foreground = $brush
    $ui.StatusIcon.Foreground = $brush
}

function Update-Counts {
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:rows)
    $shown = @($view).Count
    $total = $script:rows.Count
    $ui.CountLabel.Text = if ($shown -ne $total) { "$shown of $total certificates" } else { "$total certificate(s)" }
    $busy = $script:phase -ne 'idle'
    $ui.EmptyState.Visibility = if (-not $busy -and $shown -eq 0) { 'Visible' } else { 'Collapsed' }
    $ui.EmptyText.Text = if ($total -gt 0) { 'No certificates match your search' } else { 'No certificates found' }
}

function Set-Busy([bool]$busy) {
    $ui.BtnRefresh.IsEnabled = -not $busy
    $ui.BtnConnect.IsEnabled = -not $busy
    $ui.Grid.IsEnabled       = -not $busy
    $ui.Progress.Visibility  = if ($busy) { 'Visible' } else { 'Hidden' }
}

$dialogXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="480" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False"
        WindowStartupLocation="CenterOwner" Background="{DynamicResource Bg}" Foreground="{DynamicResource Text}" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
  <Window.Resources><!--RES--></Window.Resources>
  <Grid Margin="26,24,26,22">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <Border x:Name="Badge" Width="46" Height="46" CornerRadius="23" VerticalAlignment="Top">
        <TextBlock x:Name="BadgeGlyph" Style="{StaticResource Ico}" FontSize="22" HorizontalAlignment="Center"/>
      </Border>
      <StackPanel Grid.Column="1" Margin="16,0,0,0">
        <TextBlock x:Name="Heading" FontSize="17" FontWeight="SemiBold" Foreground="{DynamicResource Text}" TextWrapping="Wrap" Margin="0,2,0,0"/>
        <ScrollViewer MaxHeight="280" VerticalScrollBarVisibility="Auto" Margin="0,8,0,0">
          <TextBlock x:Name="Message" Foreground="{DynamicResource Muted}" TextWrapping="Wrap" LineHeight="20"/>
        </ScrollViewer>
        <Border x:Name="DetailCard" Visibility="Collapsed" Background="{DynamicResource Card}" BorderBrush="{DynamicResource Line}" BorderThickness="1"
                CornerRadius="10" Padding="14,10" Margin="0,14,0,0">
          <StackPanel x:Name="DetailPanel"/>
        </Border>
      </StackPanel>
    </Grid>
    <StackPanel Grid.Row="1" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,24,0,0">
      <Button x:Name="BtnNo" Style="{StaticResource Btn}" MinWidth="96" Margin="0,0,8,0"/>
      <Button x:Name="BtnYes" Style="{StaticResource BtnPrimary}" MinWidth="96"/>
    </StackPanel>
  </Grid>
</Window>
'@

function Show-Dialog {
    param(
        [string]$Title = 'FAS Certificate Manager',
        [string]$Heading,
        [string]$Message,
        [ValidateSet('info', 'warning', 'error', 'danger')][string]$Kind = 'info',
        [ValidateSet('OK', 'YesNo')][string]$Buttons = 'OK',
        [string]$YesText = 'Yes',
        [string]$NoText = 'No',
        [object[]]$Details
    )
    $dlg = New-Window $dialogXaml
    $dlg.Owner = $(if ($script:activeOwner) { $script:activeOwner } else { $window })
    $dlg.Title = $Title

    $palette = if ($script:IsDark) {
        @{
            info    = @('#1F3A68', '#60A5FA', [string][char]0xE946)
            warning = @('#4A3510', '#FBBF24', [string][char]0xE7BA)
            error   = @('#4A1D1D', '#F87171', [string][char]0xEA39)
            danger  = @('#4A1D1D', '#F87171', [string][char]0xE74D)
        }[$Kind]
    } else {
        @{
            info    = @('#DBEAFE', '#2563EB', [string][char]0xE946)
            warning = @('#FEF3C7', '#D97706', [string][char]0xE7BA)
            error   = @('#FEE2E2', '#DC2626', [string][char]0xEA39)
            danger  = @('#FEE2E2', '#DC2626', [string][char]0xE74D)
        }[$Kind]
    }
    $conv = New-Object Windows.Media.BrushConverter
    $dlg.FindName('Badge').Background      = $conv.ConvertFromString($palette[0])
    $dlg.FindName('BadgeGlyph').Foreground = $conv.ConvertFromString($palette[1])
    $dlg.FindName('BadgeGlyph').Text       = $palette[2]
    $dlg.FindName('Heading').Text          = $(if ($Heading) { $Heading } else { $Title })
    $dlg.FindName('Message').Text          = $Message

    if ($Details) {
        $panel = $dlg.FindName('DetailPanel')
        foreach ($d in $Details) {
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'
            $tb.Margin = '0,2'
            $r1 = New-Object Windows.Documents.Run ("$($d.Label):  ")
            $r1.Foreground = $conv.ConvertFromString($(if ($script:IsDark) { '#9CA3AF' } else { '#6B7280' }))
            $r2 = New-Object Windows.Documents.Run ([string]$d.Value)
            $r2.FontWeight = 'SemiBold'
            [void]$tb.Inlines.Add($r1); [void]$tb.Inlines.Add($r2)
            [void]$panel.Children.Add($tb)
        }
        $dlg.FindName('DetailCard').Visibility = 'Visible'
    }

    $btnYes = $dlg.FindName('BtnYes'); $btnNo = $dlg.FindName('BtnNo')
    if ($Buttons -eq 'YesNo') {
        $btnYes.Content = $YesText; $btnNo.Content = $NoText
        $btnNo.IsCancel = $true; $btnNo.IsDefault = $true          # safe default: the non-destructive button
        if ($Kind -in 'danger', 'error') { $btnYes.Style = $dlg.FindResource('BtnDanger') }
        $btnYes.Add_Click({ $dlg.Tag = 'Yes'; $dlg.Close() }.GetNewClosure())
        $btnNo.Add_Click({ $dlg.Tag = 'No'; $dlg.Close() }.GetNewClosure())
    }
    else {
        $btnNo.Visibility = 'Collapsed'
        $btnYes.Content = 'OK'; $btnYes.IsDefault = $true; $btnYes.IsCancel = $true
        $btnYes.Add_Click({ $dlg.Tag = 'OK'; $dlg.Close() }.GetNewClosure())
    }
    [void]$dlg.ShowDialog()
    if ($dlg.Tag) { return $dlg.Tag }
    return $(if ($Buttons -eq 'YesNo') { 'No' } else { 'OK' })
}

# Drop-in replacement for [MessageBox]::Show - same look as the rest of the app
function Show-Msg([string]$text, [string]$title = 'FAS Certificate Manager', [string]$button = 'OK', [string]$icon = 'Information') {
    $kind = switch ($icon) { 'Warning' { 'warning' } 'Error' { 'error' } default { 'info' } }
    Show-Dialog -Title $title -Heading $title -Message $text -Kind $kind -Buttons $button
}

# ------------------------------------------------------------------ refresh (async fetch + progress)
$fetchScript = {
    param($Address, $User, $Pass, $Max)
    $ErrorActionPreference = 'Stop'
    if (-not (Get-Command Get-FasUserCertificate -ErrorAction SilentlyContinue)) {
        try { Add-PSSnapin Citrix.Authentication.FederatedAuthenticationService.V1 }
        catch { Import-Module Citrix.Authentication.FederatedAuthenticationService.V1 }
    }
    $p = @{ Address = $Address; MaximumRecordCount = $Max }
    if ($User) { $p.UserName = $User; $p.Password = $Pass }
    Get-FasUserCertificate @p
}

function Start-Refresh {
    if ($script:phase -ne 'idle') { return }
    if (-not (Initialize-Fas)) {
        Show-Msg ("The Citrix FAS PowerShell module could not be loaded.`n`n$($script:FasLoadError)`n`nRun this app on a FAS server or a machine with the FAS administration tools installed.") 'Citrix FAS module not found' 'OK' 'Error'
        Set-Status 'Citrix FAS module not available' ([string][char]0xE783) '#DC2626'
        return
    }
    $script:rows.Clear()
    $ui.StatusText.ToolTip = $null
    $script:phase = 'fetch'
    Set-Busy $true
    $ui.Progress.IsIndeterminate = $true
    Set-Status "Contacting $($script:conn.Address)..." ([string][char]0xE895) '#2563EB'
    Update-Counts

    $script:ps = [powershell]::Create()
    [void]$script:ps.AddScript($fetchScript).AddArgument($script:conn.Address).AddArgument($script:conn.UserName).AddArgument($script:conn.Password).AddArgument($script:conn.Max)
    $script:async = $script:ps.BeginInvoke()
    $timer.Start()
}

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(60)
$timer.Add_Tick({
    if ($script:phase -eq 'fetch') {
        if (-not $script:async.IsCompleted) { return }
        $err = $null
        try { $result = @($script:ps.EndInvoke($script:async)) }
        catch { $err = $_.Exception.InnerException; if (-not $err) { $err = $_.Exception } }
        if (-not $err -and $script:ps.Streams.Error.Count -gt 0) { $err = $script:ps.Streams.Error[0].Exception }
        $script:ps.Dispose(); $script:ps = $null

        if ($err) {
            $timer.Stop(); $script:phase = 'idle'
            $ui.Progress.IsIndeterminate = $false
            Set-Busy $false; Update-Counts
            # No popup: short message in the status bar, full details in its tooltip
            $short = if ($err.Message -match 'Access Denied') {
                if ($script:IsAdmin) { 'Access denied - your account is not authorized on this FAS server (try Connect with alternate credentials)' }
                else { 'Access denied - start the app as administrator or use alternate credentials' }
            } elseif ($err.Message -match 'endpoint|EndpointNotFound|actively refused|could not connect|timed out') {
                'Cannot reach the FAS server - check the server name'
            } else { 'Could not read certificates from the FAS server' }
            Set-Status "$($script:conn.Address): $short" ([string][char]0xE783) '#DC2626'
            $ui.StatusText.ToolTip = $err.Message
            $ui.ServerLabel.Text = "$($script:conn.Address)  (not connected)"
            return
        }
        $script:pending = @($result | Where-Object { $_ })
        $script:fillIdx = 0
        $script:phase = 'fill'
        $ui.Progress.IsIndeterminate = $false
        $ui.Progress.Value = 0
        return
    }

    if ($script:phase -eq 'fill') {
        $total = $script:pending.Count
        $end = [Math]::Min($script:fillIdx + 25, $total)
        for ($i = $script:fillIdx; $i -lt $end; $i++) { $script:rows.Add((ConvertTo-Row $script:pending[$i])) }
        $script:fillIdx = $end
        if ($total -gt 0) {
            $ui.Progress.Value = [int](100 * $end / $total)
            Set-Status "Loading certificates... $end of $total" ([string][char]0xE895) '#2563EB'
        }
        if ($end -ge $total) {
            $timer.Stop(); $script:phase = 'idle'; $script:pending = @()
            Set-Busy $false; Update-Counts
            $ui.ServerLabel.Text = $script:conn.Address
            Add-ServerHistory $script:conn.Address      # remember for the Connect drop-down
            $note = if ($script:rows.Count -ge $script:conn.Max) { " (limit of $($script:conn.Max) reached)" } else { '' }
            Set-Status "Loaded $total certificate(s) from $($script:conn.Address) at $(Get-Date -Format 'HH:mm:ss')$note" ([string][char]0xE73E) '#059669'
        }
    }
})

# ------------------------------------------------------------------ connect dialog
$connectXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Connect to FAS server" Width="460" SizeToContent="Height" ResizeMode="NoResize"
        WindowStartupLocation="CenterOwner" Background="{DynamicResource Bg}" Foreground="{DynamicResource Text}" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
  <Window.Resources><!--RES--></Window.Resources>
  <StackPanel Margin="24">
    <StackPanel Orientation="Horizontal" Margin="0,0,0,18">
      <Border Width="38" Height="38" CornerRadius="10" Background="{DynamicResource Accent}">
        <TextBlock Style="{StaticResource Ico}" Text="&#xE839;" Foreground="White" FontSize="18" HorizontalAlignment="Center"/>
      </Border>
      <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
        <TextBlock Text="Connect to FAS server" FontSize="16" FontWeight="SemiBold"/>
        <TextBlock Text="Enter the FQDN or hostname of the FAS server" Foreground="{DynamicResource Muted}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock Text="Server address" FontWeight="SemiBold" Margin="0,0,0,6"/>
    <ComboBox x:Name="TbServer" IsEditable="True" Height="38"/>
    <TextBlock Text="Maximum number of certificates" FontWeight="SemiBold" Margin="0,14,0,6"/>
    <TextBox x:Name="TbMax" Text="5000"/>
    <CheckBox x:Name="CbCreds" Content="Use alternate credentials" Margin="0,16,0,0"/>
    <StackPanel x:Name="CredPanel" Visibility="Collapsed" Margin="0,10,0,0">
      <TextBlock Text="User name" FontWeight="SemiBold" Margin="0,0,0,6"/>
      <TextBox x:Name="TbUser"/>
      <TextBlock Text="Password" FontWeight="SemiBold" Margin="0,12,0,6"/>
      <PasswordBox x:Name="TbPass"/>
    </StackPanel>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,24,0,0">
      <Button x:Name="BtnCancel" Content="Cancel" Style="{StaticResource Btn}" Margin="0,0,8,0" IsCancel="True"/>
      <Button x:Name="BtnOk" Style="{StaticResource BtnPrimary}" IsDefault="True">
        <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE839;" Margin="0,0,8,0"/><TextBlock Text="Connect"/></StackPanel>
      </Button>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-ConnectDialog {
    $dlg = New-Window $connectXaml
    $dlg.Owner = $window
    $tbServer = $dlg.FindName('TbServer'); $tbMax = $dlg.FindName('TbMax'); $cb = $dlg.FindName('CbCreds')
    $panel = $dlg.FindName('CredPanel'); $tbUser = $dlg.FindName('TbUser'); $tbPass = $dlg.FindName('TbPass')
    $tbServer.ItemsSource = @(Get-KnownServers)
    $tbServer.Text = $script:conn.Address
    $tbMax.Text = [string]$script:conn.Max
    if ($script:conn.UserName) { $cb.IsChecked = $true; $panel.Visibility = 'Visible'; $tbUser.Text = $script:conn.UserName }
    $cb.Add_Click({ $panel.Visibility = if ($cb.IsChecked) { 'Visible' } else { 'Collapsed' } }.GetNewClosure())
    $dlg.Tag = $null
    $localName = Get-LocalServerName
    $dlg.FindName('BtnCancel').Add_Click({ $dlg.Close() }.GetNewClosure())
    $dlg.FindName('BtnOk').Add_Click({
        $addr = $tbServer.Text.Trim()
        if (-not $addr) { [Windows.MessageBox]::Show($dlg, 'Please enter a server name.', 'Connect', 'OK', 'Warning') | Out-Null; return }
        if ($addr -in @('localhost', '.', '127.0.0.1', '::1')) { $addr = $localName }
        $max = 0
        if (-not [int]::TryParse($tbMax.Text, [ref]$max) -or $max -lt 1) { $max = 5000 }
        $useCreds = ([bool]$cb.IsChecked) -and ($tbUser.Text.Trim() -ne '')
        # NOTE: result is handed back through $dlg.Tag - $script: variables are not visible inside GetNewClosure() handlers
        $dlg.Tag = @{
            Address  = $addr
            Max      = $max
            UserName = $(if ($useCreds) { $tbUser.Text.Trim() } else { $null })
            Password = $(if ($useCreds) { $tbPass.Password } else { $null })
        }
        $dlg.Close()
    }.GetNewClosure())
    $tbServer.Focus() | Out-Null
    [void]$dlg.ShowDialog()
    return $dlg.Tag
}

# ------------------------------------------------------------------ details window
$detailsXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Certificate details" Width="700" Height="560" MinWidth="520" MinHeight="380"
        WindowStartupLocation="CenterOwner" Background="{DynamicResource Bg}" Foreground="{DynamicResource Text}" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
  <Window.Resources><!--RES--></Window.Resources>
  <Grid Margin="20">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <StackPanel Orientation="Horizontal" Margin="0,0,0,14">
      <Border Width="38" Height="38" CornerRadius="10" Background="{DynamicResource Accent}">
        <TextBlock Style="{StaticResource Ico}" Text="&#xE7B3;" Foreground="White" FontSize="18" HorizontalAlignment="Center"/>
      </Border>
      <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
        <TextBlock x:Name="Title1" FontSize="16" FontWeight="SemiBold"/>
        <TextBlock x:Name="Title2" Foreground="{DynamicResource Muted}"/>
      </StackPanel>
    </StackPanel>
    <Border Grid.Row="1" Background="{DynamicResource Card}" BorderBrush="{DynamicResource Line}" BorderThickness="1" CornerRadius="12">
      <DataGrid x:Name="Props" AutoGenerateColumns="False" IsReadOnly="True" HeadersVisibility="Column" GridLinesVisibility="Horizontal"
                HorizontalGridLinesBrush="{DynamicResource GridLine}" BorderThickness="0" Background="{DynamicResource Card}" RowHeaderWidth="0" SelectionUnit="FullRow">
        <DataGrid.Columns>
          <DataGridTextColumn Header="PROPERTY" Binding="{Binding Name}" Width="200"/>
          <DataGridTextColumn Header="VALUE" Binding="{Binding Value}" Width="*">
            <DataGridTextColumn.ElementStyle><Style TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="Padding" Value="0,6"/></Style></DataGridTextColumn.ElementStyle>
          </DataGridTextColumn>
        </DataGrid.Columns>
      </DataGrid>
    </Border>
    <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
      <Button x:Name="BtnCopy" Style="{StaticResource Btn}" Margin="0,0,8,0">
        <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE8C8;" Margin="0,0,8,0"/><TextBlock Text="Copy"/></StackPanel>
      </Button>
      <Button x:Name="BtnClose" Content="Close" Style="{StaticResource BtnPrimary}" IsCancel="True"/>
    </StackPanel>
  </Grid>
</Window>
'@

function Show-Details($row) {
    $dlg = New-Window $detailsXaml
    $dlg.Owner = $window
    $dlg.FindName('Title1').Text = if ($row.UserPrincipalName) { $row.UserPrincipalName } else { 'User certificate' }
    $dlg.FindName('Title2').Text = "Rule: $($row.Rule)    |    Server: $($script:conn.Address)"

    $list = New-Object 'System.Collections.Generic.List[object]'
    foreach ($p in @($row.Raw.PSObject.Properties)) {
        # some FAS properties can throw when read - never let one property break the window
        try {
            $v = $p.Value
            if ($v -is [byte[]]) { $v = "[binary data, $($v.Length) bytes]" }
            elseif ($v -is [string] -and $v.Length -gt 400) { $v = $v.Substring(0, 400) + '...' }
            elseif ($v -is [System.Collections.IEnumerable] -and $v -isnot [string]) { $v = (@($v) -join ', ') }
            $list.Add([pscustomobject]@{ Name = [string]$p.Name; Value = [string]$v })
        }
        catch { $list.Add([pscustomobject]@{ Name = [string]$p.Name; Value = '(unreadable)' }) }
    }
    # fallback: always show the values from the grid row, even if the raw object had nothing readable
    if ($list.Count -eq 0) {
        foreach ($n in 'UserPrincipalName', 'Rule', 'CertificateDefinition', 'SecurityContext', 'Expiry', 'Serial', 'Thumbprint') {
            $list.Add([pscustomobject]@{ Name = $n; Value = [string]$row.$n })
        }
    }
    $info = Get-CertInfo $row.Raw
    if ($info) {
        $c = $info.Cert
        $list.Add([pscustomobject]@{ Name = '--- X.509 ---'; Value = '' })
        $list.Add([pscustomobject]@{ Name = 'Subject';       Value = $c.Subject })
        $list.Add([pscustomobject]@{ Name = 'Issuer';        Value = $c.Issuer })
        $list.Add([pscustomobject]@{ Name = 'Valid from';    Value = $c.NotBefore.ToString('yyyy-MM-dd HH:mm:ss') })
        $list.Add([pscustomobject]@{ Name = 'Valid to';      Value = $c.NotAfter.ToString('yyyy-MM-dd HH:mm:ss') })
        $list.Add([pscustomobject]@{ Name = 'Serial number'; Value = $c.SerialNumber })
        $list.Add([pscustomobject]@{ Name = 'Thumbprint';    Value = $c.Thumbprint })
        $list.Add([pscustomobject]@{ Name = 'Signature alg.'; Value = $c.SignatureAlgorithm.FriendlyName })
    }
    $dlg.FindName('Props').ItemsSource = $list
    $dlg.FindName('BtnClose').Add_Click({ $dlg.Close() }.GetNewClosure())
    $dlg.FindName('BtnCopy').Add_Click({
        [Windows.Clipboard]::SetText((($list | ForEach-Object { "$($_.Name): $($_.Value)" }) -join "`r`n"))
    }.GetNewClosure())
    [void]$dlg.ShowDialog()
}

# ------------------------------------------------------------------ actions
function Get-SelectedRows { return , @($ui.Grid.SelectedItems) }   # unary comma keeps a single row an array

function Invoke-Show {
    try {
        $sel = @(Get-SelectedRows)
        $first = $ui.Grid.SelectedItem
        if (-not $first -and $sel.Count -gt 0) { $first = $sel[0] }
        if ($first) { Show-Details $first }
    }
    catch {
        # event-handler errors are otherwise swallowed silently - surface them
        Show-Msg "Could not show the certificate:`n`n$($_.Exception.Message)`n`n$($_.ScriptStackTrace)" 'Show certificate' 'OK' 'Error'
    }
}

function Invoke-Export {
    foreach ($row in (Get-SelectedRows)) {
        $info = Get-CertInfo $row.Raw
        $safe = (($row.UserPrincipalName -replace '[\\/:*?"<>|@]', '_') + '_' + $row.Serial).Trim('_')
        if (-not $safe) { $safe = 'fas-certificate' }

        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Title = 'Export certificate - choose save location'
        $dlg.InitialDirectory = [Environment]::GetFolderPath('MyDocuments')
        $dlg.FileName = $safe
        $dlg.OverwritePrompt = $true
        if ($info) {
            $dlg.Filter = 'Base-64 encoded X.509 (*.cer)|*.cer|DER encoded binary X.509 (*.cer)|*.cer'
            $dlg.FilterIndex = 1
            $dlg.DefaultExt = '.cer'
        }
        else {
            $dlg.Filter = 'Text file (*.txt)|*.txt|All files (*.*)|*.*'
            $dlg.DefaultExt = '.txt'
        }
        if (-not $dlg.ShowDialog($window)) { continue }

        try {
            if ($info) {
                if ($dlg.FilterIndex -eq 1) {
                    # Base-64 encoded .cer (same as "Base-64 encoded X.509" in the Windows export wizard)
                    $b64 = [Convert]::ToBase64String($info.Bytes, [Base64FormattingOptions]::InsertLineBreaks)
                    $text = "-----BEGIN CERTIFICATE-----`r`n$b64`r`n-----END CERTIFICATE-----`r`n"
                    [IO.File]::WriteAllText($dlg.FileName, $text, [Text.Encoding]::ASCII)
                }
                else { [IO.File]::WriteAllBytes($dlg.FileName, $info.Bytes) }
                Set-Status "Exported certificate to $($dlg.FileName)" ([string][char]0xE73E) '#059669'
            }
            else {
                $txt = ($row.Raw | Format-List * | Out-String)
                [IO.File]::WriteAllText($dlg.FileName, $txt, [Text.Encoding]::UTF8)
                Show-Msg "FAS did not return the certificate body for this entry, so its properties were exported as text instead." 'Export' 'OK' 'Information'
                Set-Status "Exported properties to $($dlg.FileName)" ([string][char]0xE73E) '#059669'
            }
        }
        catch { Show-Msg "Export failed:`n`n$($_.Exception.Message)" 'Export error' 'OK' 'Error' }
    }
}

function Get-ShortName([string]$n) { return ($n -split '\.')[0].ToLower() }

# Returns the failover server(s) for a certificate row (never the server we are connected to).
$script:failoverError = $null

# value of a property -> server name (handles plain strings and objects with Address/Name/Server)
function ConvertTo-ServerName($v) {
    if ($null -eq $v) { return $null }
    if ($v -is [string]) { return $v.Trim() }
    foreach ($n in 'Address', 'Server', 'Name', 'HostName') {
        $p = $v.PSObject.Properties[$n]
        if ($p -and $p.Value -is [string] -and $p.Value) { return $p.Value.Trim() }
    }
    return ([string]$v).Trim()
}

function Get-FailoverServers($row) {
    $found = @()
    # 1) the certificate object itself may carry the failover server
    foreach ($prop in $row.Raw.PSObject.Properties) {
        if ($prop.Name -match 'Failover' -and $prop.Value) { foreach ($x in @($prop.Value)) { $found += (ConvertTo-ServerName $x) } }
    }
    # 2) otherwise ask FAS which servers (primary + failover) are assigned to this user - same call as running
    #    "Get-FasServerForUser -UserPrincipalNames <upn>" by hand
    if ($found.Count -eq 0 -and $row.UserPrincipalName -and (Initialize-Fas)) {
        $cmd = Get-Command Get-FasServerForUser -ErrorAction SilentlyContinue
        if (-not $cmd) { $script:failoverError = 'Get-FasServerForUser is not available in this FAS module version' }
        else {
            $attempts = @()
            # only pass parameters this cmdlet really has, most specific first, plain call last
            $base = @{ UserPrincipalNames = @($row.UserPrincipalName); ErrorAction = 'Stop' }
            $withAddr = $base.Clone()
            if ($cmd.Parameters.ContainsKey('Address')) { $withAddr.Address = $script:conn.Address }
            if ($script:conn.UserName -and $cmd.Parameters.ContainsKey('UserName')) { $withAddr.UserName = $script:conn.UserName; $withAddr.Password = $script:conn.Password }
            $attempts += , $withAddr
            $attempts += , $base
            foreach ($p in $attempts) {
                try {
                    $map = @(Get-FasServerForUser @p)
                    foreach ($m in $map) {
                        foreach ($prop in $m.PSObject.Properties) {
                            if ($prop.Name -match '^(Server|Failover\w*)$' -and $prop.Value) { foreach ($x in @($prop.Value)) { $found += (ConvertTo-ServerName $x) } }
                        }
                    }
                    if ($found.Count -gt 0) { $script:failoverError = $null; break }
                }
                catch { $script:failoverError = $_.Exception.Message }
            }
        }
    }
    $found = @($found | Where-Object { $_ })
    $me = Get-ShortName $script:conn.Address
    $seen = @{}; $out = @()
    foreach ($s in $found) {
        $s = Resolve-ServerName $s
        $k = Get-ShortName $s
        if ($k -ne $me -and -not $seen.ContainsKey($k)) { $seen[$k] = $true; $out += $s }
    }
    return $out
}

function Invoke-Delete {
    $sel = Get-SelectedRows
    if ($sel.Count -eq 0) { return }
    if (-not (Initialize-Fas)) { Show-Msg "The Citrix FAS module could not be loaded.`n`n$($script:FasLoadError)" 'Delete' 'OK' 'Error'; return }

    # look up the failover server(s) per certificate up front, so the confirmation shows exactly where the delete will run
    $window.Cursor = [Windows.Input.Cursors]::Wait
    $failoverMap = @{}
    $script:failoverError = $null
    try { foreach ($row in $sel) { $failoverMap[$row.GetHashCode()] = @(Get-FailoverServers $row) } }
    finally { $window.Cursor = $null }
    $allFailover = @($sel | ForEach-Object { $failoverMap[$_.GetHashCode()] } | Where-Object { $_ } | Select-Object -Unique)
    $failText = if ($allFailover.Count -gt 0) { $allFailover -join ', ' }
                elseif ($script:failoverError) { "none found (lookup failed: $($script:failoverError))" }
                else { 'none found' }

    if ($sel.Count -eq 1) {
        $heading = 'Delete this certificate?'
        $details = @(
            @{ Label = 'User'; Value = $sel[0].UserPrincipalName },
            @{ Label = 'Rule'; Value = $sel[0].Rule },
            @{ Label = 'Server'; Value = $script:conn.Address },
            @{ Label = 'Failover server'; Value = $failText }
        )
    }
    else {
        $heading = "Delete $($sel.Count) certificates?"
        $names = @($sel | Select-Object -First 5 | ForEach-Object { $_.UserPrincipalName }) -join ', '
        if ($sel.Count -gt 5) { $names += ", +$($sel.Count - 5) more" }
        $details = @(
            @{ Label = 'Users'; Value = $names },
            @{ Label = 'Server'; Value = $script:conn.Address },
            @{ Label = 'Failover server'; Value = $failText }
        )
    }
    $answer = Show-Dialog -Title 'Confirm delete' -Heading $heading -Kind danger -Buttons YesNo -YesText 'Delete' -NoText 'Cancel' -Details $details `
        -Message ('The certificate and its private key are removed from FAS immediately. Users currently signed in with a virtual smart card may be affected, ' +
                  'and a new certificate can be issued the next time the user logs on. The certificate is not revoked at the CA.')
    if ($answer -ne 'Yes') { return }

    $ok = 0; $okFailover = 0; $failed = @()
    $window.Cursor = [Windows.Input.Cursors]::Wait
    try {
        foreach ($row in $sel) {
            # connected server first, then its failover server(s)
            $targets = @($script:conn.Address) + @($failoverMap[$row.GetHashCode()])
            $first = $true
            foreach ($target in $targets) {
                if (-not $target) { continue }
                try {
                    $p = @{ Address = $target; ErrorAction = 'Stop' }
                    if ($script:conn.UserName) { $p.UserName = $script:conn.UserName; $p.Password = $script:conn.Password }
                    if ($row.UserPrincipalName)     { $p.UserPrincipalName     = $row.UserPrincipalName }
                    if ($row.Rule)                  { $p.Rule                  = $row.Rule }
                    if ($row.CertificateDefinition) { $p.CertificateDefinition = $row.CertificateDefinition }
                    if ($row.SecurityContext)       { $p.SecurityContext       = $row.SecurityContext }
                    if ($p.Keys.Count -le 2) { throw 'Refusing to delete: no filter values available (this would delete ALL certificates).' }
                    Remove-FasUserCertificate @p
                    if ($first) { $ok++ } else { $okFailover++ }
                }
                catch { $failed += "$($row.UserPrincipalName) on ${target}: $($_.Exception.Message)" }
                $first = $false
            }
        }
    }
    finally { $window.Cursor = $null }

    $summary = "Deleted $ok certificate(s)" + $(if ($okFailover -gt 0) { " and $okFailover on failover server(s)" } else { '' })
    if ($failed.Count -gt 0) { Show-Msg ("$summary. Failed:`n`n" + ($failed -join "`n")) 'Delete' 'OK' 'Warning' }
    else { Set-Status $summary ([string][char]0xE74D) '#059669' }
    Start-Refresh
}

function Restart-AsAdmin {
    try {
        if ($script:IsCompiled) {
            # running as .exe: relaunch the exe itself elevated
            Start-Process $script:SelfPath -Verb RunAs -ArgumentList @('-Server', "`"$($script:conn.Address)`"") -ErrorAction Stop
        }
        else {
            $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"", '-Server', "`"$($script:conn.Address)`"")
            Start-Process powershell.exe -Verb RunAs -ArgumentList $a -ErrorAction Stop
        }
        $window.Close()
    }
    catch { Show-Msg 'Elevation was cancelled or failed. Please start PowerShell as administrator and run the script again.' 'Restart as administrator' 'OK' 'Warning' }
}

# ------------------------------------------------------------------ settings window (General / About)
$settingsXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Settings" Width="800" Height="560" MinWidth="680" MinHeight="480"
        WindowStartupLocation="CenterOwner" Background="{DynamicResource Bg}" Foreground="{DynamicResource Text}"
        FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
  <Window.Resources><!--RES--></Window.Resources>
  <Grid>
    <Grid.ColumnDefinitions><ColumnDefinition Width="220"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>

    <!-- navigation -->
    <Grid Margin="14,20,10,16">
      <RadioButton x:Name="NavGeneral" Style="{StaticResource Nav}" GroupName="nav" IsChecked="True" VerticalAlignment="Top">
        <StackPanel Orientation="Horizontal">
          <TextBlock Style="{StaticResource Ico}" Text="&#xE713;" Margin="0,0,12,0"/><TextBlock Text="General" VerticalAlignment="Center"/>
        </StackPanel>
      </RadioButton>
      <RadioButton x:Name="NavAbout" Style="{StaticResource Nav}" GroupName="nav" VerticalAlignment="Bottom">
        <StackPanel Orientation="Horizontal">
          <TextBlock Style="{StaticResource Ico}" Text="&#xE946;" Margin="0,0,12,0"/><TextBlock Text="About" VerticalAlignment="Center"/>
        </StackPanel>
      </RadioButton>
    </Grid>

    <!-- pages -->
    <Border Grid.Column="1" Background="{DynamicResource Card}" BorderBrush="{DynamicResource Line}" BorderThickness="1,0,0,0">
      <Grid>
        <!-- General -->
        <ScrollViewer x:Name="PageGeneral" VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="32,26,32,24">
            <TextBlock Text="Preferences" FontSize="18" FontWeight="SemiBold"/>
            <Border Height="1" Background="{DynamicResource Line}" Margin="0,14,0,6"/>

            <Grid Margin="0,16,0,0">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <StackPanel>
                <TextBlock Text="Signed in as"/>
                <TextBlock x:Name="AcctText" Foreground="{DynamicResource Muted}" Margin="0,3,0,0" TextWrapping="Wrap"/>
              </StackPanel>
            </Grid>

            <Grid Margin="0,24,0,0">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <StackPanel VerticalAlignment="Center">
                <TextBlock Text="Theme"/>
                <TextBlock x:Name="ThemeHint" Foreground="{DynamicResource Muted}" Margin="0,3,0,0"/>
              </StackPanel>
              <Border Grid.Column="1" Background="{DynamicResource Bg}" BorderBrush="{DynamicResource Line}" BorderThickness="1" CornerRadius="11" Padding="3">
                <StackPanel Orientation="Horizontal">
                  <RadioButton x:Name="ThemeSystem" Style="{StaticResource Seg}" GroupName="theme" Tag="system" Content="System"/>
                  <RadioButton x:Name="ThemeLight"  Style="{StaticResource Seg}" GroupName="theme" Tag="light"  Content="Light"/>
                  <RadioButton x:Name="ThemeDark"   Style="{StaticResource Seg}" GroupName="theme" Tag="dark"   Content="Dark"/>
                </StackPanel>
              </Border>
            </Grid>

            <Grid Margin="0,24,0,0">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <StackPanel VerticalAlignment="Center">
                <TextBlock Text="Server history"/>
                <TextBlock x:Name="HistText" Foreground="{DynamicResource Muted}" Margin="0,3,0,0"/>
              </StackPanel>
              <Button x:Name="BtnClearHist" Grid.Column="1" Content="Clear" Style="{StaticResource Btn}" MinWidth="110"/>
            </Grid>

            <Grid Margin="0,24,0,0">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <StackPanel VerticalAlignment="Center">
                <TextBlock Text="Desktop shortcut"/>
                <TextBlock Text="Add FAS Certificate Manager to your desktop" Foreground="{DynamicResource Muted}" Margin="0,3,0,0"/>
              </StackPanel>
              <Button x:Name="BtnShortcut" Grid.Column="1" Content="Create shortcut" Style="{StaticResource Btn}" MinWidth="110"/>
            </Grid>

            <StackPanel Margin="0,24,0,0">
              <TextBlock Text="Updates"/>
              <TextBlock x:Name="UpdateText" Foreground="{DynamicResource Muted}" Margin="0,3,0,0" TextWrapping="Wrap"/>
              <StackPanel Orientation="Horizontal" Margin="0,12,0,0">
                <Button x:Name="BtnUpdate" Content="Check for updates" Style="{StaticResource Btn}" MinWidth="140"/>
                <Button x:Name="BtnDownload" Style="{StaticResource BtnPrimary}" Margin="8,0,0,0" Visibility="Collapsed">
                  <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE896;" Margin="0,0,8,0"/><TextBlock Text="Download"/></StackPanel>
                </Button>
              </StackPanel>
              <CheckBox x:Name="ChkAutoUpdate" Style="{StaticResource Switch}" Margin="0,16,0,0" Content="Check for updates when the app starts"/>
            </StackPanel>
          </StackPanel>
        </ScrollViewer>

        <!-- About -->
        <ScrollViewer x:Name="PageAbout" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
          <StackPanel Margin="32,26,32,24">
            <TextBlock Text="About" FontSize="18" FontWeight="SemiBold"/>
            <Border Height="1" Background="{DynamicResource Line}" Margin="0,14,0,20"/>

            <StackPanel Orientation="Horizontal">
              <Border Width="64" Height="64" CornerRadius="16" Background="{DynamicResource Accent}">
                <TextBlock Style="{StaticResource Ico}" Text="&#xEB95;" Foreground="White" FontSize="32" HorizontalAlignment="Center"/>
              </Border>
              <StackPanel Margin="18,0,0,0" VerticalAlignment="Center">
                <TextBlock Text="FAS Certificate Manager" FontSize="20" FontWeight="SemiBold"/>
                <TextBlock x:Name="AboutVersion" Foreground="{DynamicResource Muted}" Margin="0,3,0,0"/>
              </StackPanel>
            </StackPanel>

            <TextBlock Margin="0,20,0,0" TextWrapping="Wrap" LineHeight="20" Foreground="{DynamicResource Muted}"
                       Text="View, export and delete the user certificates cached on Citrix Federated Authentication Service (FAS) servers. Deleting a certificate also removes it from the user's failover server."/>

            <Border Margin="0,22,0,0" Background="{DynamicResource Bg}" BorderBrush="{DynamicResource Line}" BorderThickness="1" CornerRadius="12" Padding="18,10">
              <StackPanel x:Name="AboutRows"/>
            </Border>

            <Button x:Name="BtnCopyAbout" Style="{StaticResource Btn}" HorizontalAlignment="Left" Margin="0,16,0,0">
              <StackPanel Orientation="Horizontal"><TextBlock Style="{StaticResource Ico}" Text="&#xE8C8;" Margin="0,0,8,0"/><TextBlock Text="Copy details"/></StackPanel>
            </Button>

            <TextBlock Margin="0,22,0,0" TextWrapping="Wrap" Foreground="{DynamicResource Hint}" FontSize="12"
                       Text="Uses the Citrix FAS PowerShell module installed on this computer. This is an independent tool and is not affiliated with or endorsed by Citrix."/>
          </StackPanel>
        </ScrollViewer>
      </Grid>
    </Border>
  </Grid>
</Window>
'@

function Add-InfoRow($panel, [string]$label, [string]$value) {
    $g = New-Object Windows.Controls.Grid
    $g.Margin = [Windows.Thickness]::new(0, 7, 0, 7)
    $c1 = New-Object Windows.Controls.ColumnDefinition; $c1.Width = [Windows.GridLength]::new(170)
    $c2 = New-Object Windows.Controls.ColumnDefinition; $c2.Width = [Windows.GridLength]::new(1, [Windows.GridUnitType]::Star)
    [void]$g.ColumnDefinitions.Add($c1); [void]$g.ColumnDefinitions.Add($c2)
    $l = New-Object Windows.Controls.TextBlock; $l.Text = $label
    $l.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, 'Muted')
    $v = New-Object Windows.Controls.TextBlock; $v.Text = $value; $v.TextWrapping = 'Wrap'
    $v.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, 'Text')
    [Windows.Controls.Grid]::SetColumn($v, 1)
    [void]$g.Children.Add($l); [void]$g.Children.Add($v)
    [void]$panel.Children.Add($g)
}

function Get-ThemeHintText {
    $now = if ($script:IsDark) { 'dark' } else { 'light' }
    switch ($script:ThemeMode) {
        'system' { return "Follows Windows (currently $now)" }
        'dark'   { return 'Always dark' }
        default  { return 'Always light' }
    }
}

function Update-AboutRows {
    $panel = $script:setUI.AboutRows
    $panel.Children.Clear()
    $script:aboutPairs = @(
        @('Version', $script:AppVersion),
        @('Windows PowerShell', [string]$PSVersionTable.PSVersion),
        @('Citrix FAS module', $(if ($script:FasLoaded) { 'Loaded' } else { 'Not loaded yet' })),
        @('Connected server', [string]$script:conn.Address),
        @('Running as', ([Security.Principal.WindowsIdentity]::GetCurrent().Name + $(if ($script:IsAdmin) { ' (administrator)' } else { ' (not elevated)' }))),
        @('Theme', (Get-ThemeHintText))
    )
    foreach ($pair in $script:aboutPairs) { Add-InfoRow $panel $pair[0] $pair[1] }
}

function Update-HistoryText {
    $n = @(Get-ServerHistory).Count
    $script:setUI.HistText.Text = if ($n -eq 0) { 'No servers remembered' } elseif ($n -eq 1) { '1 server remembered in the Connect list' } else { "$n servers remembered in the Connect list" }
    $script:setUI.BtnClearHist.IsEnabled = ($n -gt 0)
}

function New-DesktopShortcut {
    try {
        $ws  = New-Object -ComObject WScript.Shell
        $lnk = $ws.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'FAS Certificate Manager.lnk'))
        if ($script:IsCompiled) {
            $dir = Split-Path $script:SelfPath
            $lnk.TargetPath = $script:SelfPath
        }
        else {
            $dir = Split-Path $PSCommandPath
            $lnk.TargetPath = (Get-Command powershell.exe).Source
            $lnk.Arguments  = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$PSCommandPath`""
        }
        $lnk.WorkingDirectory = $dir
        $ico = Join-Path $dir 'FasCertManager.ico'
        if (Test-Path $ico) { $lnk.IconLocation = $ico }
        $lnk.Description = 'Manage Citrix FAS user certificates'
        $lnk.Save()
        Show-Msg 'A shortcut was added to your desktop.' 'Desktop shortcut' 'OK' 'Information'
    }
    catch { Show-Msg "Could not create the shortcut:`n`n$($_.Exception.Message)" 'Desktop shortcut' 'OK' 'Error' }
}

# ---- update check (GitHub releases) - only runs when the user clicks the button
$script:updateUrl = $null
$script:updateFetch = {
    param($Repo)
    $ErrorActionPreference = 'Stop'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    try { [Net.WebRequest]::DefaultWebProxy.Credentials = [Net.CredentialCache]::DefaultCredentials } catch { }
    $r = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" `
            -Headers @{ 'User-Agent' = 'FasCertManager'; 'Accept' = 'application/vnd.github+json' } -TimeoutSec 15
    $asset = $r.assets | Where-Object { $_.name -like '*.exe' -or $_.name -like '*.zip' } | Select-Object -First 1
    [pscustomobject]@{
        Tag   = [string]$r.tag_name
        Page  = [string]$r.html_url
        Asset = $(if ($asset) { [string]$asset.browser_download_url } else { $null })
    }
}

function ConvertTo-Version([string]$text) {
    if ($text -match '(\d+(\.\d+){0,3})') {
        $parts = @($Matches[1] -split '\.')
        while ($parts.Count -lt 2) { $parts += '0' }
        try { return [version]($parts -join '.') } catch { return $null }
    }
    return $null
}

function Get-UpdateState($res) {
    $latest = ConvertTo-Version $res.Tag
    $cur    = ConvertTo-Version $script:AppVersion
    [pscustomobject]@{
        Latest = $latest
        Cur    = $cur
        Newer  = [bool]($latest -and $cur -and $latest -gt $cur)
        Url    = $(if ($res.Asset) { $res.Asset } else { $res.Page })
        Tag    = [string]$res.Tag
    }
}

function Test-UpdateRepoConfigured {
    # valid = "owner/repo"; the shipped placeholder starts with YOUR- and counts as not configured
    return ($script:UpdateRepo -match '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' -and $script:UpdateRepo -notlike 'YOUR-*')
}

function Show-UpdateToast($res) {
    $st = Get-UpdateState $res
    if (-not $st.Newer) { return }
    $script:updateUrl = $st.Url
    $ui.UpdToastText.Text = "Version $($st.Latest) is available (you have $($st.Cur))."
    $ui.UpdateToast.Opacity = 0
    $ui.UpdateToast.Visibility = 'Visible'
    $dur  = [Windows.Duration]::new([TimeSpan]::FromMilliseconds(300))
    $fade = [Windows.Media.Animation.DoubleAnimation]::new(0.0, 1.0, $dur)
    $ui.UpdateToast.BeginAnimation([Windows.UIElement]::OpacityProperty, $fade)
}

function Show-UpdateResult($res, $err) {
    $u = $script:setUI
    if (-not $u -or -not $u.PageGeneral.IsLoaded) { return }       # settings window was closed meanwhile
    $u.BtnUpdate.IsEnabled = $true
    $u.BtnUpdate.Content = 'Check for updates'
    $u.UpdateText.ToolTip = $null
    if ($err) {
        $m = [string]$err.Message
        $u.UpdateText.Text = if ($m -match '404|Not Found') { 'No release found. The repository may be private or have no release yet' }
                             elseif ($m -match '403|rate limit') { 'GitHub rate limit reached. Try again later' }
                             else { 'Could not reach GitHub. Check your internet connection or proxy' }
        $u.UpdateText.ToolTip = $m
        return
    }
    $st = Get-UpdateState $res
    if ($st.Newer) {
        $u.UpdateText.Text = "Version $($st.Latest) is available (you have $($st.Cur))"
        $script:updateUrl = $st.Url
        $u.BtnDownload.Visibility = 'Visible'
    }
    elseif ($st.Latest -and $st.Cur) { $u.UpdateText.Text = "You are up to date (version $($st.Cur))" }
    else { $u.UpdateText.Text = "Latest release: $($st.Tag)" }
}

$script:updRunning = $false
$script:updSilent  = $false
$script:updTimer = New-Object Windows.Threading.DispatcherTimer
$script:updTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$script:updTimer.Add_Tick({
    if (-not $script:updAsync.IsCompleted) { return }
    $script:updTimer.Stop()
    $err = $null; $res = $null
    try { $res = @($script:updPs.EndInvoke($script:updAsync))[0] }
    catch { $err = $_.Exception.InnerException; if (-not $err) { $err = $_.Exception } }
    if (-not $err -and $script:updPs.Streams.Error.Count -gt 0) { $err = $script:updPs.Streams.Error[0].Exception }
    $script:updPs.Dispose()
    $script:updRunning = $false
    if ($script:updSilent) { if (-not $err -and $res) { Show-UpdateToast $res } }   # startup check: stay quiet on errors
    else { Show-UpdateResult $res $err }
})

# -Silent = automatic check at startup (shows the small box in the lower right corner only when a newer version exists)
function Start-UpdateCheck([switch]$Silent) {
    $u = $script:setUI
    $uiOpen = [bool]($u -and $u.PageGeneral.IsLoaded)
    if (-not (Test-UpdateRepoConfigured)) {
        if (-not $Silent -and $uiOpen) { $u.UpdateText.Text = 'Update source is not configured. Set $script:UpdateRepo (owner/repo) at the top of the script' }
        return
    }
    if (-not $Silent -and $uiOpen) {
        $u.BtnUpdate.IsEnabled = $false
        $u.BtnUpdate.Content = 'Checking...'
        $u.BtnDownload.Visibility = 'Collapsed'
        $u.UpdateText.ToolTip = $null
        $u.UpdateText.Text = 'Contacting GitHub...'
    }
    if ($script:updRunning) {                       # a check is already running: let the manual click adopt its result
        if (-not $Silent) { $script:updSilent = $false }
        return
    }
    $script:updSilent  = [bool]$Silent
    $script:updRunning = $true
    $script:updPs = [powershell]::Create()
    [void]$script:updPs.AddScript($script:updateFetch).AddArgument($script:UpdateRepo)
    $script:updAsync = $script:updPs.BeginInvoke()
    $script:updTimer.Start()
}

function Show-Settings {
    $dlg = New-Window $settingsXaml
    $dlg.Owner = $window
    $el = @{}
    foreach ($n in 'NavGeneral','NavAbout','PageGeneral','PageAbout','AcctText','ThemeHint','ThemeSystem','ThemeLight','ThemeDark',
                   'HistText','BtnClearHist','BtnShortcut','AboutVersion','AboutRows','BtnCopyAbout','UpdateText','BtnUpdate','BtnDownload','ChkAutoUpdate') { $el[$n] = $dlg.FindName($n) }
    $script:setUI = $el

    $el.AcctText.Text = [Security.Principal.WindowsIdentity]::GetCurrent().Name + $(if ($script:IsAdmin) { '  -  running as administrator' } else { '  -  standard user (not elevated)' })
    $el.AboutVersion.Text = "Version $($script:AppVersion)"
    $el.ThemeHint.Text = Get-ThemeHintText
    Update-HistoryText

    $script:settingsInit = $true
    $el.ChkAutoUpdate.IsChecked = $script:AutoUpdateCheck
    switch ($script:ThemeMode) {
        'dark'  { $el.ThemeDark.IsChecked = $true }
        'light' { $el.ThemeLight.IsChecked = $true }
        default { $el.ThemeSystem.IsChecked = $true }
    }
    $script:settingsInit = $false

    $el.NavGeneral.Add_Checked({ $script:setUI.PageGeneral.Visibility = 'Visible'; $script:setUI.PageAbout.Visibility = 'Collapsed' })
    $el.NavAbout.Add_Checked({
        Update-AboutRows
        $script:setUI.PageGeneral.Visibility = 'Collapsed'; $script:setUI.PageAbout.Visibility = 'Visible'
    })
    foreach ($rb in $el.ThemeSystem, $el.ThemeLight, $el.ThemeDark) {
        $rb.Add_Checked({
            param($s, $ev)
            if ($script:settingsInit) { return }
            $script:ThemeMode = [string]$s.Tag
            Save-Settings
            Update-Theme
            $script:setUI.ThemeHint.Text = Get-ThemeHintText
        })
    }
    $el.BtnClearHist.Add_Click({
        try { if (Test-Path $script:historyFile) { Remove-Item $script:historyFile -Force } } catch { }
        Update-HistoryText
    })
    $el.BtnShortcut.Add_Click({ New-DesktopShortcut })
    $el.UpdateText.Text = "You are on version $($script:AppVersion)"
    $el.BtnUpdate.Add_Click({ Start-UpdateCheck })
    foreach ($evt in 'Checked', 'Unchecked') {
        $el.ChkAutoUpdate."Add_$evt"({
            if ($script:settingsInit) { return }
            $script:AutoUpdateCheck = [bool]$script:setUI.ChkAutoUpdate.IsChecked
            Save-Settings
        })
    }
    $el.BtnDownload.Add_Click({ if ($script:updateUrl) { try { Start-Process $script:updateUrl } catch { } } })
    $el.BtnCopyAbout.Add_Click({
        Update-AboutRows
        [Windows.Clipboard]::SetText((($script:aboutPairs | ForEach-Object { "$($_[0]): $($_[1])" }) -join "`r`n"))
        Set-Status 'Copied details to the clipboard' ([string][char]0xE73E) '#059669'
    })

    $script:activeOwner = $dlg
    try { [void]$dlg.ShowDialog() }
    finally { $script:activeOwner = $window }
}

# ------------------------------------------------------------------ wire up events
$ui.BtnRefresh.Add_Click({ Start-Refresh })
$ui.BtnSettings.Add_Click({ Show-Settings })
$ui.BtnToastClose.Add_Click({ $ui.UpdateToast.Visibility = 'Collapsed' })
$ui.BtnToastDownload.Add_Click({
    if ($script:updateUrl) { try { Start-Process $script:updateUrl } catch { } }
    $ui.UpdateToast.Visibility = 'Collapsed'
})
$ui.BtnConnect.Add_Click({
    $r = Show-ConnectDialog
    if ($r) { $script:conn = $r; $ui.ServerLabel.Text = $r.Address; Start-Refresh }
})
$ui.MiShow.Add_Click({ Invoke-Show })
$ui.MiExport.Add_Click({ Invoke-Export })
$ui.MiDelete.Add_Click({ Invoke-Delete })
$ui.BtnElevate.Add_Click({ Restart-AsAdmin })
$ui.BtnCloseBanner.Add_Click({ $ui.AdminBanner.Visibility = 'Collapsed' })

$ui.Grid.Add_MouseDoubleClick({ if ($ui.Grid.SelectedItem) { Invoke-Show } })
$ui.Grid.Add_KeyDown({
    param($s, $e)
    if ($e.Key -eq 'Delete') { Invoke-Delete; $e.Handled = $true }
    elseif ($e.Key -eq 'Return') { Invoke-Show; $e.Handled = $true }
})
# right-click selects the row under the cursor so the context menu acts on it
$ui.Grid.Add_PreviewMouseRightButtonDown({
    param($s, $e)
    $d = $e.OriginalSource
    try { while ($d -and $d -isnot [Windows.Controls.DataGridRow]) { $d = [Windows.Media.VisualTreeHelper]::GetParent($d) } } catch { $d = $null }
    if ($d -and -not $d.IsSelected) { $s.UnselectAll(); $d.IsSelected = $true }
})
$ui.Ctx = $ui.Grid.ContextMenu
$ui.Ctx.Add_Opened({
    $n = @($ui.Grid.SelectedItems).Count
    $ui.MiShow.IsEnabled   = ($n -eq 1)
    $ui.MiExport.IsEnabled = ($n -ge 1)
    $ui.MiDelete.IsEnabled = ($n -ge 1)
    $ui.MiDelete.Header    = if ($n -gt 1) { "Delete $n certificates" } else { 'Delete certificate' }
})

# search / filter
$view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:rows)
$script:filter = ''
$view.Filter = [Predicate[object]]{
    param($o)
    if (-not $script:filter) { return $true }
    $hay = "$($o.UserPrincipalName) $($o.Rule) $($o.CertificateDefinition) $($o.SecurityContext) $($o.Expiry) $($o.Serial)"
    return $hay.IndexOf($script:filter, [StringComparison]::OrdinalIgnoreCase) -ge 0
}
$ui.SearchBox.Add_TextChanged({
    $script:filter = $ui.SearchBox.Text.Trim()
    $ui.SearchHint.Visibility = if ($ui.SearchBox.Text) { 'Collapsed' } else { 'Visible' }
    $view.Refresh(); Update-Counts
})
$script:rows.Add_CollectionChanged({ if ($script:phase -eq 'idle') { Update-Counts } })

# ------------------------------------------------------------------ startup
$ui.ServerLabel.Text = $script:conn.Address
if (-not $script:IsAdmin) { $ui.AdminBanner.Visibility = 'Visible' }

$script:started = $false
$window.Add_ContentRendered({
    if ($script:started) { return }
    $script:started = $true
    # default server: first configured FAS server if the user did not pass one (never "localhost")
    if (-not $Server -and (Initialize-Fas)) {
        try {
            $found = @(Get-FasServer -ErrorAction Stop)
            $script:fasServers = @($found | ForEach-Object { if ($_.Address) { Resolve-ServerName $_.Address } } | Select-Object -Unique)
            if ($found[0].Address) {
                $script:conn.Address = Resolve-ServerName $found[0].Address
                $ui.ServerLabel.Text = $script:conn.Address
            }
        } catch { }
    }
    Start-Refresh
    if ($script:AutoUpdateCheck) { Start-UpdateCheck -Silent }
})
$script:activeOwner = $window
$themeTimer = New-Object Windows.Threading.DispatcherTimer
$themeTimer.Interval = [TimeSpan]::FromSeconds(2)
$themeTimer.Add_Tick({
    if ($script:ThemeMode -eq 'system' -and ([bool](Get-SystemDark)) -ne $script:IsDark) {
        Update-Theme
        if ($script:setUI -and $script:setUI.ThemeHint) { $script:setUI.ThemeHint.Text = Get-ThemeHintText }
    }
})
$themeTimer.Start()
$window.Add_Closed({ $timer.Stop(); $themeTimer.Stop(); $script:updTimer.Stop(); if ($script:ps) { $script:ps.Dispose() } })

[void]$window.ShowDialog()