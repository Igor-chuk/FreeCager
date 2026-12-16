@tool
extends RefCounted
## Portable finish library. These are small tileable embedded PBR maps,
## not screen-space noise. Reimport needs neither a script nor this add-on.
const TYPES = ["Alloy", "Hide", "Knurl", "Enamel"]
const SIZE = 128
static var _library = {}


static func noise(seed_value, x, y):
	# A stable, per-texel 32-bit integer mix. No RNG state from the game.
	var v = (seed_value + 73 * x + 971 * y) & 0x7fffffff
	v = ((v ^ (v >> 16)) * 0x45d9f3b) & 0x7fffffff
	v = ((v ^ (v >> 16)) * 0x45d9f3b) & 0x7fffffff
	return float(v & 0xffff) / 65535.0


static func value_noise(x, y, step_):
	var n = SIZE / step_
	var u = int(x / step_)
	var v = int(y / step_)
	var t = float(x % step_) / step_
	var f = float(y % step_) / step_
	var a = lerpf(noise(13, u, v), noise(13, (u + 1) % n, v), t)
	var b = lerpf(noise(13, u, (v + 1) % n), noise(13, (u + 1) % n, (v + 1) % n), t)
	return lerpf(a, b, f)


static func generate(kind):
	var h = PackedFloat32Array()
	var color = Image.create(SIZE, SIZE, false, Image.FORMAT_RGB8)
	var rough = Image.create(SIZE, SIZE, false, Image.FORMAT_RGB8)
	var normal = Image.create(SIZE, SIZE, false, Image.FORMAT_RGB8)
	for y in SIZE:
		for x in SIZE:
			var speck = noise(4731, x, y)
			var value = 0.0
			var wear = 0.0
			match kind:
				"Alloy":
					var cloud = value_noise(x, y, 16)
					var brushed = noise(71, 0, y)
					wear = maxf(0, cloud - 0.60) * 0.64
					value = 0.42 * brushed + 0.18 * speck + 0.4 * cloud
					h.append(0.52 * brushed + 0.26 * speck)
				"Hide":
					# Distance to nearest two cells gives soft pebble creases.
					var closest = INF
					var second = INF
					for j in range(-1, 2):
						for i in range(-1, 2):
							var u = x / 8 + i
							var v = y / 8 + j
							var p = Vector2(
								u + 0.2 + noise(17, u & 15, v & 15) * 0.6,
								v + 0.2 + noise(67, u & 15, v & 15) * 0.6
							)
							var d = p.distance_to(Vector2(x, y) / 8.0)
							if d < closest:
								second = closest
								closest = d
							elif d < second:
								second = d
					var pebble = smoothstep(0, 0.44, second - closest)
					value = 0.50 * pebble + 0.23 * speck + 0.27 * value_noise(x, y, 8)
					h.append(pebble + 0.32 * speck)
				"Enamel":
					var cloud = (
						value_noise(x, y, 16) * 0.43
						+ value_noise(x, y, 8) * 0.24
						+ value_noise(x, y, 4) * 0.33
					)
					var scratch = maxf(0.0, noise(32, 0, (x + 7 * y) % SIZE) - 0.965) * 7.0
					wear = maxf(0.0, cloud - .64) * .47
					value = .36 + .42 * cloud + .19 * speck - scratch * cloud
					h.append(.26 * speck + .10 * cloud + scratch * cloud)
				"Knurl":
					var stripe = minf(
						absf(sin((x + y) * PI / 16.0)), absf(sin((x - y) * PI / 16.0))
					)
					value = 0.14 * speck + 0.86 * stripe
					h.append(stripe * 1.35)
			var luma = 0.61 + 0.39 * value
			color.set_pixel(x, y, Color(luma, luma * (1.0 - wear * 0.36), luma * (1.0 - wear)))
			var r = clampf(0.57 + value * 0.38 + wear, 0.0, 1.0)
			rough.set_pixel(x, y, Color(r, r, r))
	for y in SIZE:
		for x in SIZE:
			var dx = h[y * SIZE + ((x + 1) % SIZE)] - h[y * SIZE + posmod(x - 1, SIZE)]
			var dy = h[((y + 1) % SIZE) * SIZE + x] - h[posmod(y - 1, SIZE) * SIZE + x]
			var n = Vector3(-dx, -dy, 1.0).normalized()
			normal.set_pixel(x, y, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5))
	for img in [color, rough, normal]:
		img.generate_mipmaps()
	return [color, rough, normal]


static func assign(m, d):
	if not _library.has(d.type):
		_library[d.type] = generate(d.type)
	# Materials may be edited outside Forge; never share editable textures
	# with the immutable library or the expected mesh used in consistency checks.
	var maps = _library[d.type]
	m.albedo_texture = ImageTexture.create_from_image(maps[0])
	m.roughness_texture = ImageTexture.create_from_image(maps[1])
	m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	m.normal_enabled = true
	m.normal_texture = ImageTexture.create_from_image(maps[2])
	m.normal_scale = d.grain
