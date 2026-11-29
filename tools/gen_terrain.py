#!/usr/bin/env python3
"""T14 高度图生成器:16.4km 峡谷战场(4096² px × 4m)。
地貌 = 山脊噪声群峰(边缘更高) + 主峡谷走廊(可躲弹) + 支谷 + 出生坪 + 溪床。
输出:assets/terrain/height_4096.png(16-bit,0-65535 对应 0-1000m)+ color_4096.png(着色:草谷/岩石/雪峰)。
与 GDScript 侧共享的走廊公式:canyon_x(z) = 600*sin(z*0.0009) + 380*sin(z*0.00031+1.7)。
"""
import numpy as np
from PIL import Image
import os

SIZE = 4096          # px
MPP = 4.0            # meters per pixel -> 16384 m
SPAN = SIZE * MPP
H_MAX = 1000.0       # 16-bit 编码满量程对应高度

rng = np.random.default_rng(20261128)


def fbm(nx, nz, octaves=5, freq=1.0, seed=0):
    """值噪声 fbm,输入归一化坐标 [-0.5,0.5] 语义"""
    from numpy.random import default_rng
    r = default_rng(seed)
    acc = np.zeros_like(nx)
    amp, f = 1.0, freq
    for o in range(octaves):
        # 网格值噪声(双线性插值)
        gs = max(8, int(f * 24))
        grid = r.random((gs, gs))
        xs = (nx * 0.5 + 0.5) * (gs - 1)
        zs = (nz * 0.5 + 0.5) * (gs - 1)
        x0 = np.clip(xs.astype(int), 0, gs - 2)
        z0 = np.clip(zs.astype(int), 0, gs - 2)
        fx, fz = xs - x0, zs - z0
        fx, fz = fx * fx * (3 - 2 * fx), fz * fz * (3 - 2 * fz)
        v = (grid[z0, x0] * (1 - fx) + grid[z0, x0 + 1] * fx) * (1 - fz) \
            + (grid[z0 + 1, x0] * (1 - fx) + grid[z0 + 1, x0 + 1] * fx) * fz
        acc += v * amp
        amp *= 0.5
        f *= 2.03
    return acc / acc.max()


def canyon_x(z_m):
    """主峡谷中心线(米):三重蜿蜒,避免直线感"""
    return (600.0 * np.sin(z_m * 0.0009)
            + 380.0 * np.sin(z_m * 0.00031 + 1.7)
            + 260.0 * np.sin(z_m * 0.0021 + 0.6))


def branch_x(z_m):
    """支谷中心线:错开方位与相位,平行感破除"""
    return -1400.0 + 420.0 * np.sin(z_m * 0.00063 + 2.9) + 180.0 * np.sin(z_m * 0.0017 + 1.1)


def build():
    px = np.arange(SIZE)
    x_m = (px - SIZE / 2) * MPP            # 世界坐标 X(-8192..8192)
    z_m = (px - SIZE / 2) * MPP            # 世界坐标 Z
    xm, zm = np.meshgrid(x_m, z_m)         # 行=z, 列=x

    # --- 群峰:脊状噪声(边缘与远端更高,中间盆地留出空战空域) ---
    nx, nz = xm / SPAN, zm / SPAN
    ridge = 1.0 - np.abs(fbm(nx, nz, 5, 1.0, 11) * 2 - 1)
    ridge = ridge ** 1.6
    dist_c = np.sqrt(xm ** 2 + zm ** 2) / (SPAN * 0.5)
    amp = 220 + 420 * np.clip(dist_c * 1.35, 0, 1)      # 盆地 220m 峰值,边缘 640m
    base = 120.0 + ridge * amp + fbm(nx, nz, 4, 2.3, 23) * 90.0

    # --- 主峡谷走廊:挖到 ~70m 河床,两岸留陡壁 ---
    cx = canyon_x(zm)
    d = np.abs(xm - cx)
    w = 230.0        # 半宽
    # U 形剖面:谷底平坦段短、两坡 cos 曲线
    t = np.clip(d / w, 0, 1)
    carve = np.cos(t * np.pi / 2) ** 1.4
    floor = 70.0 + 26.0 * np.sin(zm * 0.0013 + 2.0)   # 河床起伏
    h = base * (1 - carve) + floor * carve
    # 支谷:独立蜿蜒、谷底更高更窄
    cx2 = branch_x(zm)
    d2 = np.abs(xm - cx2)
    t2 = np.clip(d2 / 150.0, 0, 1)
    carve2 = np.cos(t2 * np.pi / 2) ** 1.5
    floor2 = 150.0 + 20.0 * np.sin(zm * 0.0019 + 1.2)
    h = h * (1 - carve2) + floor2 * carve2

    # --- 溪床:主峡谷正中再挖 6m 深细槽(水面 ribbon 会盖在上面) ---
    stream = np.clip(1.0 - (d / 18.0) ** 2, 0, 1)
    h = h - stream * 6.0

    # --- 出生坪:原点附近压平到 180m(玩家 2000m 高空出生俯冲) ---
    pad = np.clip(1.0 - np.sqrt(xm ** 2 + zm ** 2) / 450.0, 0, 1) ** 1.5
    h = h * (1 - pad) + 180.0 * pad

    h = np.clip(h, 0, 950.0)

    # --- 16-bit 高度图 ---
    hi = np.clip(h / H_MAX * 65535.0, 0, 65535).astype(np.uint16)
    os.makedirs("assets/terrain", exist_ok=True)
    Image.fromarray(hi).save("assets/terrain/height_4096.png")

    # --- 着色图(T3D color map = 反照率 tint):谷绿 / 岩灰 / 雪白 ---
    sx = np.zeros_like(h)
    sx[:, 1:] = np.abs(np.diff(h, axis=1))
    sz = np.zeros_like(h)
    sz[1:, :] = np.abs(np.diff(h, axis=0))
    slope = sx + sz
    slope = slope / (slope.max() + 1e-9)
    grass = np.clip(1.0 - (h - 70.0) / 260.0, 0, 1) * (1 - slope)
    snow = np.clip((h - 620.0) / 180.0, 0, 1)
    rock = np.clip(1.0 - grass - snow, 0, 1)
    r = np.clip(grass * 0.30 + rock * 0.42 + snow * 0.95, 0, 1)
    g = np.clip(grass * 0.52 + rock * 0.40 + snow * 0.97, 0, 1)
    b = np.clip(grass * 0.24 + rock * 0.36 + snow * 1.00, 0, 1)
    ci = (np.stack([r, g, b], axis=-1) * 255).astype(np.uint8)
    Image.fromarray(ci, mode="RGB").save("assets/terrain/color_4096.png")

    print("height range: %.0f .. %.0f m" % (h.min(), h.max()))
    print("canyon floor at z=0:", "%.0f m" % h[SIZE // 2, int((canyon_x(0.0) + SPAN / 2) / MPP)])
    print("spawn pad:", "%.0f m" % h[SIZE // 2, SIZE // 2])
    print("wrote assets/terrain/height_4096.png + color_4096.png")


if __name__ == "__main__":
    build()
