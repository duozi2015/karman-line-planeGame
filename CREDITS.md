# 素材来源与致谢 / Credits

## 代码移植

**earth-migration** — <https://github.com/oxomkbk/earth-migration>,MIT License,Copyright (c) 2026 玛卡巴卡。
一部《流浪地球》同名的 three.js 交互作品。本项目的太空层按它的源码移植,完整许可文本见
[`licenses/earth-migration-LICENSE`](licenses/earth-migration-LICENSE)。移植时去掉了行星发动机相关的着色项。

| 本项目 | 来源 |
| --- | --- |
| `shaders/space_earth.gdshader` | `js/beyond/earth.js` 的地球片元着色器 |
| `shaders/space_clouds.gdshader` | 同上,云壳 |
| `shaders/space_atmosphere.gdshader` | `js/fx/atmosphere.js`(Rayleigh + Mie 单次散射) |
| `scripts/world/orbit_kit.gd` | `js/fx/kit.js`(按材质合批的拼装工具) |
| `scripts/world/orbit_yard.gd` | `js/beyond/craft.js` 的 `hubKit` / `waystationKit` / `trussBayKit`;`earth.js` 的同步轨道环、卫星群、太空电梯、观测环 |
| `scripts/core/orbit_structures.gd` | 同一套比例与布局:L0 单位 = 地球半径 / 100(≈ 63.71km),同步轨道环半径 660 单位,电梯顶 790 单位 |

## 模型

`assets/models/iss.obj`、`assets/models/hubble.obj` — **NASA 3D Resources**
(<https://github.com/nasa/NASA-3D-Resources>):International Space Station (B)、Hubble Space Telescope (A)。
Public domain;NASA 并不为本项目背书。

处理链:earth-migration 内置的 Draco 压缩 glb → 用 three.js r160 的 Draco 解码器离线解码成 OBJ →
按"最长边 = 1 单位"归一化、把各自的多种材质压成一种(参考的 `flattenModel`)。解码器只在本机离线使用,不随工程分发。
游戏里的尺寸沿用参考的夸张比例(ISS 5.5 单位 ≈ 350km、哈勃 2.4 单位 ≈ 153km),**不是真实大小**。

## 贴图(`assets/textures/`)

| 文件 | 来源 | 许可 |
| --- | --- | --- |
| `earth_day_4k.jpg`、`earth_clouds_4k.jpg` | Solar System Scope(<https://www.solarsystemscope.com/textures/>),经 earth-migration 内置 | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) |
| `earth_night_4k.jpg`、`earth_surf_4k.jpg` | three.js 仓库的示例贴图 `earth_night_4096.jpg`、`earth_bump_roughness_clouds_4096.jpg`(NASA Black Marble / Blue Marble 衍生),经 earth-migration 内置 | MIT(全文见 [`licenses/three.js-LICENSE`](licenses/three.js-LICENSE)) |
| `milkyway_4k.jpg` | NASA/Goddard Space Flight Center Scientific Visualization Studio,*Deep Star Maps 2020*(`milkyway_2020_4k.exr` 转成 JPG) | Public domain |

## 引擎与插件

- **Godot Engine** — MIT(<https://godotengine.org>)
- **Terrain3D** — MIT(<https://github.com/Terrain3DEngine/Terrain3D>)
