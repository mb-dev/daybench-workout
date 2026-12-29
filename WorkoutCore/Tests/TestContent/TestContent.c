#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include "TestContent.h"

/* Runs when the test bundle loads, before any test reads the catalog. */
__attribute__((constructor))
void workout_use_test_content(void) {
    const char *named = getenv("WORKOUT_CONTENT_DIR");
    if (named != NULL && named[0] != '\0') return;

    char folder[4096];
    const char *source = __FILE__;
    const char *end = strstr(source, "/TestContent/");
    if (end == NULL) return;
    snprintf(folder, sizeof folder, "%.*s/Fixtures/content", (int)(end - source), source);
    setenv("WORKOUT_CONTENT_DIR", folder, 1);
    setenv("WORKOUT_DEFAULT_PROGRAM", "practice-week", 0);
}
