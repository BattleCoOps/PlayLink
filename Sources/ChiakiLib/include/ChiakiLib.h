// Umbrella header exposing chiaki-lib to Swift.
#ifndef PLAYLINK_CHIAKILIB_H
#define PLAYLINK_CHIAKILIB_H

#ifndef CHIAKI_LIB_ENABLE_MBEDTLS
#define CHIAKI_LIB_ENABLE_MBEDTLS 1
#endif

#include <netinet/in.h>
#include <arpa/inet.h>

#include "chiaki/common.h"
#include "chiaki/log.h"
#include "chiaki/discovery.h"
#include "chiaki/regist.h"
#include "chiaki/session.h"
#include "chiaki/controller.h"

#include "playlink_bridge.h"

/// Number of core engine functions linked into the app (PlayLink link check).
int playlink_engine_symbol_count(void);

#endif
