#include <net/if.h>
#include <net/route.h>
#include "../native/macos.m"
#include <assert.h>

int main(void) {
    assert(!sw_login_should_unregister(-1));
    assert(!sw_login_should_unregister(0));
    assert(sw_login_should_unregister(1));
    assert(sw_login_should_unregister(2));
    assert(!sw_login_should_unregister(3));

    struct if_msghdr2 message = {0};
    message.ifm_msglen = sizeof(message);
    message.ifm_type = RTM_IFINFO2;
    message.ifm_index = 7;
    message.ifm_data.ifi_ibytes = UINT64_C(4294969000);
    message.ifm_data.ifi_obytes = UINT64_C(9000000000);
    uint64_t rx = 0, tx = 0;
    assert(sw_counters_snapshot((const uint8_t *)&message, sizeof(message), 7, &rx, &tx));
    assert(rx == UINT64_C(4294969000) && tx == UINT64_C(9000000000));
    assert(!sw_counters_snapshot((const uint8_t *)&message, sizeof(message) - 1, 7, &rx, &tx));
    assert(!sw_counters_snapshot((const uint8_t *)&message, sizeof(message), 8, &rx, &tx));
    message.ifm_msglen = 0;
    assert(!sw_counters_snapshot((const uint8_t *)&message, sizeof(message), 7, &rx, &tx));
    return 0;
}
