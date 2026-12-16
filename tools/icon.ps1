param([string]$Out = "$PSScriptRoot\icon.png", [int]$Size = 1024)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationCore, PresentationFramework, WindowsBase
$inv = [System.Globalization.CultureInfo]::InvariantCulture

function Col([string]$hex) { [System.Windows.Media.ColorConverter]::ConvertFromString($hex) }
function Stop([string]$hex, [double]$off) { New-Object System.Windows.Media.GradientStop (Col $hex), $off }
function Lin([double]$x1, [double]$y1, [double]$x2, [double]$y2, $stops) {
    $b = New-Object System.Windows.Media.LinearGradientBrush
    $b.StartPoint = New-Object System.Windows.Point $x1, $y1
    $b.EndPoint = New-Object System.Windows.Point $x2, $y2
    foreach ($s in $stops) { $b.GradientStops.Add($s) }
    $b
}
function Rad($stops) {
    $b = New-Object System.Windows.Media.RadialGradientBrush
    foreach ($s in $stops) { $b.GradientStops.Add($s) }
    $b
}
function Blur([double]$r) { $e = New-Object System.Windows.Media.Effects.BlurEffect; $e.Radius = $r; $e.KernelType = 'Gaussian'; $e }
function Fmt([double]$v) { $v.ToString('0.##', $inv) }

$canvas = New-Object System.Windows.Controls.Canvas
$canvas.Width = 1024; $canvas.Height = 1024
$canvas.Background = Lin 0 0 0 1 @((Stop '#FF10111C' 0), (Stop '#FF05060A' 1))
$canvas.ClipToBounds = $true

function Add($el, [double]$x = 0, [double]$y = 0) {
    [System.Windows.Controls.Canvas]::SetLeft($el, $x)
    [System.Windows.Controls.Canvas]::SetTop($el, $y)
    [void]$canvas.Children.Add($el)
}
function Blob([double]$cx, [double]$cy, [double]$rx, [double]$ry, [string]$inner, [string]$outer) {
    $e = New-Object System.Windows.Shapes.Ellipse
    $e.Width = 2 * $rx; $e.Height = 2 * $ry
    $e.Fill = Rad @((Stop $inner 0), (Stop $outer 0.55), (Stop '#00000000' 1))
    Add $e ($cx - $rx) ($cy - $ry)
}
# Auroras
Blob 230 210 620 520 '#B07C64FF' '#3A6A50FF'
Blob 860 880 600 520 '#905CEBFF' '#3040C8E8'
Blob 700 430 360 300 '#507A5CFF' '#187A5CFF'

function PathEl([string]$data) {
    $p = New-Object System.Windows.Shapes.Path
    $p.Data = [System.Windows.Media.Geometry]::Parse($data)
    $p
}

# Prisma / botón de reproducir: triángulo redondeado
$s = 470.0; $h = $s * [Math]::Sqrt(3) / 2
$cx = 478.0; $cy = 512.0
$V = @(@(($cx - $h / 3), ($cy - $s / 2)), @(($cx + 2 * $h / 3), $cy), @(($cx - $h / 3), ($cy + $s / 2)))
$r = 64.0
$parts = @()
for ($i = 0; $i -lt 3; $i++) {
    $prev = $V[($i + 2) % 3]; $cur = $V[$i]; $next = $V[($i + 1) % 3]
    $d1x = $prev[0] - $cur[0]; $d1y = $prev[1] - $cur[1]; $l1 = [Math]::Sqrt($d1x * $d1x + $d1y * $d1y)
    $d2x = $next[0] - $cur[0]; $d2y = $next[1] - $cur[1]; $l2 = [Math]::Sqrt($d2x * $d2x + $d2y * $d2y)
    $parts += , @(@(($cur[0] + $d1x / $l1 * $r), ($cur[1] + $d1y / $l1 * $r)), $cur, @(($cur[0] + $d2x / $l2 * $r), ($cur[1] + $d2y / $l2 * $r)))
}
$d = "M $(Fmt $parts[0][2][0]),$(Fmt $parts[0][2][1]) "
for ($k = 1; $k -le 3; $k++) {
    $p = $parts[$k % 3]
    $d += "L $(Fmt $p[0][0]),$(Fmt $p[0][1]) Q $(Fmt $p[1][0]),$(Fmt $p[1][1]) $(Fmt $p[2][0]),$(Fmt $p[2][1]) "
}
$d += "Z"

# Haces de entrada (las fuentes) hacia la cara izquierda
$ex = $cx - $h / 3 + 4
foreach ($src in @(@(90, 318, 'C8B4FF'), @(64, 512, 'F4F6FF'), @(90, 706, '9EF3FF'))) {
    $line = PathEl "M $(Fmt $src[0]),$(Fmt $src[1]) L $(Fmt $ex),$(Fmt $cy)"
    $line.Stroke = Lin 0 0 1 0 @((Stop "#00$($src[2])" 0), (Stop "#D0$($src[2])" 1))
    $line.StrokeThickness = 9; $line.StrokeStartLineCap = 'Round'; $line.StrokeEndLineCap = 'Round'
    Add $line
}

# Haz de salida: un solo sonido
$bx = $V[1][0] - 30
$glowBeam = PathEl "M $(Fmt $bx),$(Fmt $cy) L 990,$(Fmt $cy)"
$glowBeam.Stroke = Lin 0 0 1 0 @((Stop '#C05CEBFF' 0), (Stop '#005CEBFF' 1))
$glowBeam.StrokeThickness = 60; $glowBeam.Effect = Blur 34
Add $glowBeam
$beam = PathEl "M $(Fmt $bx),$(Fmt $cy) L 980,$(Fmt $cy)"
$beam.Stroke = Lin 0 0 1 0 @((Stop '#FFF2FDFF' 0), (Stop '#A05CEBFF' 0.55), (Stop '#005CEBFF' 1))
$beam.StrokeThickness = 16; $beam.StrokeStartLineCap = 'Round'
Add $beam

# Resplandor del prisma
$glow = PathEl $d
$glow.Stroke = Lin 0 0 1 1 @((Stop '#FF9478FF' 0), (Stop '#FF5CEBFF' 1))
$glow.StrokeThickness = 46; $glow.StrokeLineJoin = 'Round'; $glow.Effect = Blur 60
Add $glow

# Cristal
$glass = PathEl $d
$glass.Fill = Lin 0 0 1 1 @((Stop '#559478FF' 0), (Stop '#2A5CEBFF' 1))
Add $glass
$shine = PathEl $d
$shine.Fill = Lin 0 0 0 1 @((Stop '#38FFFFFF' 0), (Stop '#00FFFFFF' 0.6))
Add $shine

# Borde violeta → cian
$edge = PathEl $d
$edge.Stroke = Lin 0 0 1 1 @((Stop '#FFB49CFF' 0), (Stop '#FF78F0FF' 1))
$edge.StrokeThickness = 20; $edge.StrokeLineJoin = 'Round'
Add $edge

$canvas.Measure((New-Object System.Windows.Size 1024, 1024))
$canvas.Arrange((New-Object System.Windows.Rect 0, 0, 1024, 1024))
$canvas.UpdateLayout()
$dpi = 96.0 * $Size / 1024.0
$rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $Size, $Size, $dpi, $dpi, ([System.Windows.Media.PixelFormats]::Pbgra32)
$rtb.Render($canvas)
# iOS exige un icono sin transparencia
$flat = New-Object System.Windows.Media.Imaging.FormatConvertedBitmap $rtb, ([System.Windows.Media.PixelFormats]::Bgr24), $null, 0
$enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
$enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($flat))
$fs = [System.IO.File]::Create($Out)
$enc.Save($fs); $fs.Close()
"ok $Out"
