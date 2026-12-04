/* Fake REFramework host: loads BuryTheLightAudio.dll, hands it a lua_State created by a
 * *separate* Lua copy (this exe), then runs a Lua script against the BTLAudio bindings.
 * Run under Wine: wine host.exe BuryTheLightAudio.dll script.lua */
#include <stdio.h>
#include <stdarg.h>
#include <windows.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "reframework/API.h"

static REFLuaStateCreatedCb g_created = NULL;
static REFLuaStateDestroyedCb g_destroyed = NULL;
static bool on_created(REFLuaStateCreatedCb cb) { g_created = cb; return true; }
static bool on_destroyed(REFLuaStateDestroyedCb cb) { g_destroyed = cb; return true; }
static void vlog(const char* lvl, const char* fmt, va_list ap) { printf("[%s] ", lvl); vprintf(fmt, ap); printf("\n"); }
static void log_error(const char* f, ...) { va_list a; va_start(a, f); vlog("error", f, a); va_end(a); }
static void log_warn(const char* f, ...) { va_list a; va_start(a, f); vlog("warn", f, a); va_end(a); }
static void log_info(const char* f, ...) { va_list a; va_start(a, f); vlog("info", f, a); va_end(a); }

int main(int argc, char** argv) {
    if (argc < 3) { printf("usage: host <dll> <script>\n"); return 2; }
    HMODULE m = LoadLibraryA(argv[1]);
    if (!m) { printf("LoadLibrary failed %lu\n", GetLastError()); return 1; }
    REFPluginRequiredVersionFn req = (REFPluginRequiredVersionFn)GetProcAddress(m, "reframework_plugin_required_version");
    REFPluginInitializeFn init = (REFPluginInitializeFn)GetProcAddress(m, "reframework_plugin_initialize");
    if (!req || !init) { printf("missing exports\n"); return 1; }
    REFrameworkPluginVersion v = {0};
    req(&v);
    printf("plugin requires API %d.%d.%d\n", v.major, v.minor, v.patch);

    REFrameworkPluginFunctions fns = {0};
    fns.on_lua_state_created = on_created;
    fns.on_lua_state_destroyed = on_destroyed;
    fns.log_error = log_error;
    fns.log_warn = log_warn;
    fns.log_info = log_info;
    REFrameworkPluginVersion cur = {REFRAMEWORK_PLUGIN_VERSION_MAJOR, REFRAMEWORK_PLUGIN_VERSION_MINOR, 0, "DMC5"};
    REFrameworkPluginInitializeParam param = {0};
    param.reframework_module = GetModuleHandleA(NULL);
    param.version = &cur;
    param.functions = &fns;
    if (!init(&param)) { printf("init failed\n"); return 1; }
    if (!g_created) { printf("no lua callback registered\n"); return 1; }

    for (int round = 0; round < 2; ++round) { /* REFramework recreates the state on "Reset scripts" */
        lua_State* L = luaL_newstate();
        luaL_openlibs(L);
        g_created(L);
        lua_pushinteger(L, round);
        lua_setglobal(L, "ROUND");
        if (luaL_dofile(L, argv[2]) != LUA_OK) {
            printf("lua error: %s\n", lua_tostring(L, -1));
            return 1;
        }
        if (g_destroyed) g_destroyed(L);
        lua_close(L);
    }
    printf("HOST OK\n");
    return 0;
}
