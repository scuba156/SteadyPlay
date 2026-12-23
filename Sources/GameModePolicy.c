#include "GameModePolicy.h"
#include <string.h>

GameModePolicy game_mode_parse_status(const char *output)
{
    if (!output) {
        return GameModePolicyUnknown;
    }
    if (strstr(output, "Game mode is forced always on.")) {
        return GameModePolicyOn;
    }
    if (strstr(output, "Game mode is forced always off.")) {
        return GameModePolicyOff;
    }
    if (strstr(output, "Game mode enablement policy is currently automatic.")) {
        return GameModePolicyAutomatic;
    }
    return GameModePolicyUnknown;
}

GameModeAction game_mode_action(bool requested, bool suspended, GameModePolicy saved, GameModePolicy current)
{
    if (current == GameModePolicyUnknown) {
        return GameModeNoChange;
    }
    if (saved != GameModePolicyUnknown) {
        if (current != GameModePolicyOn) {
            return GameModeReleaseOverride;
        }
        return requested ? GameModeNoChange : GameModeRestore;
    }
    return requested && !suspended && current != GameModePolicyOn ? GameModeForceOn : GameModeNoChange;
}
