#include "TrafficPolicy.h"
#include <assert.h>

int main(void)
{
    int pid = 0;
    uint64_t bytes = 0;
    assert(traffic_sample_header(",bytes_in,"));
    assert(traffic_sample_header("time,,bytes_in,\r"));
    assert(!traffic_sample_header("00:16:00.123,Moonlight.1745,0,"));

    assert(traffic_sample_row("00:16:00.123,Moonlight.1745,256000,", &pid, &bytes));
    assert(pid == 1745 && bytes == 256000);
    assert(traffic_sample_row("\"Video, Client.Helper.55\",   17 ,", &pid, &bytes));
    assert(pid == 55 && bytes == 17);
    assert(traffic_sample_row("Moonlight.19,0,", &pid, &bytes) && bytes == 0);
    assert(!traffic_sample_row("  ", &pid, &bytes));
    assert(!traffic_sample_row(",bytes_in,", &pid, &bytes));
    assert(!traffic_sample_row("Moonlight.19,-4500,", &pid, &bytes));
    assert(!traffic_sample_row("Moonlight.19,18446744073709551616,", &pid, &bytes));
    assert(!traffic_sample_row("Moonlight.2147483648,17,", &pid, &bytes));

    TrafficSignal signal = {0};
    traffic_update(&signal, 256000, 10, false);
    assert(!traffic_stream_active(signal, 10));
    traffic_update(&signal, 500, 11, false);
    traffic_update(&signal, 256000, 12, false);
    assert(!traffic_stream_active(signal, 12));
    traffic_update(&signal, 256000, 14, false);
    assert(traffic_stream_active(signal, 14));
    traffic_update(&signal, 80000, 17, false);
    traffic_update(&signal, 1000, 19, false);
    assert(traffic_stream_active(signal, 21.9));
    assert(!traffic_stream_active(signal, 22));
    traffic_update(&signal, 256000, 22, false);
    traffic_update(&signal, 256000, 27, false);
    assert(!traffic_stream_active(signal, 27));
    traffic_update(&signal, 256000, 29, false);
    assert(traffic_stream_active(signal, 29));

    TrafficSignal remoteDesktop = {0};
    TrafficSignal standard = {0};
    traffic_update(&remoteDesktop, 8192, 10, true);
    traffic_update(&standard, 8192, 10, false);
    assert(!traffic_stream_active(remoteDesktop, 10));
    traffic_update(&remoteDesktop, 500, 13, true);
    traffic_update(&remoteDesktop, 8192, 16, true);
    traffic_update(&standard, 8192, 16, false);
    assert(traffic_stream_active(remoteDesktop, 16));
    assert(!traffic_stream_active(standard, 16));
    traffic_update(&remoteDesktop, 2048, 24, true);
    traffic_update(&remoteDesktop, 2047, 42, true);
    assert(traffic_stream_active(remoteDesktop, 43.9));
    assert(!traffic_stream_active(remoteDesktop, 44));
    traffic_update(&remoteDesktop, 8192, 45, true);
    traffic_update(&remoteDesktop, 8192, 54, true);
    assert(!traffic_stream_active(remoteDesktop, 54));

    TrafficSignal lowTraffic = {0};
    for (int second = 1; second <= 20; second++) {
        traffic_update(&lowTraffic, 8191, second, true);
        assert(!traffic_stream_active(lowTraffic, second));
    }
    return 0;
}
