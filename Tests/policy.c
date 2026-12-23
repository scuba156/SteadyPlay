#include "StreamPolicy.h"
#include <assert.h>

int main(void)
{
    assert(awdl_action(AWDLUp, true, false, false) == AWDLTakeDown);
    assert(awdl_action(AWDLDown, true, true, false) == AWDLNoChange);
    assert(awdl_action(AWDLDown, false, true, false) == AWDLBringUp);
    assert(awdl_action(AWDLDown, false, false, false) == AWDLNoChange);
    assert(awdl_action(AWDLDown, false, false, true) == AWDLBringUp);
    assert(awdl_action(AWDLUp, true, true, true) == AWDLNoChange);
    assert(awdl_action(AWDLUnavailable, false, true, false) == AWDLNoChange);

    const char *process = "2026-12-14T12:00:00.251Z";
    assert(nightjar_event("2026-12-14T12:00:09.111Z nightjar: streaming 1920x1080@60 h264 at 20000 kbps, pacing Balanced\n",
                          process) == StreamLogStarted);
    assert(nightjar_event("2026-12-14T12:30:00.555Z nightjar: stream ended (left by the user)\n",
                          process) == StreamLogEnded);
    assert(nightjar_event("2026-12-14T12:30:00.555Z nightjar: stream ended (reconnecting)\n",
                          process) == StreamLogEnded);
    assert(nightjar_event("2026-12-14T12:00:00.250Z nightjar: streaming 1920x1080@60 h264 at 20000 kbps, pacing Balanced\n",
                          process) == StreamLogNoEvent);
    assert(nightjar_event("2026-12-14T12:05:00.116Z nightjar: streaming in SDR: no HDR display\n",
                          process) == StreamLogNoEvent);
    assert(nightjar_event("2026-12-14T12:09:00.000Z log continued, the part before is nightjar.prev.log\n",
                          process) == StreamLogNoEvent);
    assert(nightjar_event("2026-12-14T12:00:10.000Z nightjar: streaming 1920x1080 settings\n",
                          process) == StreamLogNoEvent);
    assert(nightjar_event("unrelated message", process) == StreamLogNoEvent);

    assert(moonlight_event("00:00:12 - SDL Info (0): Starting video stream...\n") == StreamLogNoEvent);
    assert(moonlight_event("00:00:12 - SDL Info (0): Received first video packet after 500 ms\n") == StreamLogStarted);
    assert(moonlight_event("00:00:15 - SDL Info (0): Received first audio packet after 200 ms\n") == StreamLogNoEvent);
    assert(moonlight_event("00:14:09 - SDL Warn (0): Stopping video stream...\n") == StreamLogEnded);
    assert(moonlight_event("00:14:09 - SDL Error (0): Connection terminated: -1\n") == StreamLogEnded);
    assert(moonlight_event("00:00:09 - Qt Info: SDL Info (0): Received first video packet after 500 ms\n") == StreamLogNoEvent);
    assert(moonlight_event("Received first video packet after 45 ms\n") == StreamLogNoEvent);

    const char *setupListing =
        "Sudoers entry:\n    RunAsUsers: ALL\n    Commands:\n        ALL\n"
        "Sudoers entry: /private/etc/sudoers.d/steadyplay-501\n    RunAsUsers: root\n    Options: !authenticate\n    Commands:\n"
        "        /sbin/ifconfig awdl0 up\n        /sbin/ifconfig awdl0 down";
    assert(awdl_sudo_listing_ready(setupListing));
    assert(awdl_sudo_listing_ready(
        "Sudoers entry:\n    RunAsUsers: ALL\n    Options: !authenticate, setenv\n    Commands:\n"
        "        /sbin/ifconfig awdl0 down\n        /sbin/ifconfig awdl0 up\n"));
    assert(!awdl_sudo_listing_ready("Sudoers entry:\n    RunAsUsers: ALL\n    Commands:\n        ALL"));
    assert(!awdl_sudo_listing_ready(
        "Sudoers entry:\n    RunAsUsers: root\n    Options: !authenticate\n    Commands:\n"
        "        /sbin/ifconfig awdl0 down"));
    assert(!awdl_sudo_listing_ready(
        "Sudoers entry:\n    RunAsUsers: ALL\n    Options: !authenticate\n    Commands:\n"
        "        ALL\n        !/sbin/ifconfig awdl0 up"));
    return 0;
}
