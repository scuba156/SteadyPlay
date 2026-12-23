#ifndef UPDATE_VERSION_H
#define UPDATE_VERSION_H

#include <stdbool.h>

// Accepts GitHub's v-prefixed tags and the existing two-part v0.1 tag.
bool update_version_compare(const char *first, const char *second, int *order);
bool update_version_is_prerelease(const char *version);

#endif
