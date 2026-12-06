# Linux standalone build, no SDK or network. BUILD can be outside the source tree.
BUILD ?= build
EGL ?= 0
CC ?= cc
CXX ?= c++
CPPFLAGS += -Iinclude
CXXFLAGS ?= -O2 -g -std=c++17 -Wall -Wextra -Wpedantic
CFLAGS ?= -O2 -g -std=c11 -Wall -Wextra -Wpedantic
SOURCES := src/fcrt.cpp
ifeq ($(EGL),1)
SOURCES += src/egl.cpp
CPPFLAGS += -DFCRT_EGL
LDLIBS += -ldl -pthread
endif
.PHONY: all test demo bench
all: $(BUILD)/libfcrt.so
$(BUILD):
	mkdir -p $@
$(BUILD)/.fcrt-egl-$(EGL): | $(BUILD)
	@rm -f "$(BUILD)/.fcrt-egl-0" "$(BUILD)/.fcrt-egl-1"
	@touch "$@"
$(BUILD)/libfcrt.so: $(BUILD)/.fcrt-egl-$(EGL) $(SOURCES) include/fcrt.h src/internal.hpp src/query.glsl.inc Makefile | $(BUILD)
	$(CXX) $(CPPFLAGS) $(CXXFLAGS) -fPIC -fvisibility=hidden -shared $(SOURCES) $(LDFLAGS) $(LDLIBS) -o $@
$(BUILD)/c-client: tests/c-client.c $(BUILD)/libfcrt.so
	$(CC) $(CPPFLAGS) $(CFLAGS) $< -L$(BUILD) -lfcrt -Wl,-rpath,'$$ORIGIN' $(LDFLAGS) -o $@
$(BUILD)/suite: tests/suite.cpp $(BUILD)/libfcrt.so
	$(CXX) $(CPPFLAGS) $(CXXFLAGS) $< -L$(BUILD) -lfcrt -pthread -Wl,-rpath,'$$ORIGIN' $(LDFLAGS) -o $@
$(BUILD)/render: examples/render.cpp $(BUILD)/libfcrt.so
	$(CXX) $(CPPFLAGS) $(CXXFLAGS) $< -L$(BUILD) -lfcrt -Wl,-rpath,'$$ORIGIN' $(LDFLAGS) -o $@
$(BUILD)/bench: examples/bench.cpp $(BUILD)/libfcrt.so
	$(CXX) $(CPPFLAGS) $(CXXFLAGS) $< -L$(BUILD) -lfcrt -Wl,-rpath,'$$ORIGIN' $(LDFLAGS) -o $@
test: $(BUILD)/c-client $(BUILD)/suite
	$(BUILD)/c-client
	$(BUILD)/suite $(if $(filter 1,$(EGL)),--gl,)
demo: $(BUILD)/render
bench: $(BUILD)/bench
