#ifndef GAME_MODE_POLICY_H
#define GAME_MODE_POLICY_H

#include <stdbool.h>

typedef enum {
    GameModePolicyUnknown,
    GameModePolicyAutomatic,
    GameModePolicyOff,
    GameModePolicyOn
} GameModePolicy;

typedef enum {
    GameModeNoChange,
    GameModeForceOn,
    GameModeRestore,
    GameModeReleaseOverride
} GameModeAction;

GameModePolicy game_mode_parse_status(const char *output);
GameModeAction game_mode_action(bool requested, bool suspended, GameModePolicy saved, GameModePolicy current);

#endif
