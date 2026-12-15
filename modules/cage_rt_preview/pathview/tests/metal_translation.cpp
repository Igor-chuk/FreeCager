// Offline cross-compiler check, NOT a substitute for dispatch on Apple hardware.
#include "spirv_msl.hpp"

#include <fstream>
#include <iostream>

int main(int argc, char **argv) {
	if (argc != 4 || !(std::string(argv[2]) == "tier1" || std::string(argv[2]) == "tier2")) {
		std::cerr << "usage: metal_translation stage.spv tier1|tier2 output.metal\n";
		return 2;
	}
	std::ifstream in(argv[1], std::ios::binary | std::ios::ate);
	const auto size = in.tellg();
	if (!in || size <= 0 || static_cast<size_t>(size) % sizeof(uint32_t)) {
		return 3;
	}
	std::vector<uint32_t> words(static_cast<size_t>(size) / sizeof(uint32_t));
	in.seekg(0);
	if (!in.read(reinterpret_cast<char *>(words.data()), size)) {
		return 4;
	}
	spirv_cross::CompilerMSL c(std::move(words));
	auto options = c.get_msl_options();
	using MSL = spirv_cross::CompilerMSL::Options;
	options.platform = MSL::macOS;
	options.set_msl_version(2, 3);
	options.argument_buffers = std::string(argv[2]) == "tier2";
	options.argument_buffers_tier = options.argument_buffers ? MSL::ArgumentBuffersTier::Tier2 : MSL::ArgumentBuffersTier::Tier1;
	options.force_active_argument_buffer_resources = true;
	options.texture_buffer_native = true;
	options.use_framebuffer_fetch_subpasses = false;
	options.pad_fragment_output_components = true;
	// Use default binding layout for this independent test. Engine remapping and
	// physical-device pipeline initialization must be checked on the actual driver.
	c.set_msl_options(options);
	std::ofstream out(argv[3]);
	out << c.compile();
	return out.good() ? 0 : 5;
}
