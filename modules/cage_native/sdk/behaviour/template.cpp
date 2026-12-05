// CAGE native node behaviour (C++17). This is your source; edit it in the Script workspace.
// Inspector declarations are read on the next successful explicit Build and register.
// @export_category C++ / Movement
// @export speed: float = 2.0 | range(-20, 20, 0.1)
// @export moving: bool = true
// @export caption: String = "C++ lift"
#include "cage_behaviour.hpp"

extern "C" void cage_node_tick(const CageNode *node, int32_t phase, double delta) {
	// Ready, frame, fixed physics and tree-exit callbacks refer to this scene instance.
	if (phase == CAGE_PHYSICS && node->flag("moving")) {
		node->move_x(node->number("speed") * delta);
	}
}
