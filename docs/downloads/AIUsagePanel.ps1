param([switch]$Verify,[string]$VerifyImage)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, WindowsBase, System.Drawing, UIAutomationClient, UIAutomationTypes
$script:base = Join-Path $env:LOCALAPPDATA 'AIUsagePanel'
$script:statePath = Join-Path $script:base 'usage.json'
$script:node = (Get-Command node.exe -ErrorAction Stop).Source
$script:collectorPath = Join-Path $PSScriptRoot 'collect.mjs'
$script:collector = $null
$script:lastRead = $null
$script:version = 'v1.5.1'
$script:strip = $null
$script:stripLabel = $null
$script:stripWidth = 0
$script:displaySlot = 0
$script:pinned = $false
$script:blockHover = $false
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class UsagePanelTaskbar {
    [StructLayout(LayoutKind.Sequential)]
    public struct ScreenRect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll", CharSet=CharSet.Unicode)]
    public static extern IntPtr FindWindow(string className, string title);
    [DllImport("user32.dll")]
    public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")]
    public static extern uint GetDpiForWindow(IntPtr hwnd);
    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();
    [StructLayout(LayoutKind.Sequential)]
    private struct ScreenPoint { public int X, Y; }
    [DllImport("user32.dll")]
    public static extern bool GetWindowRect(IntPtr hwnd, out ScreenRect bounds);
    [DllImport("user32.dll")]
    private static extern IntPtr WindowFromPoint(ScreenPoint point);
    [DllImport("user32.dll")]
    private static extern IntPtr GetAncestor(IntPtr hwnd, uint flags);
    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr hwnd, IntPtr insertAfter,
        int x, int y, int width, int height, uint flags);

    public static void KeepStripAboveTaskbar(IntPtr strip, IntPtr taskbar) {
        if (strip == IntPtr.Zero || taskbar == IntPtr.Zero) return;
        ScreenRect rect;
        if (!GetWindowRect(strip, out rect)) return;
        var center = new ScreenPoint {
            X = rect.Left + (rect.Right - rect.Left) / 2,
            Y = rect.Top + (rect.Bottom - rect.Top) / 2
        };
        const uint rootWindow = 2;
        // Reorder only if the taskbar itself is covering this point. Leave menus
        // and other overlapping windows alone.
        if (GetAncestor(WindowFromPoint(center), rootWindow) != taskbar) return;
        const uint noSize = 0x0001, noMove = 0x0002, noActivate = 0x0010, noOwnerZOrder = 0x0200;
        SetWindowPos(strip, new IntPtr(-1), 0, 0, 0, 0, noSize | noMove | noActivate | noOwnerZOrder);
    }
}
'@
$script:brushes = New-Object System.Windows.Media.BrushConverter
[IO.Directory]::CreateDirectory($script:base) | Out-Null

[xml]$layout = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AI 用量面板" Width="370" SizeToContent="Height"
        WindowStyle="None" ResizeMode="NoResize" AllowsTransparency="True"
        Background="Transparent" Topmost="True" ShowActivated="False" ShowInTaskbar="False"
        FontFamily="Segoe UI, Microsoft JhengHei" Foreground="#F2F6FE">
 <Window.Resources>
  <Style TargetType="Button">
   <Setter Property="Foreground" Value="#F2F6FE"/>
   <Setter Property="Background" Value="#22334E"/>
   <Setter Property="BorderBrush" Value="#506582"/>
   <Setter Property="FontSize" Value="12"/>
   <Setter Property="Padding" Value="9,5"/>
   <Setter Property="Margin" Value="7,0,0,0"/>
   <Setter Property="Template">
    <Setter.Value>
     <ControlTemplate TargetType="Button">
      <Border x:Name="Box" CornerRadius="6" Background="{TemplateBinding Background}"
          BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" Padding="{TemplateBinding Padding}">
        <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Border>
      <ControlTemplate.Triggers>
       <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="Background" Value="#30486C"/></Trigger>
       <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="#97B6FF"/></Trigger>
      </ControlTemplate.Triggers>
     </ControlTemplate>
    </Setter.Value>
   </Setter>
  </Style>
 </Window.Resources>
 <Border Background="#142036" BorderBrush="#33425A" BorderThickness="1" CornerRadius="10">
  <StackPanel>
   <Grid Margin="16,13,16,13">
    <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
    <TextBlock Text="AI 用量面板" FontSize="20" FontWeight="SemiBold" VerticalAlignment="Center"/>
    <Button x:Name="RefreshButton" Grid.Column="1" Content="更新"/>
    <Button x:Name="BillingButton" Grid.Column="2" Content="帳務"/>
    <Button x:Name="FoldButton" Grid.Column="3" Content="收合"/>
   </Grid>
   <ScrollViewer x:Name="BodyScroll" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
    <StackPanel>
     <Border BorderBrush="#33425A" BorderThickness="0,1,0,0">
      <StackPanel Margin="16,11,16,6">
       <TextBlock Text="訂閱用量" Foreground="#97B6FF" FontSize="13" FontWeight="SemiBold"/>
       <StackPanel x:Name="SubscriptionRows"/>
      </StackPanel>
     </Border>
     <Border BorderBrush="#33425A" BorderThickness="0,1,0,0">
      <StackPanel Margin="16,11,16,6">
       <TextBlock Text="API 帳務" Foreground="#97B6FF" FontSize="13" FontWeight="SemiBold"/>
       <TextBlock Text="透過官方帳務頁查看餘額。" Foreground="#B6C3D7" FontSize="12" Margin="0,5,0,4"/>
      </StackPanel>
     </Border>
     <Border BorderBrush="#33425A" BorderThickness="0,1,0,0" Padding="16,9">
      <TextBlock x:Name="Footer" Text="台北時間" Foreground="#B6C3D7" FontSize="11"/>
     </Border>
    </StackPanel>
   </ScrollViewer>
  </StackPanel>
 </Border>
</Window>
'@
$reader = New-Object System.Xml.XmlNodeReader $layout
$script:window = [Windows.Markup.XamlReader]::Load($reader)
$script:window.Icon = [Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon(
    [Drawing.SystemIcons]::Information.Handle,[Windows.Int32Rect]::Empty,[Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions()
)
$script:body = $script:window.FindName('BodyScroll')
$script:refresh = $script:window.FindName('RefreshButton')
$script:fold = $script:window.FindName('FoldButton')
$script:billing = $script:window.FindName('BillingButton')
$script:footer = $script:window.FindName('Footer')
$script:controls = @{}

function New-Label([string]$text,[double]$size,[string]$color) {
    $label = New-Object Windows.Controls.TextBlock
    $label.Text = $text
    $label.FontSize = $size
    $label.Foreground = $script:brushes.ConvertFromString($color)
    $label.TextWrapping = 'Wrap'
    return $label
}

function Add-Source($pane,[string]$key,[string]$title,[bool]$first) {
    $line = New-Object Windows.Controls.Border
    if (-not $first) {
        $line.BorderBrush = $script:brushes.ConvertFromString('#33425A')
        $line.BorderThickness = [Windows.Thickness]::new(0,1,0,0)
    }
    $line.Padding = [Windows.Thickness]::new(0,8,0,8)
    $stack = New-Object Windows.Controls.StackPanel
    $row = New-Object Windows.Controls.Grid
    $nameColumn = New-Object Windows.Controls.ColumnDefinition
    $nameColumn.Width = [Windows.GridLength]::new(96)
    $valueColumn = New-Object Windows.Controls.ColumnDefinition
    $valueColumn.Width = [Windows.GridLength]::new(1,[Windows.GridUnitType]::Star)
    $row.ColumnDefinitions.Add($nameColumn)
    $row.ColumnDefinitions.Add($valueColumn)
    $value = New-Label '待連線' 16 '#F0C99A'
    $value.FontWeight = 'SemiBold'
    $value.TextWrapping = 'NoWrap'
    $value.TextAlignment = 'Right'
    $valueBox = New-Object Windows.Controls.Viewbox
    $valueBox.StretchDirection = 'DownOnly'
    $valueBox.HorizontalAlignment = 'Right'
    $valueBox.Child = $value
    [Windows.Controls.Grid]::SetColumn($valueBox,1)
    [void]$row.Children.Add($valueBox)
    $name = New-Label $title 15 '#F2F6FE'
    $name.FontWeight = 'SemiBold'
    $name.VerticalAlignment = 'Center'
    [void]$row.Children.Add($name)
    $detail = New-Label '尚未取得資料' 12 '#B6C3D7'
    $detail.Margin = [Windows.Thickness]::new(0,3,0,0)
    $stamp = New-Label '' 10.5 '#A6B7D1'
    $stamp.Margin = [Windows.Thickness]::new(0,4,0,0)
    [void]$stack.Children.Add($row)
    [void]$stack.Children.Add($detail)
    if ($key -eq 'codex') {
        $script:resetOverview = New-Label '' 12 '#B6C3D7'
        $script:resetOverview.Visibility = 'Collapsed'
        $script:resetOverview.Margin = [Windows.Thickness]::new(0,3,0,0)
        $script:resetBadgeText = New-Label '' 12 '#FFFFFF'
        $script:resetBadgeText.FontWeight = 'SemiBold'
        $script:resetBadge = New-Object Windows.Controls.Border
        $script:resetBadge.Background = $script:brushes.ConvertFromString('#9B2D40')
        $script:resetBadge.CornerRadius = [Windows.CornerRadius]::new(4)
        $script:resetBadge.Padding = [Windows.Thickness]::new(7,3,7,3)
        $script:resetBadge.Margin = [Windows.Thickness]::new(0,5,0,2)
        $script:resetBadge.HorizontalAlignment = 'Left'
        $script:resetBadge.Visibility = 'Collapsed'
        $script:resetBadge.Child = $script:resetBadgeText
        [void]$stack.Children.Add($script:resetOverview)
        [void]$stack.Children.Add($script:resetBadge)
    }
    [void]$stack.Children.Add($stamp)
    $line.Child = $stack
    [void]$pane.Children.Add($line)
    $script:controls[$key] = @{ Value=$value; Detail=$detail; Stamp=$stamp; ValueBox=$valueBox; Previous=$null }
}

$subscriptions = $script:window.FindName('SubscriptionRows')
Add-Source $subscriptions 'codex' 'Codex' $true
Add-Source $subscriptions 'claude' 'Claude' $false
Add-Source $subscriptions 'antigravity' 'Antigravity' $false
$script:taipei = [TimeZoneInfo]::FindSystemTimeZoneById('Taipei Standard Time')
$script:resetCredits = $null
$script:expiryTimer = New-Object Windows.Threading.DispatcherTimer
$script:expiryTimer.Add_Tick({ Update-CodexExpiry })

function Update-CodexExpiry {
    $script:expiryTimer.Stop()
    $script:resetOverview.Visibility = 'Collapsed'
    $script:resetBadge.Visibility = 'Collapsed'
    if ($null -eq $script:resetCredits) { return }
    $epochNow = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $allKnown = @($script:resetCredits.expirySeconds | Where-Object { $_ -gt 0 })
    $active = @($allKnown | Where-Object { $_ -gt $epochNow } | Sort-Object)
    $unlisted = [Math]::Max(0,[int]$script:resetCredits.availableCount - $allKnown.Count)
    $available = $active.Count + $unlisted
    $script:resetOverview.Text = '可用免費重置 ' + $available + ' 次'
    $script:resetOverview.Visibility = 'Visible'
    if ($active.Count -eq 0) {
        if ($available -gt 0) { $script:resetOverview.Text += ' · 到期時間未提供' }
        return
    }
    $expiry = [DateTimeOffset]::FromUnixTimeSeconds([int64]$active[0])
    $localExpiry = [TimeZoneInfo]::ConvertTime($expiry,$script:taipei)
    $script:resetBadgeText.Text = $localExpiry.ToString('yyyy/MM/dd HH:mm') + ' 到期'
    $script:resetBadge.ToolTip = '最近一張免費重置券的台北時間'
    $script:resetBadge.Visibility = 'Visible'
    $milliseconds = ($expiry - [DateTimeOffset]::UtcNow).TotalMilliseconds
    $script:expiryTimer.Interval = [TimeSpan]::FromMilliseconds([Math]::Min(86400000,[Math]::Max(250,$milliseconds + 50)))
    $script:expiryTimer.Start()
}

function Pin-LowerRight {
    $work = [Windows.SystemParameters]::WorkArea
    $script:body.MaxHeight = [Math]::Max(150,$work.Height - 108)
    $script:window.Left = [Math]::Max($work.Left,$work.Right-$script:window.ActualWidth-18)
    $script:window.Top = [Math]::Max($work.Top,$work.Bottom-$script:window.ActualHeight-16)
}

function Set-ValueLabel($label,[string]$value,[string]$tone) {
    if ($label.Text -cne $value) { $label.Text = $value }
    $size = if ($value -match '\d') { 36 } else { 16 }
    if ($label.FontSize -ne $size) { $label.FontSize = $size }
    if ($label.Foreground.ToString() -ne $tone) { $label.Foreground = $script:brushes.ConvertFromString($tone) }
}

function Read-PresentationState {
    $writtenAt = [IO.File]::GetLastWriteTimeUtc($script:statePath)
    if ($writtenAt -eq $script:lastRead -or -not [IO.File]::Exists($script:statePath)) { return }
    try { $data = [IO.File]::ReadAllText($script:statePath) | ConvertFrom-Json } catch { return }
    $script:lastRead = $writtenAt
    foreach ($key in $script:controls.Keys) {
        $record = $data.$key
        if ($null -eq $record) { continue }
        $entry = $script:controls[$key]
        $identity = @($record.value,$record.detail,$record.lastSuccessAt,$record.observedAt,$record.error,$record.snapshot,$record.resetCredits) | ConvertTo-Json -Depth 4 -Compress
        if ($entry.Previous -ceq $identity) { continue }
        $entry.Previous = $identity
        if ($key -eq 'codex') {
            $script:resetCredits = $record.resetCredits
            Update-CodexExpiry
        }
        $tone = if ($record.error -or $record.snapshot) {'#F0C99A'} else {'#F2F6FE'}
        $codexStale = $key -eq 'codex' -and $record.error -and ($record.lastSuccessAt -or $record.observedAt)
        $displayValue = if ($codexStale) { '待更新' } else { $record.value }
        Set-ValueLabel $entry.Value $displayValue $tone
        $entry.Detail.Text = if ($codexStale) { '上次結果 · ' + $record.detail }
            elseif ($record.observedAt -or -not $record.error) { $record.detail } else { $record.error }
        $entry.Value.ToolTip = $record.error
        $entry.Detail.ToolTip = $record.error
        $stamp = ''
        $lastSuccess = if ($record.lastSuccessAt) { $record.lastSuccessAt } else { $record.observedAt }
        if ($lastSuccess) {
            $when = [TimeZoneInfo]::ConvertTime([DateTimeOffset]::Parse($lastSuccess),$script:taipei)
            $stamp = $when.ToString('MM/dd HH:mm')
            if ($record.error -or $record.snapshot) { $stamp = '上次讀取 ' + $stamp }
            else { $stamp = '檢查 ' + $stamp }
        }
        if ($record.error -and $lastSuccess) { $stamp += ' · 未連線' }
        $entry.Stamp.Text = $stamp
        $entry.Stamp.Visibility = if ($stamp) {'Visible'} else {'Collapsed'}
    }
    Update-StripText
}

function Set-RefreshState([bool]$running) {
    $script:refresh.IsEnabled = -not $running
    $script:footer.Text = if ($running) {'更新中 · 台北時間'} else {'台北時間 · 每 10 分鐘檢查 · ' + $script:version}
}

function Start-Collector([switch]$Manual) {
    if ($null -ne $script:collector) { return }
    $arguments = @('"' + $script:collectorPath + '"')
    if ($Manual) { $arguments += '--force' }
    $launch = New-Object Diagnostics.ProcessStartInfo
    $launch.FileName = $script:node
    $launch.Arguments = $arguments -join ' '
    $launch.WorkingDirectory = $PSScriptRoot
    $launch.UseShellExecute = $false
    $launch.CreateNoWindow = $true
    $script:collector = [Diagnostics.Process]::Start($launch)
    Set-RefreshState $true
    $script:collectorWatch.Start()
}

function New-StripWindow {
    [xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="AI 用量工作列" WindowStyle="None" ResizeMode="NoResize" ShowInTaskbar="False"
        AllowsTransparency="True" Topmost="True" ShowActivated="False" Background="Transparent"
        FontFamily="Segoe UI, Microsoft JhengHei">
 <Button x:Name="StripButton" Padding="2,0" Background="#29374A" BorderBrush="#51627B" Foreground="#F2F6FE"
         AutomationProperties.Name="AI 用量明細">
  <Button.Template>
   <ControlTemplate TargetType="Button">
    <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
            BorderThickness="1" CornerRadius="5" Padding="{TemplateBinding Padding}">
     <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>
   </ControlTemplate>
  </Button.Template>
  <TextBlock x:Name="StripValue" FontSize="11" FontWeight="SemiBold" Foreground="#F2F6FE" TextWrapping="NoWrap"/>
 </Button>
</Window>
'@
    $xamlReader = [Xml.XmlNodeReader]::new($xaml)
    $script:strip = [Windows.Markup.XamlReader]::Load($xamlReader)
    $script:stripLabel = $script:strip.FindName('StripValue')
    $script:stripButton = $script:strip.FindName('StripButton')
    $script:stripMeasure = [Windows.Controls.TextBlock]::new()
    $script:stripMeasure.FontFamily = $script:strip.FontFamily
    $script:stripMeasure.FontWeight = 'SemiBold'
    $script:stripMeasure.FontSize = $script:stripLabel.FontSize
}

function Test-StripTextFits([string]$text) {
    $script:stripMeasure.Text = $text
    $script:stripMeasure.Measure([Windows.Size]::new([double]::PositiveInfinity,40))
    return $script:stripMeasure.DesiredSize.Width + 6 -le $script:stripWidth
}

function Update-StripText {
    if ($null -eq $script:stripLabel -or $script:stripWidth -le 0) { return }
    $caps = [ordered]@{codex=@('Codex','Cdx','Cd'); claude=@('Claude','Cld','Cl'); antigravity=@('Antigravity','AG','AG')}
    $values = @(foreach ($key in $caps.Keys) {
        $entry = $script:controls[$key]
        $value = if ($entry.Value.ToolTip) { '—' } else { $entry.Value.Text }
        if ($value -match '^\d+(\.\d+)?%$') { $value } else { '—' }
    })
    $names = @($caps.Values)
    $together = @(for ($i=0; $i -lt $names.Count; $i++) { $names[$i][1] + ' ' + $values[$i] }) -join '  ·  '
    if (Test-StripTextFits $together) {
        $script:rotate.Stop()
        $text = $together
    } else {
        $text = ''
        foreach ($candidate in $names[$script:displaySlot]) {
            $label = $candidate + ' ' + $values[$script:displaySlot]
            if (Test-StripTextFits $label) { $text = $label; break }
        }
        if (-not $script:rotate.IsEnabled) { $script:rotate.Start() }
    }
    if (-not $text) {
        $script:stripLabel.Text = ''
        Hide-Strip
        return
    }
    if ($script:stripLabel.Text -cne $text) { $script:stripLabel.Text = $text }
}

function Hide-Strip {
    $script:rotate.Stop()
    $script:strip.Hide()
    if (-not $script:pinned -and $script:window.IsVisible) { Hide-Details }
}

function Get-TaskbarPlacement {
    $shell = [UsagePanelTaskbar]::FindWindow('Shell_TrayWnd',$null)
    if ($shell -eq [IntPtr]::Zero -or -not [UsagePanelTaskbar]::IsWindowVisible($shell)) { return }
    $bar = New-Object UsagePanelTaskbar+ScreenRect
    if (-not [UsagePanelTaskbar]::GetWindowRect($shell,[ref]$bar)) { return }
    $scale = [UsagePanelTaskbar]::GetDpiForWindow($shell) / 96
    if ($scale -le 0) { return }
    if ($bar.Bottom - $bar.Top -lt 20) { return }
    $foreground = [UsagePanelTaskbar]::GetForegroundWindow()
    $occupant = New-Object UsagePanelTaskbar+ScreenRect
    if ($foreground -ne $shell -and [UsagePanelTaskbar]::GetWindowRect($foreground,[ref]$occupant) -and
        $occupant.Left -le $bar.Left -and $occupant.Right -ge $bar.Right -and
        $occupant.Top -lt $bar.Top -and $occupant.Bottom -ge $bar.Bottom) { return }

    $root = [Windows.Automation.AutomationElement]::FromHandle($shell)
    $elements = [Windows.Automation.AutomationElement]
    $descendants = [Windows.Automation.TreeScope]::Descendants
    $frameCondition = [Windows.Automation.PropertyCondition]::new($elements::ClassNameProperty,'Taskbar.TaskbarFrameAutomationPeer')
    $frame = $root.FindFirst($descendants,$frameCondition)
    if ($null -eq $frame -or $frame.Current.IsOffscreen) { return }
    $physical = $frame.Current.BoundingRectangle
    if ($physical.IsEmpty -or $physical.Height -lt 24 * $scale -or
        $physical.Bottom -gt [Windows.SystemParameters]::PrimaryScreenHeight * $scale + 2) { return }
    $appCondition = [Windows.Automation.PropertyCondition]::new($elements::ClassNameProperty,'Taskbar.TaskListButtonAutomationPeer')
    $notifyCondition = [Windows.Automation.PropertyCondition]::new($elements::ClassNameProperty,'SystemTray.NormalButton')
    $appEnd = $physical.Left
    foreach ($button in $root.FindAll($descendants,$appCondition)) {
        $record = $button.Current
        if (-not $record.IsOffscreen) { $appEnd = [Math]::Max($appEnd,$record.BoundingRectangle.Right) }
    }
    $notifyStart = $physical.Right
    $notifyVisible = $false
    foreach ($button in $root.FindAll($descendants,$notifyCondition)) {
        $record = $button.Current
        $rect = $record.BoundingRectangle
        if (-not $record.IsOffscreen -and -not $rect.IsEmpty) {
            $notifyVisible = $true
            $notifyStart = [Math]::Min($notifyStart,$rect.Left)
        }
    }
    if ($appEnd -eq $physical.Left -or -not $notifyVisible) { return }
    $width = [Math]::Min(248,($notifyStart - $appEnd) / $scale - 4)
    if ($width -lt 44) { return }
    $height = [Math]::Min(28,$physical.Height / $scale - 8)
    return @{
        Shell = $shell
        Left = $appEnd / $scale + 2
        Top = $physical.Top / $scale + ($physical.Height / $scale - $height) / 2
        Width = $width
        Height = $height
    }
}

function Update-StripPlacement {
    try { $place = Get-TaskbarPlacement } catch { $place = $null }
    if ($null -eq $place) { if ($script:strip.IsVisible) { Hide-Strip }; return }
    $changed = $script:stripWidth -ne $place.Width
    $script:stripWidth = $place.Width
    foreach ($key in @('Left','Top','Width','Height')) {
        if ($script:strip.$key -ne $place[$key]) { $script:strip.$key = $place[$key] }
    }
    if ($changed -or -not $script:strip.IsVisible) { Update-StripText }
    if (-not $script:strip.IsVisible -and $script:stripLabel.Text) {
        $script:strip.Show()
    }
    if ($script:strip.IsVisible) {
        $handle = [Windows.Interop.WindowInteropHelper]::new($script:strip).Handle
        [UsagePanelTaskbar]::KeepStripAboveTaskbar($handle,$place.Shell)
    }
}

function Show-Details([switch]$Pin) {
    $script:pinned = [bool]$Pin
    $script:hoverClose.Stop()
    $script:window.Show()
    Pin-LowerRight
}

function Hide-Details {
    $script:pinned = $false
    $script:hoverClose.Stop()
    $script:window.Hide()
}

function Open-BillingMenu {
    $menu = New-Object Windows.Controls.ContextMenu
    $menu.PlacementTarget = $script:billing
    $menu.Placement = 'Bottom'
    $openai = New-Object Windows.Controls.MenuItem
    $openai.Header = 'OpenAI API 帳務'
    $openai.Add_Click({ Start-Process 'https://platform.openai.com/settings/organization/billing/credit-grants' })
    $claude = New-Object Windows.Controls.MenuItem
    $claude.Header = 'Claude API 帳務'
    $claude.Add_Click({ Start-Process 'https://platform.claude.com/spending/billing' })
    [void]$menu.Items.Add($openai)
    [void]$menu.Items.Add($claude)
    $menu.IsOpen = $true
}

if ($Verify) {
    $place = Get-TaskbarPlacement
    $place | ConvertTo-Json -Compress
    Read-PresentationState
    if ($place) {
        New-StripWindow
        $script:rotate = [Windows.Threading.DispatcherTimer]::new()
        $script:stripWidth = $place.Width
        for ($script:displaySlot=0; $script:displaySlot -lt 3; $script:displaySlot++) {
            Update-StripText
            'Strip: ' + $script:stripLabel.Text
        }
        $script:rotate.Stop()
    }
    $content = $script:window.Content
    $content.Measure([Windows.Size]::new(370,1000))
    $content.Arrange([Windows.Rect]::new(0,0,370,$content.DesiredSize.Height))
    foreach ($key in @('codex','claude','antigravity')) {
        $entry = $script:controls[$key]
        '{0} {1} FontSize={2} ValueBox={3:N1}' -f $key,$entry.Value.Text,$entry.Value.FontSize,$entry.ValueBox.ActualWidth
    }
    'Codex reset availability: ' + $script:resetOverview.Text
    if ($script:resetBadge.Visibility -eq 'Visible') { 'Codex nearest reset expiry: ' + $script:resetBadgeText.Text }
    Set-RefreshState $false
    if ($VerifyImage) {
        $height = $content.DesiredSize.Height
        $image = [Windows.Media.Imaging.RenderTargetBitmap]::new(
            [int][Math]::Ceiling(370 * 1.25),[int][Math]::Ceiling($height * 1.25),120,120,
            [Windows.Media.PixelFormats]::Pbgra32
        )
        $image.Render($content)
        $encoder = New-Object Windows.Media.Imaging.PngBitmapEncoder
        $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($image))
        $file = [IO.File]::Open($VerifyImage,[IO.FileMode]::Create,[IO.FileAccess]::Write)
        try { $encoder.Save($file) } finally { $file.Dispose() }
        'Rendered {0}×{1} at 125% DPI' -f $image.PixelWidth,$image.PixelHeight
    }
    return
}

$mutex = New-Object Threading.Mutex($false, 'Local\AIUsagePanel')
try {
    $owner = $false
    try { $owner = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $owner = $true }
    if (-not $owner) { return }
    $script:window.Add_SizeChanged({ Pin-LowerRight })
    $script:window.Add_SourceInitialized({ Pin-LowerRight })
    New-StripWindow
    $script:rotate = New-Object Windows.Threading.DispatcherTimer
    $script:rotate.Interval = [TimeSpan]::FromSeconds(3)
    $script:rotate.Add_Tick({
        $script:displaySlot = ($script:displaySlot + 1) % 3
        Update-StripText
    })
    $script:hoverOpen = New-Object Windows.Threading.DispatcherTimer
    $script:hoverOpen.Interval = [TimeSpan]::FromMilliseconds(180)
    $script:hoverOpen.Add_Tick({
        $script:hoverOpen.Stop()
        if ($script:strip.IsMouseOver -and -not $script:window.IsVisible -and -not $script:blockHover) { Show-Details }
    })
    $script:hoverClose = New-Object Windows.Threading.DispatcherTimer
    $script:hoverClose.Interval = [TimeSpan]::FromMilliseconds(650)
    $script:hoverClose.Add_Tick({
        $script:hoverClose.Stop()
        if (-not $script:pinned -and -not $script:strip.IsMouseOver -and -not $script:window.IsMouseOver) { Hide-Details }
    })
    $script:strip.Add_MouseEnter({
        $script:hoverClose.Stop()
        if (-not $script:blockHover -and -not $script:window.IsVisible) { $script:hoverOpen.Start() }
    })
    $script:strip.Add_MouseLeave({
        $script:blockHover = $false
        $script:hoverOpen.Stop()
        if (-not $script:pinned) { $script:hoverClose.Start() }
    })
    $script:window.Add_MouseEnter({ $script:hoverClose.Stop() })
    $script:window.Add_MouseLeave({ if (-not $script:pinned) { $script:hoverClose.Start() } })
    $script:stripButton.Add_Click({ Show-Details -Pin })
    $script:fold.Add_Click({ $script:blockHover = $script:strip.IsMouseOver; Hide-Details })
    $script:window.Add_PreviewKeyDown({
        if ($_.Key -eq 'Escape') {
            $script:blockHover = $script:strip.IsMouseOver
            Hide-Details
            $_.Handled = $true
        }
    })
    $script:refresh.Add_Click({ Start-Collector -Manual })
    $script:billing.Add_Click({ Open-BillingMenu })
    $context = New-Object Windows.Controls.ContextMenu
    $exitAction = New-Object Windows.Controls.MenuItem
    $exitAction.Header = '結束 AI 用量面板'
    $exitAction.Add_Click({ $script:window.Close() })
    [void]$context.Items.Add($exitAction)
    $script:stripButton.ContextMenu = $context

    $placement = New-Object Windows.Threading.DispatcherTimer
    $placement.Interval = [TimeSpan]::FromMilliseconds(1500)
    $placement.Add_Tick({ Update-StripPlacement })

    $script:collectorWatch = New-Object Windows.Threading.DispatcherTimer
    $script:collectorWatch.Interval = [TimeSpan]::FromMilliseconds(700)
    $script:collectorWatch.Add_Tick({
        Read-PresentationState
        if ($script:collector.HasExited) {
            $script:collectorWatch.Stop()
            $script:collector.Dispose()
            $script:collector = $null
            Set-RefreshState $false
        }
    })
    $poll = New-Object Windows.Threading.DispatcherTimer
    $poll.Interval = [TimeSpan]::FromMinutes(10)
    $poll.Add_Tick({ Start-Collector })
    $script:window.Add_Closed({
        $script:collectorWatch.Stop()
        $script:hoverOpen.Stop()
        $script:hoverClose.Stop()
        $script:rotate.Stop()
        $script:expiryTimer.Stop()
        $placement.Stop()
        $poll.Stop()
        $script:strip.Close()
        if ($script:collector) { $script:collector.Dispose() }
        $script:window.Dispatcher.BeginInvokeShutdown([Windows.Threading.DispatcherPriority]::Background)
    })
    Read-PresentationState
    Set-RefreshState $false
    Update-StripPlacement
    $placement.Start()
    $poll.Start()
    Start-Collector
    [Windows.Threading.Dispatcher]::Run()
} finally {
    if ($owner) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
