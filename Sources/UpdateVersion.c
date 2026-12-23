#include "UpdateVersion.h"

#include <stdint.h>
#include <string.h>

typedef struct {
    uint32_t number[3];
    const char *prerelease;
    const char *prerelease_end;
} Version;

static bool digit(char c)
{
    return c >= '0' && c <= '9';
}

static bool identifier_char(char c)
{
    return digit(c) || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '-';
}

static const char *identifiers_end(const char *text, bool prerelease)
{
    for (;;) {
        const char *start = text;
        bool numeric = true;
        while (identifier_char(*text)) {
            numeric = numeric && digit(*text);
            ++text;
        }
        if (text == start || (prerelease && numeric && *start == '0' && text - start > 1)) {
            return NULL;
        }
        if (*text != '.') {
            return text;
        }
        ++text;
    }
}

static bool parse_version(const char *text, Version *version)
{
    if (!text) {
        return false;
    }
    if (*text == 'v') {
        ++text;
    }
    for (unsigned part = 0; part < 3; ++part) {
        if (!digit(*text) || (*text == '0' && digit(text[1]))) {
            return false;
        }
        while (digit(*text)) {
            unsigned value = (unsigned)(*text++ - '0');
            if (version->number[part] > (UINT32_MAX - value) / 10) {
                return false;
            }
            version->number[part] = version->number[part] * 10 + value;
        }
        if (*text != '.') {
            if (part == 0) {
                return false;
            }
            break;
        }
        if (part == 2) {
            return false;
        }
        ++text;
    }
    if (*text == '-') {
        version->prerelease = text + 1;
        text = identifiers_end(version->prerelease, true);
        if (!text) {
            return false;
        }
        version->prerelease_end = text;
    }
    if (*text == '+') {
        text = identifiers_end(text + 1, false);
    }
    return text && *text == '\0';
}

static bool numeric_identifier(const char *begin, const char *end)
{
    for (; begin < end; ++begin) {
        if (!digit(*begin)) {
            return false;
        }
    }
    return true;
}

static int compare_prereleases(Version first, Version second)
{
    if (!first.prerelease || !second.prerelease) {
        return !first.prerelease - !second.prerelease;
    }
    const char *a = first.prerelease, *b = second.prerelease;
    for (;;) {
        const char *end_a = a, *end_b = b;
        while (end_a < first.prerelease_end && *end_a != '.') {
            ++end_a;
        }
        while (end_b < second.prerelease_end && *end_b != '.') {
            ++end_b;
        }
        bool numeric_a = numeric_identifier(a, end_a), numeric_b = numeric_identifier(b, end_b);
        if (numeric_a != numeric_b) {
            return numeric_a ? -1 : 1;
        }
        size_t length_a = (size_t)(end_a - a), length_b = (size_t)(end_b - b);
        if (!numeric_a || length_a == length_b) {
            size_t shared = length_a < length_b ? length_a : length_b;
            int lexical = memcmp(a, b, shared);
            if (lexical) {
                return lexical < 0 ? -1 : 1;
            }
        }
        if (length_a != length_b) {
            return length_a < length_b ? -1 : 1;
        }
        if (end_a == first.prerelease_end || end_b == second.prerelease_end) {
            return (end_a != first.prerelease_end) - (end_b != second.prerelease_end);
        }
        a = end_a + 1;
        b = end_b + 1;
    }
}

bool update_version_compare(const char *first, const char *second, int *order)
{
    Version a = {0}, b = {0};
    if (!order || !parse_version(first, &a) || !parse_version(second, &b)) {
        return false;
    }
    for (unsigned i = 0; i < 3; ++i) {
        if (a.number[i] != b.number[i]) {
            *order = a.number[i] < b.number[i] ? -1 : 1;
            return true;
        }
    }
    *order = compare_prereleases(a, b);
    return true;
}

bool update_version_is_prerelease(const char *text)
{
    Version version = {0};
    return parse_version(text, &version) && version.prerelease;
}

UpdateAssetNameMatch update_asset_name_match(const char *name, const char *tag)
{
    Version version = {0};
    if (!name || !parse_version(tag, &version)) {
        return UpdateAssetNameNoMatch;
    }
    if (strcmp(name, "SteadyPlay.dmg") == 0) {
        return UpdateAssetNameLegacy;
    }
    static const char prefix[] = "SteadyPlay-";
    const size_t prefix_length = sizeof(prefix) - 1;
    if (strncmp(name, prefix, prefix_length) != 0) {
        return UpdateAssetNameNoMatch;
    }
    if (*tag == 'v') {
        ++tag;
    }
    const char *asset_version = name + prefix_length;
    size_t length = strcspn(tag, "+");
    return strncmp(asset_version, tag, length) == 0 && strcmp(asset_version + length, ".dmg") == 0
        ? UpdateAssetNameVersioned : UpdateAssetNameNoMatch;
}
