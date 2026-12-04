# Bury the Light (DMC5 M19) — REFramework audio plugin.
#
# MSVC:   cmake -B build -A x64 && cmake --build build --config Release
# MinGW:  see build_mingw.sh (cross-compiles from Linux)
cmake_minimum_required(VERSION 3.16)
project(BuryTheLightAudio C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Lua 5.4 core — the exact sources REFramework embeds (dependencies/lua/src).
# Only the core is needed: the plugin pushes plain C functions into REFramework's lua_State.
set(LUA_CORE lapi lcode lctype ldebug ldo ldump lfunc lgc llex lmem lobject lopcodes
             lparser lstate lstring ltable ltm lundump lvm lzio)
set(LUA_SOURCES "")
foreach(f ${LUA_CORE})
    list(APPEND LUA_SOURCES third_party/lua/${f}.c)
endforeach()
add_library(btl_lua STATIC ${LUA_SOURCES})
target_include_directories(btl_lua PUBLIC third_party/lua)

add_library(BuryTheLightAudio SHARED
    src/plugin.cpp
    src/music_engine.cpp
    src/audio_impl.c)
target_include_directories(BuryTheLightAudio PRIVATE src third_party third_party/miniaudio)
target_link_libraries(BuryTheLightAudio PRIVATE btl_lua)

if(MSVC)
    target_compile_options(BuryTheLightAudio PRIVATE /W3 /O2)
    set_property(TARGET BuryTheLightAudio btl_lua PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded")
else()
    target_link_options(BuryTheLightAudio PRIVATE -static -static-libgcc -static-libstdc++)
endif()
