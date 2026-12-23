#include "GameModePolicy.h"
#include <assert.h>
#include <stddef.h>

int main(void)
{
    assert(game_mode_parse_status("Game mode is on.\n"
        "Game mode enablement policy is currently automatic.\n") == GameModePolicyAutomatic);
    assert(game_mode_parse_status("Game mode is forced always on.\n") == GameModePolicyOn);
    assert(game_mode_parse_status("Game mode is forced always off.\n") == GameModePolicyOff);
    assert(game_mode_parse_status("Game mode is off.") == GameModePolicyUnknown);
    assert(game_mode_parse_status("Game mode enablement policy is currently disabled.") == GameModePolicyUnknown);
    assert(game_mode_parse_status(NULL) == GameModePolicyUnknown);

    assert(game_mode_action(true, false, GameModePolicyUnknown, GameModePolicyUnknown) == GameModeNoChange);
    assert(game_mode_action(true, false, GameModePolicyUnknown, GameModePolicyAutomatic) == GameModeForceOn);
    assert(game_mode_action(true, false, GameModePolicyUnknown, GameModePolicyOff) == GameModeForceOn);
    assert(game_mode_action(true, false, GameModePolicyUnknown, GameModePolicyOn) == GameModeNoChange);
    assert(game_mode_action(true, false, GameModePolicyAutomatic, GameModePolicyOn) == GameModeNoChange);
    assert(game_mode_action(false, false, GameModePolicyAutomatic, GameModePolicyOn) == GameModeRestore);
    assert(game_mode_action(false, false, GameModePolicyOff, GameModePolicyOn) == GameModeRestore);
    assert(game_mode_action(false, false, GameModePolicyUnknown, GameModePolicyOn) == GameModeNoChange);
    assert(game_mode_action(false, false, GameModePolicyAutomatic, GameModePolicyUnknown) == GameModeNoChange);
    assert(game_mode_action(true, true, GameModePolicyAutomatic, GameModePolicyOff) == GameModeReleaseOverride);
    assert(game_mode_action(true, true, GameModePolicyUnknown, GameModePolicyOff) == GameModeNoChange);
    return 0;
}
