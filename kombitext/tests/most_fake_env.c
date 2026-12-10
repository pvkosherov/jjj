/* Host tests: sets up ID6 Apps' fake DSI and DME (tests/id6) before kombitext runs, from the environment.
 *   KT_FAKE_MOST=up | no-target | no-server     the handshake; unset: no fake (the tunnel never comes up)
 *   KT_FAKE_RAW="0105=41057B;010F=410F3C"       verbatim replies by request prefix (uppercase hex) */
#define _POSIX_C_SOURCE 200809L
#include <stdlib.h>
#include <string.h>
#include "fake_dme.h"

static int hexval(char c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1; }

__attribute__((constructor)) static void kt_fake_most(void)
{
    const char *m = getenv("KT_FAKE_MOST"), *raw = getenv("KT_FAKE_RAW");
    if (!m) { fake_dsi_reset(); fake_dme_start(FAKE_NO_SERVER); fake_dme_set_handshake(NULL); return; }
    fake_dsi_reset();
    fake_dme_start(!strcmp(m, "up") ? FAKE_UP : !strcmp(m, "no-target") ? FAKE_NO_TARGET : FAKE_NO_SERVER);
    while (raw && *raw) {
        char prefix[40];
        unsigned char reply[64];
        size_t k = 0, n = 0;
        while (*raw && *raw != '=' && k + 1 < sizeof prefix) prefix[k++] = *raw++;
        prefix[k] = 0;
        if (*raw == '=') raw++;
        while (*raw && *raw != ';') {
            int a = hexval(raw[0]), b = raw[1] ? hexval(raw[1]) : -1;
            if (a < 0 || b < 0 || n >= sizeof reply) break;
            reply[n++] = (unsigned char)(a << 4 | b);
            raw += 2;
        }
        while (*raw && *raw != ';') raw++;
        if (*raw == ';') raw++;
        fake_dme_raw(prefix, reply, n);
    }
}
