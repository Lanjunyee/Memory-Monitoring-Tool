#Requires -Version 5.1
# ---------------------------------------------------------------------------
# MemoryMonitor.ps1 - 实时系统内存监控浮动小窗 (PowerShell + WPF)
# ---------------------------------------------------------------------------

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        x:Name="MainWindow"
        WindowStyle="None"
        AllowsTransparency="True"
        Background="#E61E1E2E"
        Topmost="True"
        Width="290" Height="350"
        ResizeMode="NoResize"
        ShowInTaskbar="False"
        SnapsToDevicePixels="True"
        UseLayoutRounding="True">
    <Window.Resources>
        <Style x:Key="CloseBtn" TargetType="Button">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#585B70"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="FontSize" Value="14"/>
            <Setter Property="FontWeight" Value="Bold"/>
            <Setter Property="FontFamily" Value="Segoe UI"/>
            <Setter Property="Width" Value="24"/>
            <Setter Property="Height" Value="24"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Background="{TemplateBinding Background}" CornerRadius="4">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="MenuBtn" TargetType="Button">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#585B70"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontFamily" Value="Segoe UI"/>
            <Setter Property="Width" Value="24"/>
            <Setter Property="Height" Value="24"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Background="{TemplateBinding Background}" CornerRadius="4">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Grid Margin="14,8,14,10">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="6"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="4"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="2"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
        </Grid.RowDefinitions>
        <!-- Title bar -->
        <Grid Grid.Row="0">
            <TextBlock x:Name="TitleLabel" Text="  系统内存监控"
                       Foreground="#CDD6F4" FontFamily="Microsoft YaHei UI"
                       FontSize="12" FontWeight="Bold" VerticalAlignment="Center"/>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                <Button x:Name="MenuButton" Style="{StaticResource MenuBtn}"
                        Content="…" ToolTip="右键菜单"/>
                <Button x:Name="CloseButton" Style="{StaticResource CloseBtn}"
                        Content="&#x2715;" ToolTip="退出"/>
            </StackPanel>
        </Grid>
        <!-- Progress bar -->
        <Grid Grid.Row="2" Height="26">
            <Border CornerRadius="5" Background="#313244"/>
            <Border x:Name="BarFill" CornerRadius="5" Background="#A6E3A1"
                    HorizontalAlignment="Left" Width="0" MinWidth="0"/>
            <TextBlock x:Name="BarPct" Text="0.0%"
                       HorizontalAlignment="Center" VerticalAlignment="Center"
                       Foreground="#CDD6F4" FontSize="11" FontWeight="Bold"
                       FontFamily="Segoe UI"/>
        </Grid>
        <!-- Memory numbers -->
        <StackPanel Grid.Row="3" HorizontalAlignment="Center" Margin="0,4,0,0">
            <TextBlock x:Name="MemUsed" Text="-- GB / -- GB"
                       Foreground="#CDD6F4" FontFamily="Segoe UI"
                       FontSize="22" FontWeight="Bold" HorizontalAlignment="Center"/>
            <TextBlock x:Name="MemPct" Text="--%"
                       Foreground="#585B70" FontFamily="Segoe UI"
                       FontSize="13" FontWeight="Bold" HorizontalAlignment="Center"
                       Margin="0,1,0,0"/>
        </StackPanel>
        <!-- Separator -->
        <Border Grid.Row="5" Height="1" Background="#45475A" Margin="8,0"/>
        <!-- Process header -->
        <Grid Grid.Row="6">
            <TextBlock Text="进程" Foreground="#585B70"
                       FontFamily="Microsoft YaHei UI" FontSize="9"
                       HorizontalAlignment="Left"/>
            <TextBlock Text="内存" Foreground="#585B70"
                       FontFamily="Microsoft YaHei UI" FontSize="9"
                       HorizontalAlignment="Right"/>
        </Grid>
        <!-- Process list container -->
        <StackPanel x:Name="ProcPanel" Grid.Row="8" Margin="0,2,0,0"/>
    </Grid>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

# Get named controls
$BarFill   = $window.FindName("BarFill")
$BarPct    = $window.FindName("BarPct")
$MemUsed   = $window.FindName("MemUsed")
$MemPct    = $window.FindName("MemPct")
$ProcPanel = $window.FindName("ProcPanel")
$CloseBtn  = $window.FindName("CloseButton")
$MenuBtn   = $window.FindName("MenuButton")

# Color palette
$Green  = "#A6E3A1"
$Yellow = "#F9E2AF"
$Red    = "#F38BA8"

# ── Helpers ──
function Format-Bytes($bytes) {
    $n = [double]$bytes
    foreach ($unit in @("B", "KB", "MB", "GB", "TB")) {
        if ($n -lt 1024.0) { return "{0:F1} {1}" -f $n, $unit }
        $n /= 1024.0
    }
    return "{0:F1} PB" -f $n
}

function Limit-Name($name, $maxLen = 20) {
    if ($name.Length -gt $maxLen) { return $name.Substring(0, $maxLen - 1) + "…" }
    return $name
}

# ── Build 5 process rows ──
$procRows = @()
for ($i = 0; $i -lt 5; $i++) {
    $grid = New-Object System.Windows.Controls.Grid
    $grid.Height = 20; $grid.Margin = "0,1,0,1"

    $nameBlock = New-Object System.Windows.Controls.TextBlock
    $nameBlock.Foreground = "#CDD6F4"
    $nameBlock.FontFamily = "Microsoft YaHei UI"
    $nameBlock.FontSize = 10
    $nameBlock.HorizontalAlignment = "Left"
    $nameBlock.VerticalAlignment = "Center"
    $nameBlock.TextTrimming = "CharacterEllipsis"
    $nameBlock.MaxWidth = 180
    [void]$grid.AddChild($nameBlock)

    $memBlock = New-Object System.Windows.Controls.TextBlock
    $memBlock.Foreground = "#89B4FA"
    $memBlock.FontFamily = "Microsoft YaHei UI"
    $memBlock.FontSize = 10
    $memBlock.HorizontalAlignment = "Right"
    $memBlock.VerticalAlignment = "Center"
    [void]$grid.AddChild($memBlock)

    [void]$ProcPanel.AddChild($grid)
    $procRows += @{ Name = $nameBlock; Mem = $memBlock }
}

# ── Update progress bar ──
function Update-ProgressBar($pct) {
    $parentWidth = $BarFill.Parent.ActualWidth
    if ($parentWidth -le 0) { $parentWidth = 260 }
    $barWidth = [Math]::Max(0, [Math]::Min($parentWidth, $parentWidth * $pct / 100.0))
    $BarFill.Width = $barWidth
    $BarPct.Text = "{0:F1}%" -f $pct
    if ($pct -lt 60)      { $BarFill.Background = $Green }
    elseif ($pct -lt 85)  { $BarFill.Background = $Yellow }
    else                  { $BarFill.Background = $Red }
}

# ── Data refresh ──
function Update-Data {
    # System memory
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
        $totalKB = [double]$os.TotalVisibleMemorySize
        $freeKB  = [double]$os.FreePhysicalMemory
        $usedKB  = $totalKB - $freeKB
        $pct = $usedKB / $totalKB * 100.0
        $MemUsed.Text = "{0} / {1}" -f (Format-Bytes ($usedKB * 1024)), (Format-Bytes ($totalKB * 1024))
        $MemPct.Text  = "{0:F1}%" -f $pct
        Update-ProgressBar $pct
    } catch {
        $MemUsed.Text = "无法获取"
        $MemPct.Text  = "--%"
    }

    # Top 5 processes
    try {
        $top = Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 5 ProcessName, WorkingSet64
        for ($i = 0; $i -lt 5; $i++) {
            if ($i -lt $top.Count) {
                $procRows[$i].Name.Text = Limit-Name $top[$i].ProcessName
                $procRows[$i].Mem.Text  = Format-Bytes $top[$i].WorkingSet64
            } else {
                $procRows[$i].Name.Text = ""
                $procRows[$i].Mem.Text  = ""
            }
        }
    } catch {
        for ($i = 0; $i -lt 5; $i++) { $procRows[$i].Name.Text = ""; $procRows[$i].Mem.Text = "" }
    }
}

# ── Events ──
$CloseBtn.Add_Click({ $window.Close() })
$CloseBtn.Add_MouseEnter({ $CloseBtn.Foreground = $Red })
$CloseBtn.Add_MouseLeave({ $CloseBtn.Foreground = "#585B70" })
$MenuBtn.Add_MouseEnter({ $MenuBtn.Foreground = "#89B4FA" })
$MenuBtn.Add_MouseLeave({ $MenuBtn.Foreground = "#585B70" })

# Right-click context menu
$ctxMenu = New-Object System.Windows.Controls.ContextMenu
$exitItem = New-Object System.Windows.Controls.MenuItem
$exitItem.Header = "退出"
$exitItem.Add_Click({ $window.Close() })
[void]$ctxMenu.Items.Add($exitItem)
$window.ContextMenu = $ctxMenu

# Drag window
$window.Add_MouseLeftButtonDown({ $window.DragMove() })

# ── 1-second refresh timer ──
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(1000)
$timer.Add_Tick({ Update-Data })
$timer.Start()

# Initial data load
Update-Data

# ── Position at top-right and show ──
$window.WindowStartupLocation = "Manual"
$window.Left = [System.Windows.SystemParameters]::PrimaryScreenWidth - 310
$window.Top  = 40

$window.ShowDialog() | Out-Null