# T17 性能预算笔记(M0)

预算(60 FPS = 16.7ms):输入 1ms · 物理 3ms · AI 2ms · 逻辑 4ms · 渲染 5ms · 余量 1.7ms

已知成本点:
- Terrain3D 18.4km(9 region,6m 间距):渲染由插件分块,碰撞静态体已启用
- 树木 1300 + 石头 600 MultiMesh:各 1 draw call
- 粒子上限:爆炸 GPUParticles one-shot 36-60 发/次,导弹尾烟 70 持续/发,曳光 ImmediateMesh 短命释放
- HUD 文本 diff ≤10Hz,绘制层每帧 queue_redraw(准星/目标框,代价低)

已知待办(需窗口化 profile):
- [ ] 中档 Mac 实测帧时(用户配合),记录到本文件
- [ ] 若超预算:先降 shadow 2048→1024,再降树密度 1300→800,再关 fog_height_density
- 对象池:导弹视觉/曳光当前 queue_free,若 GC 尖峰再做池化(数量小,预期不需要)
