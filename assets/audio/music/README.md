# 配乐曲目

游戏按文件名找下面四首(放不放进仓库由你自己决定;这里是公开仓库,商用音乐默认被 `.gitignore` 排除)。
放好之后在编辑器里让它导入一次,或跑 `bash tools/run_music_smoke.sh` 验证。

| 文件 | 曲子 | 什么时候播 |
| --- | --- | --- |
| `menu_positive_outlook.mp3` | David Hoffner – Positive Outlook | 主菜单;大气层内没在交战时也继续放它 |
| `orbit_into_the_sun.mp3` | Liquid Cinema – Into The Sun | 过卡门线(100km)之后,到 400km 之间 |
| `deep_the_awakened.mp3` | Paradox Interactive – The Awakened | 400km 以上(深空) |
| `combat_liberators.mp3` | Epic Score – Liberators (No Vocals) | 交战中(波次里有敌机活着时),优先级最高 |

四首都循环播放。文件缺失时游戏不出声、也不报错。
