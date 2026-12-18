#include "cage_graphics_settings.h"

#include "core/templates/hash_map.h"
#include "scene/resources/mesh.h"
#include "scene/resources/multimesh.h"
#include "servers/rendering/rendering_server.h"

// One-shot split of static 3D placements in resource-local XZ coordinates.
// No camera or shadow frustum participates. Each pass independently culls the
// resulting bounds. Keep the original resource and mapping for undo or export.
Dictionary CageGraphicsSettings::partition_static_multimesh(const Ref<MultiMesh> &p_source, double p_cell_size, double p_displacement, int p_max_cells) const {
	auto reject = [](const char *p_reason) {
		Dictionary failure;
		failure["reason"] = p_reason;
		failure["cells"] = Array();
		return failure;
	};
	if (p_source.is_null() || p_source->get_mesh().is_null() || p_source->get_transform_format() != MultiMesh::TRANSFORM_3D) {
		return reject("source");
	}
	if (!Math::is_finite(p_cell_size) || p_cell_size <= 0.0 || !Math::is_finite(p_displacement) || p_displacement < 0.0 ||
			p_max_cells < 1 || p_max_cells > 4096) {
		return reject("parameters");
	}
	const int count = p_source->get_instance_count();
	if (count <= 0 || count > 1048576) {
		return reject("instance_budget");
	}
	const int visible = p_source->get_visible_instance_count();
	if ((visible >= 0 && visible != count) || p_source->get_custom_aabb() != AABB()) {
		return reject("prefix_or_custom_bounds");
	}
	const int stride = 12 + (p_source->is_using_colors() ? 4 : 0) + (p_source->is_using_custom_data() ? 4 : 0);
	const Vector<float> source = RenderingServer::get_singleton()->multimesh_get_buffer(p_source->get_rid());
	if (source.size() != count * stride) {
		return reject("buffer_unavailable");
	}
	struct Cell {
		Vector<int32_t> indices;
		AABB bounds;
	};
	HashMap<Vector2i, Cell> cells;
	const AABB mesh_bounds = p_source->get_mesh()->get_aabb().grow(p_displacement);
	for (int i = 0; i < count; i++) {
		// 3x4 row-major resource buffer, followed by color and custom data.
		const float *row = source.ptr() + i * stride;
		const Transform3D tx(Basis(row[0], row[1], row[2], row[4], row[5], row[6], row[8], row[9], row[10]), Vector3(row[3], row[7], row[11]));
		const double x = Math::floor(tx.origin.x / p_cell_size);
		const double z = Math::floor(tx.origin.z / p_cell_size);
		const AABB box = tx.xform(mesh_bounds);
		if (!tx.is_finite() || !box.is_finite() || Math::abs(x) > INT32_MAX || Math::abs(z) > INT32_MAX) {
			return reject("invalid_placement");
		}
		Cell &cell = cells[Vector2i(int32_t(x), int32_t(z))];
		if (int(cells.size()) > p_max_cells) {
			return reject("cell_budget");
		}
		cell.bounds = cell.indices.is_empty() ? box : cell.bounds.merge(box);
		cell.indices.push_back(i);
	}
	Array groups;
	for (const KeyValue<Vector2i, Cell> &item : cells) {
		const Cell &cell = item.value;
		const int size = cell.indices.size();
		Vector<float> buffer;
		buffer.resize(size * stride);
		float *dst = buffer.ptrw();
		for (int j = 0; j < size; j++) {
			memcpy(dst + j * stride, source.ptr() + cell.indices[j] * stride, stride * sizeof(float));
		}
		Ref<MultiMesh> batch;
		batch.instantiate();
		batch->set_transform_format(MultiMesh::TRANSFORM_3D);
		batch->set_use_colors(p_source->is_using_colors());
		batch->set_use_custom_data(p_source->is_using_custom_data());
		batch->set_mesh(p_source->get_mesh());
		batch->set_instance_count(size);
		RenderingServer::get_singleton()->multimesh_set_buffer(batch->get_rid(), buffer);
		batch->set_custom_aabb(cell.bounds);
		Dictionary group;
		group["coord"] = item.key;
		group["source_indices"] = cell.indices;
		group["multimesh"] = batch;
		groups.push_back(group);
	}
	Dictionary result;
	result["reason"] = "";
	result["cells"] = groups;
	return result;
}
