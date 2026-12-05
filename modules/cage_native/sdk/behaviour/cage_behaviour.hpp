// MIT. A borrowed view of the attached game node, valid only during the callback.
#pragma once
#include <cstddef>
#include <cstdint>
struct CageNode {
	void *object;
	double (*read_number)(void *, const char *, double);
	bool (*write_number)(void *, const char *, double);
	bool (*read_bool)(void *, const char *, bool);
	bool (*write_bool)(void *, const char *, bool);
	int64_t (*read_text)(void *, const char *, char *, int64_t);
	bool (*write_text)(void *, const char *, const char *);
	bool (*move_axis)(void *, uint32_t, double);
	bool (*call_zero)(void *, const char *);
	double number(const char *key, double fallback = 0.0) const { return read_number(object,key,fallback); }
	bool flag(const char *key, bool fallback = false) const { return read_bool(object,key,fallback); }
	bool set_number(const char *key, double value) const { return write_number(object,key,value); }
	bool move_x(double delta) const { return move_axis(object,0,delta); }
	bool move_y(double delta) const { return move_axis(object,1,delta); }
	bool move_z(double delta) const { return move_axis(object,2,delta); }
};
enum CagePhase : int32_t { CAGE_READY=0, CAGE_PROCESS=1, CAGE_PHYSICS=2, CAGE_EXIT=3 };
extern "C" void cage_node_tick(const CageNode *node, int32_t phase, double delta);
