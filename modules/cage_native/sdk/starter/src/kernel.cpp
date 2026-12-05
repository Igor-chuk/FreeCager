#include <cstdint>
// Replace this kernel or edit bridge.cpp to expose arbitrary classes, types and methods.
extern "C" int64_t cage_evaluate(int64_t a, int64_t b) {
	return static_cast<int64_t>(static_cast<uint64_t>(a) * static_cast<uint64_t>(b));
}
