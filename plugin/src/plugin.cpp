// REFramework plugin: exposes the adaptive music engine to Lua as the global table `BTLAudio`.
//
// ABI notes (important, the plugin links its own copy of REFramework's Lua 5.4 sources):
//  * Only plain C functions are registered (no userdata, no metatables, no __gc).
//  * At runtime the bound functions only read arguments and push numbers/booleans:
//    they never allocate Lua objects and never raise Lua errors, so control never
//    unwinds across the two Lua copies.
//  * Section indices are 1-based on the Lua side.
#include <cstdio>
#include <string>

#include "reframework/API.h"

extern "C" {
#include "lua.h"
}

#include "music_engine.hpp"

#ifdef _WIN32
#define BTL_EXPORT extern "C" __declspec(dllexport)
#else
#define BTL_EXPORT extern "C" __attribute__((visibility("default")))
#endif

#ifndef BTL_VERSION
#define BTL_VERSION 110
#endif

namespace {

const REFrameworkPluginFunctions* g_fn = nullptr;
btl::MusicEngine* g_engine = nullptr; // intentionally leaked at process exit (no audio teardown during unload)

btl::MusicEngine& engine() {
    if (g_engine == nullptr) g_engine = new btl::MusicEngine(true);
    return *g_engine;
}

double num(lua_State* L, int i, double def) {
    int ok = 0;
    const lua_Number v = lua_tonumberx(L, i, &ok);
    return ok ? (double)v : def;
}

int integer(lua_State* L, int i, int def) {
    return (int)num(L, i, (double)def);
}

bool boolean(lua_State* L, int i, bool def) {
    const int t = lua_type(L, i);
    if (t == LUA_TNONE || t == LUA_TNIL) return def;
    return lua_toboolean(L, i) != 0;
}

const char* str(lua_State* L, int i) {
    if (lua_type(L, i) != LUA_TSTRING) return nullptr; // never convert numbers (that would allocate)
    size_t n = 0;
    return lua_tolstring(L, i, &n);
}

// ---------------------------------------------------------------------------

int l_version(lua_State* L) {
    lua_pushinteger(L, BTL_VERSION);
    return 1;
}

int l_exists(lua_State* L) {
    const char* p = str(L, 1);
    lua_pushboolean(L, p != nullptr && btl::MusicEngine::file_exists(p));
    return 1;
}

int l_open(lua_State* L) {
    const char* p = str(L, 1);
    const bool ok = p != nullptr && engine().open(p);
    if (g_fn != nullptr) {
        if (ok) {
            g_fn->log_info("[BuryTheLight] opened '%s' (%u Hz)", p, engine().sample_rate());
        } else {
            g_fn->log_error("[BuryTheLight] failed to open '%s' (status %d)", p ? p : "<nil>", (int)engine().status());
        }
    }
    lua_pushboolean(L, ok);
    return 1;
}

int l_unload(lua_State*) {
    engine().unload();
    return 0;
}

int l_status(lua_State* L) {
    lua_pushinteger(L, (lua_Integer)engine().status());
    return 1;
}

int l_length(lua_State* L) {
    lua_pushnumber(L, engine().length_seconds());
    return 1;
}

int l_decoded(lua_State* L) {
    lua_pushnumber(L, engine().decoded_seconds());
    return 1;
}

int l_sample_rate(lua_State* L) {
    lua_pushinteger(L, engine().sample_rate());
    return 1;
}

int l_clear_sections(lua_State*) {
    engine().clear_sections();
    return 0;
}

// add_section(start, end, loop_start = start, loop = true, hold = false) -> index (1-based)
// hold: the section always plays to its end before the music moves on.
int l_add_section(lua_State* L) {
    btl::Section s;
    s.start = num(L, 1, 0.0);
    s.end = num(L, 2, s.start);
    s.loop_start = num(L, 3, s.start);
    s.loop = boolean(L, 4, true);
    s.hold = boolean(L, 5, false);
    lua_pushinteger(L, engine().add_section(s) + 1);
    return 1;
}

// set_grid(bpm, beats_per_bar, origin_seconds, quant_bars)
int l_set_grid(lua_State* L) {
    btl::Grid g;
    g.bpm = num(L, 1, 150.0);
    g.beats_per_bar = integer(L, 2, 4);
    g.origin = num(L, 3, 0.0);
    g.quant_bars = num(L, 4, 2.0);
    engine().set_grid(g);
    return 0;
}

// set_transitions(loop_pre, loop_post, jump_pre, jump_post, max_wait, end_fade, skip, finale_wait)
int l_set_transitions(lua_State* L) {
    btl::TransitionParams t;
    t.loop_pre = num(L, 1, t.loop_pre);
    t.loop_post = num(L, 2, t.loop_post);
    t.jump_pre = num(L, 3, t.jump_pre);
    t.jump_post = num(L, 4, t.jump_post);
    t.max_wait = num(L, 5, t.max_wait);
    t.end_fade = num(L, 6, t.end_fade);
    t.skip = boolean(L, 7, t.skip);
    t.finale_wait = num(L, 8, t.finale_wait);
    engine().set_transitions(t);
    return 0;
}

// play(section, fade_in = 1.0, at_seconds = section start)
int l_play(lua_State* L) {
    engine().play(integer(L, 1, 1) - 1, num(L, 2, 1.0), num(L, 3, -1.0));
    return 0;
}

// set_target(section, urgent = false): urgent moves on at the next grid boundary
int l_set_target(lua_State* L) {
    engine().set_target(integer(L, 1, 1) - 1, boolean(L, 2, false));
    return 0;
}

int l_finish(lua_State* L) {
    engine().finish(integer(L, 1, 1) - 1);
    return 0;
}

int l_stop(lua_State* L) {
    engine().stop(num(L, 1, 1.5));
    return 0;
}

int l_preview(lua_State* L) {
    engine().preview(num(L, 1, 0.0), num(L, 2, -1.0));
    return 0;
}

int l_set_volume(lua_State* L) {
    engine().set_volume(num(L, 1, 0.8));
    return 0;
}

int l_set_paused(lua_State* L) {
    engine().set_paused(boolean(L, 1, true));
    return 0;
}

int l_set_mute_unfocused(lua_State* L) {
    engine().set_mute_unfocused(boolean(L, 1, true));
    return 0;
}

int l_position(lua_State* L) {
    lua_pushnumber(L, engine().position());
    return 1;
}

int l_section(lua_State* L) {
    lua_pushinteger(L, engine().current_section() + 1);
    return 1;
}

int l_target(lua_State* L) {
    lua_pushinteger(L, engine().target_section() + 1);
    return 1;
}

int l_is_playing(lua_State* L) {
    lua_pushboolean(L, engine().playing());
    return 1;
}

int l_is_finale(lua_State* L) {
    lua_pushboolean(L, engine().finale());
    return 1;
}

// last_transition() -> kind, from, to, at_seconds, serial
int l_last_transition(lua_State* L) {
    const auto t = engine().last_transition();
    lua_pushinteger(L, t.kind);
    lua_pushinteger(L, t.from + 1);
    lua_pushinteger(L, t.to + 1);
    lua_pushnumber(L, t.at);
    lua_pushinteger(L, (lua_Integer)t.serial);
    return 5;
}

struct Fn {
    const char* name;
    lua_CFunction fn;
};

const Fn kFunctions[] = {
    {"version", l_version},
    {"exists", l_exists},
    {"open", l_open},
    {"unload", l_unload},
    {"status", l_status},
    {"length", l_length},
    {"decoded", l_decoded},
    {"sample_rate", l_sample_rate},
    {"clear_sections", l_clear_sections},
    {"add_section", l_add_section},
    {"set_grid", l_set_grid},
    {"set_transitions", l_set_transitions},
    {"play", l_play},
    {"set_target", l_set_target},
    {"finish", l_finish},
    {"stop", l_stop},
    {"preview", l_preview},
    {"set_volume", l_set_volume},
    {"set_paused", l_set_paused},
    {"set_mute_unfocused", l_set_mute_unfocused},
    {"position", l_position},
    {"section", l_section},
    {"target", l_target},
    {"is_playing", l_is_playing},
    {"is_finale", l_is_finale},
    {"last_transition", l_last_transition},
};

void on_lua_state_created(lua_State* L) {
    lua_createtable(L, 0, (int)(sizeof(kFunctions) / sizeof(kFunctions[0])));
    for (const auto& f : kFunctions) {
        lua_pushcclosure(L, f.fn, 0);
        lua_setfield(L, -2, f.name);
    }
    lua_setglobal(L, "BTLAudio");
}

void on_lua_state_destroyed(lua_State*) {
    // Scripts are being reset: never leave music playing without a controller.
    if (g_engine != nullptr) g_engine->stop(0.25);
}

} // namespace

BTL_EXPORT void reframework_plugin_required_version(REFrameworkPluginVersion* version) {
    // Only the oldest, stable parts of the plugin API are used (Lua state callbacks + logging).
    version->major = REFRAMEWORK_PLUGIN_VERSION_MAJOR;
    version->minor = 0;
    version->patch = 0;
}

BTL_EXPORT bool reframework_plugin_initialize(const REFrameworkPluginInitializeParam* param) {
    g_fn = param->functions;
    g_fn->on_lua_state_created(on_lua_state_created);
    g_fn->on_lua_state_destroyed(on_lua_state_destroyed);
    g_fn->log_info("[BuryTheLight] audio plugin %d loaded", BTL_VERSION);
    return true;
}
