#include "UpdateVersion.h"

#include <assert.h>
#include <stddef.h>

static void compare(const char *first, const char *second, int expected)
{
    int order = 0;
    assert(update_version_compare(first, second, &order) && order == expected);
    assert(update_version_compare(second, first, &order) && order == -expected);
}

int main(void)
{
    compare("v0.1", "0.1.0", 0);
    compare("0.1.9", "0.1.10", -1);
    compare("0.9.0", "0.10.0", -1);
    compare("v0.2.0-beta.2", "v0.2.0-beta.10", -1);
    compare("0.2.0-beta", "0.2.0-beta.1", -1);
    compare("0.2.0-2", "0.2.0-alpha", -1);
    compare("0.2.0-rc.1", "0.2.0", -1);
    compare("0.2.0-beta.3", "0.2.0-beta.3+build.42", 0);
    compare("0.2.0+build.3", "v0.2.0", 0);
    assert(update_version_is_prerelease("v0.2.0-rc.1"));
    assert(!update_version_is_prerelease("v0.2.0+build.3"));
    const char *invalid[] = {NULL, "", "v0", "v0.01", "0.1.2.3", "4294967296.1", "v0.2.0-beta.01",
                             "0.2.0-", "0.2.0-rc..2", "0.2.0+build.", "v0.0.1-?x", " v0.2.0"};
    for (size_t i = 0; i < sizeof(invalid) / sizeof(*invalid); ++i) {
        int order;
        assert(!update_version_compare(invalid[i], "v0.1", &order));
    }
}
