# tools/crop_logo.ps1 — Zero-Dependency Alpha BBox Crop + Dark-BG White/Accent Converter
param(
    [Parameter(Mandatory=$true)][string]$InputPng,
    [string]$OutOrig = "assets\brand_logo_orig.png",
    [string]$OutWhite = "assets\brand_logo_white.png",
    [int]$Pad = 16
)
$ErrorActionPreference = "Stop"
$code = @"
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public class LogoCropUtil {
    public static void Run(string srcPath, string outOrig, string outWhite, int pad) {
        using (var src = new Bitmap(srcPath)) {
            int w = src.Width, h = src.Height;
            var data = src.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            byte[] buf = new byte[Math.Abs(data.Stride) * h];
            Marshal.Copy(data.Scan0, buf, 0, buf.Length);
            int stride = data.Stride;
            src.UnlockBits(data);
            int minX = w, minY = h, maxX = -1, maxY = -1;
            for (int y = 0; y < h; y++) {
                int row = y * stride;
                for (int x = 0; x < w; x++) {
                    if (buf[row + x * 4 + 3] > 8) {
                        if (x < minX) minX = x; if (y < minY) minY = y;
                        if (x > maxX) maxX = x; if (y > maxY) maxY = y;
                    }
                }
            }
            if (maxX < minX || maxY < minY) throw new Exception("No opaque pixels");
            int cw = (maxX - minX + 1) + pad * 2;
            int ch = (maxY - minY + 1) + pad * 2;
            using (var oBmp = new Bitmap(cw, ch, PixelFormat.Format32bppArgb))
            using (var wBmp = new Bitmap(cw, ch, PixelFormat.Format32bppArgb)) {
                var od = oBmp.LockBits(new Rectangle(0, 0, cw, ch), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
                var wd = wBmp.LockBits(new Rectangle(0, 0, cw, ch), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
                byte[] ob = new byte[Math.Abs(od.Stride) * ch];
                byte[] wb = new byte[Math.Abs(wd.Stride) * ch];
                for (int y = minY; y <= maxY; y++) {
                    int srow = y * stride, drow = (y - minY + pad) * od.Stride;
                    for (int x = minX; x <= maxX; x++) {
                        int si = srow + x * 4, di = drow + (x - minX + pad) * 4;
                        byte b = buf[si], g = buf[si+1], r = buf[si+2], a = buf[si+3];
                        ob[di]=b; ob[di+1]=g; ob[di+2]=r; ob[di+3]=a;
                        if (a > 0) {
                            bool isAccent = (Math.Max(r, Math.Max(g, b)) - Math.Min(r, Math.Min(g, b))) > 45;
                            if (isAccent) { wb[di]=b; wb[di+1]=g; wb[di+2]=r; wb[di+3]=a; }
                            else { wb[di]=255; wb[di+1]=255; wb[di+2]=255; wb[di+3]=a; }
                        }
                    }
                }
                Marshal.Copy(ob, 0, od.Scan0, ob.Length);
                Marshal.Copy(wb, 0, wd.Scan0, wb.Length);
                oBmp.UnlockBits(od); wBmp.UnlockBits(wd);
                oBmp.Save(outOrig, ImageFormat.Png);
                wBmp.Save(outWhite, ImageFormat.Png);
            }
        }
    }
}
"@
Add-Type -TypeDefinition $code -ReferencedAssemblies System.Drawing
[LogoCropUtil]::Run((Resolve-Path $InputPng).Path, $OutOrig, $OutWhite, $Pad)
Write-Host "[crop_logo] OK -> $OutOrig , $OutWhite"
