# res://tools/terrain_build.gd
## T14 无头建地形 v3:逐点 set_height/set_color(2.8M calls/s 实测)。
## 3×3 region × 1024px × 6m = 18.4km 战场;高度源 = height_rgb_4096.png(R=高字节,G=低字节,0..1000m)。
## 用法:Godot --headless --path . --script res://tools/terrain_build.gd ++ --no-mcp

extends SceneTree

const DATA_DIR := "res://assets/terrain_data"
const SRC_H := "res://assets/terrain/height_rgb_4096.png"
const SRC_C := "res://assets/terrain/color_4096.png"
const REGION_PX := 1024
const SPACING := 6.0
const REGIONS_LO := -2         # region 网格 [-2..1]^2,居中覆盖 ±12288m
const REGIONS_HI := 1
const REGION_COUNT := 16
const SPAN := 24576.0          # 16 * REGION_PX * SPACING(数据域仍 ±9216,边缘留缓冲)
const SRC_SPAN := 16384.0      # 源图 4096px × 4m
const H_MAX := 1000.0

var _ran := false


func _process(_d: float) -> bool:
	if _ran:
		return true
	_ran = true
	var t0 := Time.get_ticks_usec()
	var t: Terrain3D = Terrain3D.new()
	root.add_child(t)
	var mat: Resource = load("res://assets/terrain_material.tres")
	if mat != null:
		t.set_material(mat)
	var assets: Resource = load("res://assets/terrain_assets.tres")
	if assets != null:
		t.set_assets(assets)
	var d = t.get_data()
	d.change_region_size(REGION_PX)
	t.set_vertex_spacing(SPACING)   # save/load 不持久化 spacing,运行时 rig 会再设
	for rx in range(REGIONS_LO, REGIONS_HI + 1):
		for rz in range(REGIONS_LO, REGIONS_HI + 1):
			d.add_region_blank(Vector2i(rx, rz), true)

	var sh := Image.load_from_file(ProjectSettings.globalize_path(SRC_H))
	var sc := Image.load_from_file(ProjectSettings.globalize_path(SRC_C))
	if sh == null:
		printerr("BUILD: 无法加载高度源图")
		quit(1)
		return true
	var sw := float(sh.get_width())
	var sh_h := float(sh.get_height())

	var pts := 0
	for rx in range(REGIONS_LO, REGIONS_HI + 1):
		for rz in range(REGIONS_LO, REGIONS_HI + 1):
			for i in REGION_PX:
				var wx := -SPAN / 2.0 + ((rx - REGIONS_LO) * REGION_PX + i) * SPACING
				# 源图采样列(双线性外推用 clamp)
				var fx := clampf((wx + SRC_SPAN / 2.0) / SRC_SPAN * (sw - 1.0), 0.0, sw - 1.001)
				var ix := int(fx)
				var tx := fx - float(ix)
				for j in REGION_PX:
					var wz := -SPAN / 2.0 + ((rz - REGIONS_LO) * REGION_PX + j) * SPACING
					var fz := clampf((wz + SRC_SPAN / 2.0) / SRC_SPAN * (sh_h - 1.0), 0.0, sh_h - 1.001)
					var iz := int(fz)
					var tz := fz - float(iz)
					# 双线性:R=高字节,G=低字节 → 0..1000m
					var p00 := sh.get_pixel(ix, iz)
					var p10 := sh.get_pixel(mini(ix + 1, int(sw) - 1), iz)
					var p01 := sh.get_pixel(ix, mini(iz + 1, int(sh_h) - 1))
					var p11 := sh.get_pixel(mini(ix + 1, int(sw) - 1), mini(iz + 1, int(sh_h) - 1))
					var h00 := p00.r * 255.0 * 256.0 + p00.g * 255.0
					var h10 := p10.r * 255.0 * 256.0 + p10.g * 255.0
					var h01 := p01.r * 255.0 * 256.0 + p01.g * 255.0
					var h11 := p11.r * 255.0 * 256.0 + p11.g * 255.0
					var hv := (h00 * (1 - tx) + h10 * tx) * (1 - tz) + (h01 * (1 - tx) + h11 * tx) * tz
					hv = hv / 65535.0 * H_MAX
					var wp := Vector3(wx, 0, wz)
					d.set_height(wp, hv)
					if sc != null:
						var cx := clampi(int((wx + SRC_SPAN / 2.0) / SRC_SPAN * float(sc.get_width())), 0, sc.get_width() - 1)
						var cz := clampi(int((wz + SRC_SPAN / 2.0) / SRC_SPAN * float(sc.get_height())), 0, sc.get_height() - 1)
						d.set_color(wp, sc.get_pixel(cx, cz))
					pts += 1
	var dt := (Time.get_ticks_usec() - t0) / 1_000_000.0
	print("BUILD: %d points in %.1fs" % [pts, dt])
	DirAccess.make_dir_recursive_absolute(DATA_DIR)
	d.save_directory(DATA_DIR)   # 返回 void,成败以文件落盘为准
	print("BUILD: peak≈%.0f h(0,0)=%.0f regions=%d saved -> %s" % [
			d.get_height(Vector3(-8000, 0, -8000)), d.get_height(Vector3(0, 0, 0)),
			d.get_region_count(), DATA_DIR])
	quit(0)
	return true
