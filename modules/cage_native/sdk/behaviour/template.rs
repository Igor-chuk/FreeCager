// CAGE native node behaviour (Rust 2021). This is your source; edit it in the Script workspace.
// Inspector declarations are read on the next successful explicit Build and register.
// @export_category Rust / Movement
// @export speed: float = 2.0 | range(-20, 20, 0.1)
// @export moving: bool = true
// @export caption: String = "Rust lift"
#[allow(dead_code)]
mod cage { include!(env!("CAGE_NATIVE_BEHAVIOUR_SDK")); }
use cage::CageNode;

#[no_mangle]
pub extern "C" fn cage_node_tick(node: &CageNode, phase: i32, delta: f64) {
    // Ready, frame, fixed physics and tree-exit callbacks refer to this scene instance.
    if phase == cage::PHYSICS && node.flag(c"moving", false) {
        node.move_axis(0, node.number(c"speed", 0.0) * delta);
    }
}
