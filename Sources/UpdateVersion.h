#ifndef UPDATE_VERSION_H
#define UPDATE_VERSION_H

#include <stdbool.h>

// Accepts GitHub's v-prefixed tags and the existing two-part v0.1 tag.
bool update_version_compare(const char *first, const char *second, int *order);
bool update_version_is_prerelease(const char *version);

typedef enum {
    UpdateAssetNameNoMatch,
    UpdateAssetNameLegacy,
    UpdateAssetNameVersioned
} UpdateAssetNameMatch;

// Versioned assets use the tag without its leading v or optional build metadata.
UpdateAssetNameMatch update_asset_name_match(const char *name, const char *tag);

#endif
