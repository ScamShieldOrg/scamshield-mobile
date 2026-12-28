[CmdletBinding()]
param(
    [string]$SourcePath = '',
    [string]$RepoRoot = '',
    [switch]$SplashOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
} else {
    $RepoRoot = (Resolve-Path $RepoRoot).Path
}

if ([string]::IsNullOrWhiteSpace($SourcePath)) {
    $SourcePath = Join-Path $RepoRoot 'assets\images\scamshield_logo.png'
}

if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
    throw "Source logo file not found: $SourcePath"
}

Add-Type -AssemblyName System.Drawing

if (-not ('ScamShieldBrandIconImaging' -as [type])) {
    Add-Type -ReferencedAssemblies 'System.Drawing' -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public static class ScamShieldBrandIconImaging
{
    public static Rectangle MeasureAlphaBounds(Bitmap source, byte alphaThreshold)
    {
        int width = source.Width;
        int height = source.Height;
        Bitmap argb = source.PixelFormat == PixelFormat.Format32bppArgb
            ? source
            : source.Clone(new Rectangle(0, 0, width, height), PixelFormat.Format32bppArgb);
        bool cloned = !ReferenceEquals(argb, source);

        try
        {
            BitmapData data = argb.LockBits(
                new Rectangle(0, 0, width, height),
                ImageLockMode.ReadOnly,
                PixelFormat.Format32bppArgb);
            try
            {
                int stride = data.Stride;
                int byteCount = Math.Abs(stride) * height;
                byte[] buffer = new byte[byteCount];
                Marshal.Copy(data.Scan0, buffer, 0, byteCount);

                int minX = width;
                int minY = height;
                int maxX = -1;
                int maxY = -1;

                for (int y = 0; y < height; y++)
                {
                    int rowOffset = y * stride;
                    for (int x = 0; x < width; x++)
                    {
                        byte alpha = buffer[rowOffset + (x * 4) + 3];
                        if (alpha > alphaThreshold)
                        {
                            if (x < minX) minX = x;
                            if (x > maxX) maxX = x;
                            if (y < minY) minY = y;
                            if (y > maxY) maxY = y;
                        }
                    }
                }

                if (maxX < minX || maxY < minY)
                {
                    throw new InvalidOperationException(
                        string.Format("No visible pixels found with alpha > {0}.", alphaThreshold));
                }

                return Rectangle.FromLTRB(minX, minY, maxX + 1, maxY + 1);
            }
            finally
            {
                argb.UnlockBits(data);
            }
        }
        finally
        {
            if (cloned)
            {
                argb.Dispose();
            }
        }
    }

    public static void RenderIcon(
        Bitmap source,
        Rectangle srcBounds,
        int size,
        double fillRatio,
        string mode,
        string backgroundHex,
        string outputPath)
    {
        PixelFormat targetFormat;
        if (mode == "SolidBackground")
        {
            targetFormat = PixelFormat.Format24bppRgb;
        }
        else if (mode == "Transparent" || mode == "MonochromeWhite")
        {
            targetFormat = PixelFormat.Format32bppArgb;
        }
        else
        {
            throw new ArgumentException("Unsupported render mode: " + mode, "mode");
        }

        double maxDim = Math.Max(srcBounds.Width, srcBounds.Height);
        double scale = (size * fillRatio) / maxDim;
        float destWidth = (float)(srcBounds.Width * scale);
        float destHeight = (float)(srcBounds.Height * scale);
        float destX = (float)((size - destWidth) / 2.0);
        float destY = (float)((size - destHeight) / 2.0);
        RectangleF destRect = new RectangleF(destX, destY, destWidth, destHeight);
        RectangleF srcRect = new RectangleF(srcBounds.X, srcBounds.Y, srcBounds.Width, srcBounds.Height);

        using (Bitmap canvas = new Bitmap(size, size, targetFormat))
        {
            using (Graphics graphics = Graphics.FromImage(canvas))
            {
                graphics.CompositingQuality = CompositingQuality.HighQuality;
                graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
                graphics.SmoothingMode = SmoothingMode.HighQuality;
                graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;

                if (mode == "SolidBackground")
                {
                    Color bg = ColorTranslator.FromHtml(string.IsNullOrEmpty(backgroundHex) ? "#FFFFFF" : backgroundHex);
                    graphics.Clear(bg);
                    graphics.CompositingMode = CompositingMode.SourceOver;
                }
                else
                {
                    graphics.Clear(Color.Transparent);
                    graphics.CompositingMode = CompositingMode.SourceOver;
                }

                graphics.DrawImage(source, destRect, srcRect, GraphicsUnit.Pixel);
            }

            if (mode == "MonochromeWhite")
            {
                ConvertToMonochromeWhite(canvas);
            }

            canvas.Save(outputPath, ImageFormat.Png);
        }
    }

    public static void RenderSplashBranding(
        int width,
        int height,
        string text,
        string textColorHex,
        float fontSizePx,
        string outputPath)
    {
        using (Bitmap canvas = new Bitmap(width, height, PixelFormat.Format32bppArgb))
        {
            using (Graphics graphics = Graphics.FromImage(canvas))
            {
                graphics.CompositingQuality = CompositingQuality.HighQuality;
                graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
                graphics.SmoothingMode = SmoothingMode.AntiAlias;
                graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;
                graphics.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
                graphics.Clear(Color.Transparent);

                Color textColor = ColorTranslator.FromHtml(textColorHex);
                using (Font font = new Font("Segoe UI", fontSizePx, FontStyle.Bold, GraphicsUnit.Pixel))
                using (SolidBrush brush = new SolidBrush(textColor))
                using (StringFormat format = new StringFormat())
                {
                    format.Alignment = StringAlignment.Center;
                    format.LineAlignment = StringAlignment.Center;
                    RectangleF bounds = new RectangleF(0, 0, width, height);
                    graphics.DrawString(text, font, brush, bounds, format);
                }
            }

            canvas.Save(outputPath, ImageFormat.Png);
        }
    }

    private static void ConvertToMonochromeWhite(Bitmap bitmap)
    {
        int width = bitmap.Width;
        int height = bitmap.Height;
        BitmapData data = bitmap.LockBits(
            new Rectangle(0, 0, width, height),
            ImageLockMode.ReadWrite,
            PixelFormat.Format32bppArgb);
        try
        {
            int stride = data.Stride;
            int byteCount = Math.Abs(stride) * height;
            byte[] buffer = new byte[byteCount];
            Marshal.Copy(data.Scan0, buffer, 0, byteCount);

            for (int y = 0; y < height; y++)
            {
                int rowOffset = y * stride;
                for (int x = 0; x < width; x++)
                {
                    int idx = rowOffset + (x * 4);
                    buffer[idx] = 255;
                    buffer[idx + 1] = 255;
                    buffer[idx + 2] = 255;
                }
            }

            Marshal.Copy(buffer, 0, data.Scan0, byteCount);
        }
        finally
        {
            bitmap.UnlockBits(data);
        }
    }
}
'@
}

$Specs = @(
    # 1. Flutter in-app asset
    @{ Path = 'assets/images/scamshield_logo.png'; Size = 512; FillRatio = 0.94; Mode = 'Transparent'; BackgroundHex = $null }

    # 2. Android legacy launcher icons (5 densities)
    @{ Path = 'android/app/src/main/res/mipmap-mdpi/ic_launcher.png'; Size = 48; FillRatio = 0.90; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/mipmap-hdpi/ic_launcher.png'; Size = 72; FillRatio = 0.90; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/mipmap-xhdpi/ic_launcher.png'; Size = 96; FillRatio = 0.90; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png'; Size = 144; FillRatio = 0.90; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png'; Size = 192; FillRatio = 0.90; Mode = 'Transparent'; BackgroundHex = $null }

    # 3. Android API 26+ adaptive icon foregrounds (5 densities)
    @{ Path = 'android/app/src/main/res/mipmap-mdpi/ic_launcher_foreground.png'; Size = 108; FillRatio = 0.60; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/mipmap-hdpi/ic_launcher_foreground.png'; Size = 162; FillRatio = 0.60; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/mipmap-xhdpi/ic_launcher_foreground.png'; Size = 216; FillRatio = 0.60; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/mipmap-xxhdpi/ic_launcher_foreground.png'; Size = 324; FillRatio = 0.60; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher_foreground.png'; Size = 432; FillRatio = 0.60; Mode = 'Transparent'; BackgroundHex = $null }

    # 4. Android notification small icons (monochrome white silhouette, 5 densities)
    @{ Path = 'android/app/src/main/res/drawable-mdpi/ic_stat_scamshield.png'; Size = 24; FillRatio = 0.90; Mode = 'MonochromeWhite'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/drawable-hdpi/ic_stat_scamshield.png'; Size = 36; FillRatio = 0.90; Mode = 'MonochromeWhite'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/drawable-xhdpi/ic_stat_scamshield.png'; Size = 48; FillRatio = 0.90; Mode = 'MonochromeWhite'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/drawable-xxhdpi/ic_stat_scamshield.png'; Size = 72; FillRatio = 0.90; Mode = 'MonochromeWhite'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/drawable-xxxhdpi/ic_stat_scamshield.png'; Size = 96; FillRatio = 0.90; Mode = 'MonochromeWhite'; BackgroundHex = $null }

    # 5. Android notification large icon
    @{ Path = 'android/app/src/main/res/drawable-nodpi/ic_notification_logo.png'; Size = 192; FillRatio = 0.92; Mode = 'Transparent'; BackgroundHex = $null }

    # 6. Android splash center logos (legacy < API 31: 96dp; Android 12+ API 31+: 288dp safe circle)
    @{ Path = 'android/app/src/main/res/drawable-mdpi/launch_logo.png'; Size = 96; FillRatio = 0.94; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/drawable-hdpi/launch_logo.png'; Size = 144; FillRatio = 0.94; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/drawable-xhdpi/launch_logo.png'; Size = 192; FillRatio = 0.94; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/drawable-xxhdpi/launch_logo.png'; Size = 288; FillRatio = 0.94; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/drawable-xxxhdpi/launch_logo.png'; Size = 384; FillRatio = 0.94; Mode = 'Transparent'; BackgroundHex = $null }

    @{ Path = 'android/app/src/main/res/drawable-mdpi/launch_logo_android12.png'; Size = 288; FillRatio = 0.42; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/drawable-hdpi/launch_logo_android12.png'; Size = 432; FillRatio = 0.42; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/drawable-xhdpi/launch_logo_android12.png'; Size = 576; FillRatio = 0.42; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/drawable-xxhdpi/launch_logo_android12.png'; Size = 864; FillRatio = 0.42; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'android/app/src/main/res/drawable-xxxhdpi/launch_logo_android12.png'; Size = 1152; FillRatio = 0.42; Mode = 'Transparent'; BackgroundHex = $null }

    # 7. iOS LaunchImage.imageset (96pt @1x/@2x/@3x, transparent background)
    @{ Path = 'ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage.png'; Size = 96; FillRatio = 0.94; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage@2x.png'; Size = 192; FillRatio = 0.94; Mode = 'Transparent'; BackgroundHex = $null }
    @{ Path = 'ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage@3x.png'; Size = 288; FillRatio = 0.94; Mode = 'Transparent'; BackgroundHex = $null }

    # 8. iOS AppIcon.appiconset (all 15 PNGs, opaque white background, Format24bppRgb)
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-20x20@1x.png'; Size = 20; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-20x20@2x.png'; Size = 40; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-20x20@3x.png'; Size = 60; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-29x29@1x.png'; Size = 29; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-29x29@2x.png'; Size = 58; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-29x29@3x.png'; Size = 87; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-40x40@1x.png'; Size = 40; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-40x40@2x.png'; Size = 80; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-40x40@3x.png'; Size = 120; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-60x60@2x.png'; Size = 120; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-60x60@3x.png'; Size = 180; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-76x76@1x.png'; Size = 76; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-76x76@2x.png'; Size = 152; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-83.5x83.5@2x.png'; Size = 167; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
    @{ Path = 'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png'; Size = 1024; FillRatio = 0.78; Mode = 'SolidBackground'; BackgroundHex = '#FFFFFF' }
)

$BrandingSpecs = @(
    # Android 12+ branding slot is 200x80dp; reused for legacy Android & iOS bottom branding.
    @{ Path = 'android/app/src/main/res/drawable-mdpi/launch_branding.png'; Width = 200; Height = 80; FontSize = 22.0; ColorHex = '#187858' }
    @{ Path = 'android/app/src/main/res/drawable-hdpi/launch_branding.png'; Width = 300; Height = 120; FontSize = 33.0; ColorHex = '#187858' }
    @{ Path = 'android/app/src/main/res/drawable-xhdpi/launch_branding.png'; Width = 400; Height = 160; FontSize = 44.0; ColorHex = '#187858' }
    @{ Path = 'android/app/src/main/res/drawable-xxhdpi/launch_branding.png'; Width = 600; Height = 240; FontSize = 66.0; ColorHex = '#187858' }
    @{ Path = 'android/app/src/main/res/drawable-xxxhdpi/launch_branding.png'; Width = 800; Height = 320; FontSize = 88.0; ColorHex = '#187858' }

    @{ Path = 'android/app/src/main/res/drawable-night-mdpi/launch_branding.png'; Width = 200; Height = 80; FontSize = 22.0; ColorHex = '#4CC998' }
    @{ Path = 'android/app/src/main/res/drawable-night-hdpi/launch_branding.png'; Width = 300; Height = 120; FontSize = 33.0; ColorHex = '#4CC998' }
    @{ Path = 'android/app/src/main/res/drawable-night-xhdpi/launch_branding.png'; Width = 400; Height = 160; FontSize = 44.0; ColorHex = '#4CC998' }
    @{ Path = 'android/app/src/main/res/drawable-night-xxhdpi/launch_branding.png'; Width = 600; Height = 240; FontSize = 66.0; ColorHex = '#4CC998' }
    @{ Path = 'android/app/src/main/res/drawable-night-xxxhdpi/launch_branding.png'; Width = 800; Height = 320; FontSize = 88.0; ColorHex = '#4CC998' }

    @{ Path = 'ios/Runner/Assets.xcassets/LaunchBranding.imageset/LaunchBranding.png'; Width = 200; Height = 80; FontSize = 22.0; ColorHex = '#187858' }
    @{ Path = 'ios/Runner/Assets.xcassets/LaunchBranding.imageset/LaunchBranding@2x.png'; Width = 400; Height = 160; FontSize = 44.0; ColorHex = '#187858' }
    @{ Path = 'ios/Runner/Assets.xcassets/LaunchBranding.imageset/LaunchBranding@3x.png'; Width = 600; Height = 240; FontSize = 66.0; ColorHex = '#187858' }
    @{ Path = 'ios/Runner/Assets.xcassets/LaunchBranding.imageset/LaunchBrandingDark.png'; Width = 200; Height = 80; FontSize = 22.0; ColorHex = '#4CC998' }
    @{ Path = 'ios/Runner/Assets.xcassets/LaunchBranding.imageset/LaunchBrandingDark@2x.png'; Width = 400; Height = 160; FontSize = 44.0; ColorHex = '#4CC998' }
    @{ Path = 'ios/Runner/Assets.xcassets/LaunchBranding.imageset/LaunchBrandingDark@3x.png'; Width = 600; Height = 240; FontSize = 66.0; ColorHex = '#4CC998' }
)

$sourceBitmap = [System.Drawing.Bitmap]::new($SourcePath)
try {
    $bounds = [ScamShieldBrandIconImaging]::MeasureAlphaBounds($sourceBitmap, [byte]5)
    Write-Host ("Source: {0} ({1}x{2}, {3})" -f $SourcePath, $sourceBitmap.Width, $sourceBitmap.Height, $sourceBitmap.PixelFormat)
    Write-Host ("Opaque bounds (alpha > 5): x={0}..{1}, y={2}..{3} ({4}x{5})" -f $bounds.Left, ($bounds.Right - 1), $bounds.Top, ($bounds.Bottom - 1), $bounds.Width, $bounds.Height)

    $resolvedSource = (Resolve-Path -LiteralPath $SourcePath).Path
    $generatedCount = 0
    $iconSpecs = if ($SplashOnly) {
        $Specs | Where-Object { $_.Path -match 'launch_logo|LaunchImage' }
    } else {
        $Specs
    }
    foreach ($spec in $iconSpecs) {
        $relPath = $spec.Path
        $targetPath = Join-Path $RepoRoot ($relPath -replace '/', '\')
        if ([string]::Equals($resolvedSource, $targetPath, [System.StringComparison]::OrdinalIgnoreCase)) {
            continue
        }
        $parentDir = Split-Path -Parent $targetPath
        if (-not (Test-Path -LiteralPath $parentDir)) {
            [void](New-Item -ItemType Directory -Path $parentDir -Force)
        }

        $tempPath = "$targetPath.tmp.png"
        if (Test-Path -LiteralPath $tempPath) {
            Remove-Item -LiteralPath $tempPath -Force
        }

        try {
            [ScamShieldBrandIconImaging]::RenderIcon(
                $sourceBitmap,
                $bounds,
                [int]$spec.Size,
                [double]$spec.FillRatio,
                [string]$spec.Mode,
                [string]$spec.BackgroundHex,
                $tempPath
            )
            Move-Item -LiteralPath $tempPath -Destination $targetPath -Force
            $generatedCount++
        } finally {
            if (Test-Path -LiteralPath $tempPath) {
                Remove-Item -LiteralPath $tempPath -Force
            }
        }
    }

    foreach ($spec in $BrandingSpecs) {
        $relPath = $spec.Path
        $targetPath = Join-Path $RepoRoot ($relPath -replace '/', '\')
        $parentDir = Split-Path -Parent $targetPath
        if (-not (Test-Path -LiteralPath $parentDir)) {
            [void](New-Item -ItemType Directory -Path $parentDir -Force)
        }

        $tempPath = "$targetPath.tmp.png"
        if (Test-Path -LiteralPath $tempPath) {
            Remove-Item -LiteralPath $tempPath -Force
        }

        try {
            [ScamShieldBrandIconImaging]::RenderSplashBranding(
                [int]$spec.Width,
                [int]$spec.Height,
                'ScamShield VN',
                [string]$spec.ColorHex,
                [float]$spec.FontSize,
                $tempPath
            )
            Move-Item -LiteralPath $tempPath -Destination $targetPath -Force
            $generatedCount++
        } finally {
            if (Test-Path -LiteralPath $tempPath) {
                Remove-Item -LiteralPath $tempPath -Force
            }
        }
    }

    Write-Host ("Generated {0} icon and splash assets." -f $generatedCount)
} finally {
    $sourceBitmap.Dispose()
}
