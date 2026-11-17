Add-Type -AssemblyName System.Drawing

$outputPath = Join-Path $PSScriptRoot '..\PageFlow\Assets.xcassets\AppIcon.appiconset\AppIcon.png'
$bitmap = [System.Drawing.Bitmap]::new(1024, 1024)
$graphics = [System.Drawing.Graphics]::FromImage($bitmap)
$graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$graphics.Clear([System.Drawing.Color]::FromArgb(25, 64, 51))

$pageShadow = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(17, 45, 38))
$pageLeft = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(230, 245, 235))
$pageRight = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(252, 252, 246))
$spinePen = [System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(40, 101, 78), 11)
$scanPen = [System.Drawing.Pen]::new([System.Drawing.Color]::FromArgb(228, 167, 100), 19)
$scanPen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
$scanPen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round

$leftShadow = [System.Drawing.PointF[]]@(
    [System.Drawing.PointF]::new(194, 305),
    [System.Drawing.PointF]::new(500, 365),
    [System.Drawing.PointF]::new(500, 790),
    [System.Drawing.PointF]::new(194, 730)
)
$rightShadow = [System.Drawing.PointF[]]@(
    [System.Drawing.PointF]::new(524, 365),
    [System.Drawing.PointF]::new(830, 305),
    [System.Drawing.PointF]::new(830, 730),
    [System.Drawing.PointF]::new(524, 790)
)
$leftPage = [System.Drawing.PointF[]]@(
    [System.Drawing.PointF]::new(210, 275),
    [System.Drawing.PointF]::new(500, 335),
    [System.Drawing.PointF]::new(500, 760),
    [System.Drawing.PointF]::new(210, 700)
)
$rightPage = [System.Drawing.PointF[]]@(
    [System.Drawing.PointF]::new(524, 335),
    [System.Drawing.PointF]::new(814, 275),
    [System.Drawing.PointF]::new(814, 700),
    [System.Drawing.PointF]::new(524, 760)
)

$graphics.FillPolygon($pageShadow, $leftShadow)
$graphics.FillPolygon($pageShadow, $rightShadow)
$graphics.FillPolygon($pageLeft, $leftPage)
$graphics.FillPolygon($pageRight, $rightPage)
$graphics.DrawLine($spinePen, 512, 332, 512, 753)
$graphics.DrawLine($scanPen, 264, 522, 760, 522)

$bitmap.Save($outputPath, [System.Drawing.Imaging.ImageFormat]::Png)
$scanPen.Dispose()
$spinePen.Dispose()
$pageRight.Dispose()
$pageLeft.Dispose()
$pageShadow.Dispose()
$graphics.Dispose()
$bitmap.Dispose()
