// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// PlayLink build configuration for chiaki-lib (replaces the CMake-generated config.h).

#ifndef CHIAKI_CONFIG_H
#define CHIAKI_CONFIG_H

// Audio is decoded with Apple's AudioToolbox (native Opus), so libopus is not built.
#define CHIAKI_LIB_ENABLE_OPUS 0
#define CHIAKI_LIB_ENABLE_PI_DECODER 0
#define CHIAKI_LIB_ENABLE_FFMPEG_DECODER 0

#endif // CHIAKI_CONFIG_H
