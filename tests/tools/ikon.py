"""GuildCircle ikonu: renkli guild halkası + ortada altın sohbet balonu.

Çıktılar:
  GuildCircle/Media/icon.tga   64x64, oyun içi (addon listesi, minimap)
  tests/dist/GuildCircle-logo.png   512x512, CurseForge proje görseli
  tests/dist/icon-preview.png       64'lük ikonun 4 kat büyütülmüş hali (bakmak için)

Kütüphane yok: numpy ile 4x4 örneklemeli çizim, PNG zlib ile, TGA ham yazılır.
"""
import os
import struct
import sys
import zlib

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))  # depo kökü (ya da AddOns)
ADDON = os.path.join(ROOT, "GuildCircle")
DIST = os.path.join(HERE, "..", "dist")


def hexc(h):
    return np.array([int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)])


BG = hexc("15130f")
BG_EDGE = hexc("3d3529")
GOLD = hexc("d9a13d")
DOT = hexc("15130f")
# Halka parçaları: guild sohbeti yeşili, açık mavi, turuncu, pembe (addondaki varsayılan sıra)
ARCS = [hexc("4cdc4c"), hexc("8cd9ff"), hexc("ffb366"), hexc("f08cd9")]


def render(size, ss=4, border=True):
    n = size * ss
    c = (np.arange(n) + 0.5) / n * 2 - 1  # -1..1
    x, y = np.meshgrid(c, -c)  # y yukarı
    img = np.zeros((n, n, 3))
    alpha = np.ones((n, n))
    img[:] = BG

    if border:
        edge = np.maximum(np.abs(x), np.abs(y)) > 1 - 0.035
        img[edge] = BG_EDGE

    # Halka: 4 parça, aralarında boşluk
    r = np.hypot(x, y)
    ang = (np.degrees(np.arctan2(y, x)) + 360) % 360
    ring = (r > 0.56) & (r < 0.76)
    gap = 34  # derece (yuvarlak uçlar dahil görünür boşluk kalsın)
    for i, col in enumerate(ARCS):
        a0 = 45 + i * 90 + gap / 2
        a1 = 45 + (i + 1) * 90 - gap / 2
        seg = ring & (((ang - a0) % 360) < (a1 - a0))
        img[seg] = col
    # Parça uçlarını yuvarla: her uca küçük daire
    for i, col in enumerate(ARCS):
        for a in (45 + i * 90 + gap / 2, 45 + (i + 1) * 90 - gap / 2):
            cx, cy = 0.66 * np.cos(np.radians(a)), 0.66 * np.sin(np.radians(a))
            img[np.hypot(x - cx, y - cy) < 0.10] = col

    # Sohbet balonu (altın): elips + sol altta kuyruk
    bx, by, rx, ry = 0.0, 0.05, 0.33, 0.25
    bubble = ((x - bx) / rx) ** 2 + ((y - by) / ry) ** 2 < 1
    # kuyruk üçgeni: (-0.20,-0.10) (-0.04,-0.16) (-0.26,-0.34)
    def tri(p0, p1, p2):
        def side(a, b):
            return (x - b[0]) * (a[1] - b[1]) - (a[0] - b[0]) * (y - b[1])
        d1, d2, d3 = side(p0, p1), side(p1, p2), side(p2, p0)
        neg = (d1 < 0) | (d2 < 0) | (d3 < 0)
        pos = (d1 > 0) | (d2 > 0) | (d3 > 0)
        return ~(neg & pos)
    tail = tri((-0.22, -0.08), (-0.02, -0.17), (-0.30, -0.36))
    img[bubble | tail] = GOLD
    # balonun içinde üç nokta
    for dx in (-0.15, 0.0, 0.15):
        img[np.hypot(x - dx, y - by) < 0.055] = DOT

    # 4x4 örneklerin ortalaması
    img = img.reshape(size, ss, size, ss, 3).mean(axis=(1, 3))
    alpha = alpha.reshape(size, ss, size, ss).mean(axis=(1, 3))
    rgba = np.dstack([img, alpha])
    return (np.clip(rgba, 0, 1) * 255 + 0.5).astype(np.uint8)


def write_png(path, rgba):
    h, w, _ = rgba.shape
    raw = b"".join(b"\x00" + rgba[row].tobytes() for row in range(h))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def write_tga(path, rgba):
    # 32 bit, sıkıştırmasız, üstten başlayan satırlar (descriptor 0x28: 8 bit alfa + üst-sol köken)
    h, w, _ = rgba.shape
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 0x28)
    bgra = rgba[:, :, [2, 1, 0, 3]]
    with open(path, "wb") as f:
        f.write(header + bgra.tobytes())


def main():
    os.makedirs(os.path.join(ADDON, "Media"), exist_ok=True)
    os.makedirs(DIST, exist_ok=True)
    icon = render(64, ss=8)
    write_tga(os.path.join(ADDON, "Media", "icon.tga"), icon)
    write_png(os.path.join(DIST, "icon-preview.png"), np.repeat(np.repeat(icon, 4, axis=0), 4, axis=1))
    write_png(os.path.join(DIST, "GuildCircle-logo.png"), render(512, ss=4))
    print("ok")


if __name__ == "__main__":
    sys.exit(main())
