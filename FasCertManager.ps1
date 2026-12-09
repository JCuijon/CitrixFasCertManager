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

  <Style x:Key="Ico" TargetType="TextBlock">
    <Setter Property="FontFamily" Value="Segoe Fluent Icons, Segoe MDL2 Assets"/>
    <Setter Property="FontSize" Value="16"/>
    <Setter Property="VerticalAlignment" Value="Center"/>
  </Style>

  <Style x:Key="Btn" TargetType="Button">
    <Setter Property="Background" Value="White"/>
    <Setter Property="Foreground" Value="{StaticResource Text}"/>
    <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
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
    <Setter Property="Background" Value="{StaticResource Accent}"/>
    <Setter Property="BorderBrush" Value="{StaticResource Accent}"/>
    <Setter Property="Foreground" Value="White"/>
  </Style>
  <Style x:Key="BtnDanger" TargetType="Button" BasedOn="{StaticResource Btn}">
    <Setter Property="Background" Value="{StaticResource Danger}"/>
    <Setter Property="BorderBrush" Value="{StaticResource Danger}"/>
    <Setter Property="Foreground" Value="White"/>
  </Style>

  <Style TargetType="TextBox">
    <Setter Property="Padding" Value="10,8"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="TextBox">
          <Border x:Name="bd" Background="White" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8">
            <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="{StaticResource Accent}"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style TargetType="PasswordBox">
    <Setter Property="Padding" Value="10,8"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="PasswordBox">
          <Border x:Name="bd" Background="White" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8">
            <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="{StaticResource Accent}"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <!-- editable drop-down: shows 5 rows, scrolls when there are more -->
  <Style TargetType="ComboBoxItem">
    <Setter Property="Height" Value="34"/>
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ComboBoxItem">
          <Border x:Name="bd" CornerRadius="6" Background="Transparent" Padding="10,0">
            <ContentPresenter VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="bd" Property="Background" Value="#EEF2FF"/></Trigger>
            <Trigger Property="IsSelected" Value="True"><Setter TargetName="bd" Property="Background" Value="#DBEAFE"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style TargetType="ComboBox">
    <Setter Property="FontSize" Value="13"/>
    <Setter Property="MaxDropDownHeight" Value="178"/>
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ComboBox">
          <Grid>
            <Border x:Name="bd" Background="White" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="8"/>
            <TextBox x:Name="PART_EditableTextBox" Style="{x:Null}" Margin="1,1,36,1" Padding="10,8" Background="Transparent"
                     BorderThickness="0" VerticalContentAlignment="Center" FontSize="13" Foreground="{StaticResource Text}">
              <TextBox.Template>
                <ControlTemplate TargetType="TextBox"><ScrollViewer x:Name="PART_ContentHost" Background="Transparent"/></ControlTemplate>
              </TextBox.Template>
            </TextBox>
            <ToggleButton HorizontalAlignment="Right" Width="36" Focusable="False" ClickMode="Press" Cursor="Hand"
                          IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
              <ToggleButton.Template>
                <ControlTemplate TargetType="ToggleButton">
                  <Border Background="Transparent">
                    <TextBlock Style="{StaticResource Ico}" Text="&#xE70D;" FontSize="11" Foreground="{StaticResource Muted}" HorizontalAlignment="Center"/>
                  </Border>
                </ControlTemplate>
              </ToggleButton.Template>
            </ToggleButton>
            <Popup x:Name="PART_Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True"
                   Focusable="False" PopupAnimation="Fade">
              <Grid MinWidth="{TemplateBinding ActualWidth}" MaxHeight="{TemplateBinding MaxDropDownHeight}" Margin="0,4,0,10">
                <Border Background="White" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="8">
                  <Border.Effect><DropShadowEffect BlurRadius="10" ShadowDepth="2" Opacity="0.18"/></Border.Effect>
                </Border>
                <ScrollViewer Margin="4" VerticalScrollBarVisibility="Auto" CanContentScroll="False">
                  <StackPanel IsItemsHost="True"/>
                </ScrollViewer>
              </Grid>
            </Popup>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsKeyboardFocusWithin" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="{StaticResource Accent}"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style TargetType="ProgressBar">
    <Setter Property="Height" Value="6"/>
    <Setter Property="Foreground" Value="{StaticResource Accent}"/>
    <Setter Property="Background" Value="#E5E7EB"/>
    <Setter Property="BorderThickness" Value="0"/>
  </Style>

  <Style TargetType="ContextMenu">
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="ContextMenu">
          <Border Background="White" BorderBrush="{StaticResource Line}" BorderThickness="1" Padding="4">
            <StackPanel IsItemsHost="True"/>
          </Border>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style TargetType="MenuItem">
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
            <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="bd" Property="Background" Value="#EEF2FF"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="bd" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style TargetType="Separator">
    <Setter Property="Template">
      <Setter.Value>
        <ControlTemplate TargetType="Separator"><Border Height="1" Margin="6,4" Background="{StaticResource Line}"/></ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>

  <Style TargetType="DataGridColumnHeader">
    <Setter Property="Background" Value="#F9FAFB"/>
    <Setter Property="Foreground" Value="{StaticResource Muted}"/>
    <Setter Property="FontWeight" Value="SemiBold"/>
    <Setter Property="FontSize" Value="12"/>
    <Setter Property="Padding" Value="12,10"/>
    <Setter Property="BorderBrush" Value="{StaticResource Line}"/>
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
    <Setter Property="Background" Value="White"/>
    <Setter Property="Foreground" Value="{StaticResource Text}"/>
    <Setter Property="Height" Value="42"/>
    <Style.Triggers>
      <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="#F3F6FF"/></Trigger>
      <Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="#DBEAFE"/></Trigger>
    </Style.Triggers>
  </Style>
</ResourceDictionary>
'@

function New-Window([string]$xaml) {
    $xaml = $xaml.Replace('<!--RES-->', $sharedResources)
    $reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
    [Windows.Markup.XamlReader]::Load($reader)
}

# ------------------------------------------------------------------ main window
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="FAS Certificate Manager" Width="1180" Height="720" MinWidth="860" MinHeight="480"
        WindowStartupLocation="CenterScreen" Background="#F5F6F8" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
  <Window.Resources><!--RES--></Window.Resources>
  <Grid Margin="20">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <!-- header -->
    <Grid Grid.Row="0" Margin="0,0,0,16">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <StackPanel Orientation="Horizontal">
        <Border Width="44" Height="44" CornerRadius="12" Background="{StaticResource Accent}">
          <TextBlock Style="{StaticResource Ico}" Text="&#xEB95;" Foreground="White" FontSize="22" HorizontalAlignment="Center"/>
        </Border>
        <StackPanel Margin="14,0,0,0" VerticalAlignment="Center">
          <TextBlock Text="FAS Certificate Manager" FontSize="20" FontWeight="SemiBold" Foreground="{StaticResource Text}"/>
          <StackPanel Orientation="Horizontal" Margin="0,2,0,0">
            <TextBlock Style="{StaticResource Ico}" Text="&#xE968;" FontSize="12" Foreground="{StaticResource Muted}" Margin="0,0,6,0"/>
            <TextBlock x:Name="ServerLabel" Text="Not connected" Foreground="{StaticResource Muted}"/>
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
      </StackPanel>
    </Grid>

    <!-- admin banner -->
    <Border x:Name="AdminBanner" Grid.Row="1" Visibility="Collapsed" Background="#FFF7E0" BorderBrush="#F5C451"
            BorderThickness="1" CornerRadius="10" Padding="14,10" Margin="0,0,0,14">
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <TextBlock Style="{StaticResource Ico}" Text="&#xE7BA;" Foreground="#B45309" FontSize="20" Margin="0,0,12,0"/>
        <StackPanel Grid.Column="1" VerticalAlignment="Center">
          <TextBlock Text="Not running as administrator" FontWeight="SemiBold" Foreground="#78350F"/>
          <TextBlock Text="Start this app as administrator to see all user certificates on the FAS server." Foreground="#92400E" TextWrapping="Wrap"/>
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
    <Border Grid.Row="2" Background="White" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="12">
      <Grid>
        <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
        <Grid Margin="14,12">
          <Grid.ColumnDefinitions><ColumnDefinition Width="320"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Grid>
            <TextBox x:Name="SearchBox" Padding="34,8,10,8"/>
            <TextBlock Style="{StaticResource Ico}" Text="&#xE721;" Foreground="{StaticResource Muted}" Margin="12,0,0,0" FontSize="14" IsHitTestVisible="False"/>
            <TextBlock x:Name="SearchHint" Text="Search user, rule, definition..." Foreground="#9CA3AF" Margin="34,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          </Grid>
          <TextBlock x:Name="CountLabel" Grid.Column="1" HorizontalAlignment="Right" VerticalAlignment="Center" Foreground="{StaticResource Muted}"/>
        </Grid>
        <Grid Grid.Row="1">
          <DataGrid x:Name="Grid" AutoGenerateColumns="False" IsReadOnly="True" CanUserAddRows="False" CanUserDeleteRows="False"
                    SelectionMode="Extended" SelectionUnit="FullRow" HeadersVisibility="Column" GridLinesVisibility="Horizontal"
                    HorizontalGridLinesBrush="#EEF0F3" BorderThickness="0" Background="White" RowHeaderWidth="0"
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
                  <MenuItem.Icon><TextBlock Style="{StaticResource Ico}" Text="&#xE74D;" Foreground="{StaticResource Danger}"/></MenuItem.Icon>
                </MenuItem>
              </ContextMenu>
            </DataGrid.ContextMenu>
          </DataGrid>
          <StackPanel x:Name="EmptyState" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed" IsHitTestVisible="False">
            <TextBlock Style="{StaticResource Ico}" Text="&#xEB95;" FontSize="42" Foreground="#D1D5DB" HorizontalAlignment="Center"/>
            <TextBlock x:Name="EmptyText" Text="No certificates found" Foreground="{StaticResource Muted}" Margin="0,10,0,0" HorizontalAlignment="Center"/>
          </StackPanel>
        </Grid>
      </Grid>
    </Border>

    <!-- status bar -->
    <Grid Grid.Row="3" Margin="2,14,2,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="260"/></Grid.ColumnDefinitions>
      <StackPanel Orientation="Horizontal">
        <TextBlock x:Name="StatusIcon" Style="{StaticResource Ico}" Text="&#xE73E;" FontSize="13" Foreground="{StaticResource Muted}" Margin="0,0,8,0"/>
        <TextBlock x:Name="StatusText" Text="Ready" Foreground="{StaticResource Muted}" VerticalAlignment="Center"/>
      </StackPanel>
      <ProgressBar x:Name="Progress" Grid.Column="1" Minimum="0" Maximum="100" Value="0" Visibility="Hidden" VerticalAlignment="Center"/>
    </Grid>
  </Grid>
</Window>
'@

$window       = New-Window $mainXaml
$ui = @{}
foreach ($n in 'ServerLabel','BtnConnect','BtnRefresh','AdminBanner','BtnElevate','BtnCloseBanner','SearchBox','SearchHint',
               'CountLabel','Grid','MiShow','MiExport','MiDelete','EmptyState','EmptyText','StatusIcon','StatusText','Progress') {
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
        WindowStartupLocation="CenterOwner" Background="#F5F6F8" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
  <Window.Resources><!--RES--></Window.Resources>
  <Grid Margin="26,24,26,22">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <Border x:Name="Badge" Width="46" Height="46" CornerRadius="23" VerticalAlignment="Top">
        <TextBlock x:Name="BadgeGlyph" Style="{StaticResource Ico}" FontSize="22" HorizontalAlignment="Center"/>
      </Border>
      <StackPanel Grid.Column="1" Margin="16,0,0,0">
        <TextBlock x:Name="Heading" FontSize="17" FontWeight="SemiBold" Foreground="{StaticResource Text}" TextWrapping="Wrap" Margin="0,2,0,0"/>
        <ScrollViewer MaxHeight="280" VerticalScrollBarVisibility="Auto" Margin="0,8,0,0">
          <TextBlock x:Name="Message" Foreground="{StaticResource Muted}" TextWrapping="Wrap" LineHeight="20"/>
        </ScrollViewer>
        <Border x:Name="DetailCard" Visibility="Collapsed" Background="White" BorderBrush="{StaticResource Line}" BorderThickness="1"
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
    $dlg.Owner = $window
    $dlg.Title = $Title

    $palette = @{
        info    = @('#DBEAFE', '#2563EB', [string][char]0xE946)
        warning = @('#FEF3C7', '#D97706', [string][char]0xE7BA)
        error   = @('#FEE2E2', '#DC2626', [string][char]0xEA39)
        danger  = @('#FEE2E2', '#DC2626', [string][char]0xE74D)
    }[$Kind]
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
            $r1.Foreground = $conv.ConvertFromString('#6B7280')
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
        WindowStartupLocation="CenterOwner" Background="#F5F6F8" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
  <Window.Resources><!--RES--></Window.Resources>
  <StackPanel Margin="24">
    <StackPanel Orientation="Horizontal" Margin="0,0,0,18">
      <Border Width="38" Height="38" CornerRadius="10" Background="{StaticResource Accent}">
        <TextBlock Style="{StaticResource Ico}" Text="&#xE839;" Foreground="White" FontSize="18" HorizontalAlignment="Center"/>
      </Border>
      <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
        <TextBlock Text="Connect to FAS server" FontSize="16" FontWeight="SemiBold"/>
        <TextBlock Text="Enter the FQDN or hostname of the FAS server" Foreground="{StaticResource Muted}"/>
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
        WindowStartupLocation="CenterOwner" Background="#F5F6F8" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
  <Window.Resources><!--RES--></Window.Resources>
  <Grid Margin="20">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <StackPanel Orientation="Horizontal" Margin="0,0,0,14">
      <Border Width="38" Height="38" CornerRadius="10" Background="{StaticResource Accent}">
        <TextBlock Style="{StaticResource Ico}" Text="&#xE7B3;" Foreground="White" FontSize="18" HorizontalAlignment="Center"/>
      </Border>
      <StackPanel Margin="12,0,0,0" VerticalAlignment="Center">
        <TextBlock x:Name="Title1" FontSize="16" FontWeight="SemiBold"/>
        <TextBlock x:Name="Title2" Foreground="{StaticResource Muted}"/>
      </StackPanel>
    </StackPanel>
    <Border Grid.Row="1" Background="White" BorderBrush="{StaticResource Line}" BorderThickness="1" CornerRadius="12">
      <DataGrid x:Name="Props" AutoGenerateColumns="False" IsReadOnly="True" HeadersVisibility="Column" GridLinesVisibility="Horizontal"
                HorizontalGridLinesBrush="#EEF0F3" BorderThickness="0" Background="White" RowHeaderWidth="0" SelectionUnit="FullRow">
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

# ------------------------------------------------------------------ wire up events
$ui.BtnRefresh.Add_Click({ Start-Refresh })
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
})
$window.Add_Closed({ $timer.Stop(); if ($script:ps) { $script:ps.Dispose() } })

[void]$window.ShowDialog()