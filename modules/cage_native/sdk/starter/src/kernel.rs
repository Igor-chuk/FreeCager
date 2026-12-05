// Rust 2021: an ordinary native library, linked into the same GDExtension ABI.
#[no_mangle]
pub extern "C" fn cage_evaluate(a: i64, b: i64) -> i64 { a.wrapping_add(b) }
