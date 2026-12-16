@tool
extends RefCounted


## Shape-preserving Hermite loft. Each Y/Z coordinate is a function of
## non-uniform X. Slopes cannot change sign within a monotone interval.
## Only sampling along X changes; YZ corners stay intentional hard lines.
static func slope(sec, i, j, k):
	var prev = sec[i - 1]
	var here = sec[i]
	var next = sec[i + 1]
	var h0 = here.x - prev.x
	var h1 = next.x - here.x
	var a = (here.yz[j][k] - prev.yz[j][k]) / float(h0)
	var b = (next.yz[j][k] - here.yz[j][k]) / float(h1)
	if a * b <= 0.0:
		return 0.0
	# Weighted harmonic mean. Steep neighbors cannot pull a shallow
	# segment past its endpoints; a data extremum has zero derivative.
	var wa = 2.0 * h1 + h0
	var wb = 2.0 * h0 + h1
	return (wa + wb) / (wa / a + wb / b)


static func sample(sec, i, t, fixed):
	var a = sec[i]
	var b = sec[i + 1]
	var dx = b.x - a.x
	var q = {"x": lerpf(a.x, b.x, t), "yz": []}
	for j in a.yz.size():
		var pair = []
		for k in 2:
			var start = a.yz[j][k]
			var end = b.yz[j][k]
			var m0 = end - start
			var m1 = m0
			if i > 0 and not fixed.has(i - 1):
				m0 = dx * slope(sec, i, j, k)
			if i < sec.size() - 2 and not fixed.has(i + 1):
				m1 = dx * slope(sec, i + 1, j, k)
			pair.append(
				(
					lerpf(start, end, t * t * (3.0 - 2.0 * t))
					+ t * (1.0 - t) * ((1.0 - t) * m0 - t * m1)
				)
			)
		q.yz.append(pair)
	return q


static func expand(sec, steps, fixed):
	var samples = []
	for i in sec.size() - 1:
		samples.append(sec[i])
		if not fixed.has(i):
			for n in range(1, steps):
				samples.append(sample(sec, i, n / float(steps), fixed))
	samples.append(sec[-1])
	return samples
