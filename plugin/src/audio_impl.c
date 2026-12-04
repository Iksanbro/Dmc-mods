/* miniaudio + stb_vorbis implementation unit (compiled as C). */
#include "ma_config.h"

/* stb_vorbis must be visible (header part) before the miniaudio implementation so that .ogg is enabled */
#define STB_VORBIS_HEADER_ONLY
#include "stb_vorbis.c"

#define MINIAUDIO_IMPLEMENTATION
#include "miniaudio.h"

#undef STB_VORBIS_HEADER_ONLY
#include "stb_vorbis.c"
