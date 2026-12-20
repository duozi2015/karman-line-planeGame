# res://tools/check.gd
## 语法 / 编译闸门(无头):把 res://scripts、res://tests、res://tools 下的所有 .gd 逐个 load 一遍。
## 任何一个解析或编译失败,Godot 都会往输出里打 "SCRIPT ERROR";这里在全部能实例化之后才打印 "CHECK OK"。
## 运行器 tools/run_check.sh 两头都查:输出里没有错误、而且看到了 "CHECK OK",才返回 0。
## (这道闸门以前放在 /tmp 里:系统一清空就没了;而且只覆盖主场景用到的脚本,
##  tools/ 下的冒烟脚本解析失败时它照样报 OK —— 2026-12-20 出过一次"冒烟坏了但显示通过")

extends SceneTree


func _process(_delta: float) -> bool:
	var files: Array[String] = []
	_collect("res://scripts", files)
	_collect("res://tests", files)
	_collect("res://tools", files)
	files.sort()
	var bad := 0
	for f in files:
		var res = load(f)
		if res == null or not (res as GDScript).can_instantiate():
			printerr("CHECK FAILED: 加载 / 编译失败: " + f)
			bad += 1
	print("CHECK: %d 个脚本全部加载" % files.size())
	if bad > 0:
		printerr("CHECK FAILED: %d 个脚本有问题" % bad)
		quit(1)
		return true
	print("CHECK OK")
	quit(0)
	return true


func _collect(dir_path: String, out: Array[String]) -> void:
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	d.list_dir_begin()
	var f := d.get_next()
	while f != "":
		var full := dir_path + "/" + f
		if d.current_is_dir():
			_collect(full, out)
		elif f.ends_with(".gd"):
			out.append(full)
		f = d.get_next()
	d.list_dir_end()
