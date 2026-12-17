/**************************************************************************/
/*  render_clip_plane.h                                                   */
/**************************************************************************/
/*                         This file is part of:                          */
/*                             GODOT ENGINE                               */
/*                        https://godotengine.org                         */
/**************************************************************************/
/* Copyright (c) 2014-present Godot Engine contributors (see AUTHORS.md). */
/* Copyright (c) 2007-2014 Juan Linietsky, Ariel Manzur.                  */
/*                                                                        */
/* Permission is hereby granted, free of charge, to any person obtaining  */
/* a copy of this software and associated documentation files (the        */
/* "Software"), to deal in the Software without restriction, including    */
/* without limitation the rights to use, copy, modify, merge, publish,    */
/* distribute, sublicense, and/or sell copies of the Software, and to     */
/* permit persons to whom the Software is furnished to do so, subject to  */
/* the following conditions:                                              */
/*                                                                        */
/* The above copyright notice and this permission notice shall be         */
/* included in all copies or substantial portions of the Software.        */
/*                                                                        */
/* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,        */
/* EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF     */
/* MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. */
/* IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY   */
/* CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,   */
/* TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE      */
/* SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.                 */
/**************************************************************************/

#pragma once

#include "core/math/plane.h"

#include <limits>

// The desktop shader receives a float plane even in a double-precision build.
// A camera and a RenderingServer caller must agree on exactly what can be set.
inline bool normalize_render_clip_plane(const Plane &p_plane, Plane &r_normalized) {
	if (!p_plane.is_finite()) {
		return false;
	}
	const Vector3 &n = p_plane.normal;
	const double magnitude = MAX(MAX(Math::abs(double(n.x)), Math::abs(double(n.y))), Math::abs(double(n.z)));
	if (magnitude == 0.0) {
		r_normalized = Plane();
		return true;
	}

	// Divide before measuring length to avoid a squared-length underflow or
	// overflow. At least one of the scaled components is exactly +/-1.
	const double x = double(n.x) / magnitude;
	const double y = double(n.y) / magnitude;
	const double z = double(n.z) / magnitude;
	const double len = Math::sqrt(x * x + y * y + z * z);
	const double d = (double(p_plane.d) / magnitude) / len;
	if (!Math::is_finite(d) || Math::abs(d) > double(std::numeric_limits<float>::max()) ||
			(d != 0.0 && float(d) == 0.0f)) {
		return false;
	}

	r_normalized = Plane(Vector3(real_t(x / len), real_t(y / len), real_t(z / len)), real_t(d));
	return true;
}
