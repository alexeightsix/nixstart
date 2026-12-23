/* Preloaded into claude by packages/claude-code. By the time this constructor
 * runs, ld.so has already read LD_LIBRARY_PATH into its search list, so claude
 * itself keeps finding alsa-lib, including for libraries it dlopens later. This
 * then puts back the LD_LIBRARY_PATH and LD_PRELOAD that claude's caller had,
 * so the processes claude starts don't inherit either of them.
 *
 * Only existing variables are replaced or removed, never added. glibc does
 * both in place in the environment array the process started with, so the
 * change is visible to code that kept the original envp as well as to
 * getenv(). LD_LIBRARY_PATH and LD_PRELOAD are always set here, because the
 * wrapper sets them. */
#include <stdlib.h>

static void restore(const char *name, const char *saved)
{
    const char *value = getenv(saved);
    if (value)
        setenv(name, value, 1);
    else
        unsetenv(name);
    unsetenv(saved);
}

__attribute__((constructor)) static void nixstart_claude_restore_env(void)
{
    if (!getenv("NIXSTART_CLAUDE_RESTORE_ENV"))
        return;
    restore("LD_LIBRARY_PATH", "NIXSTART_CLAUDE_CALLER_LD_LIBRARY_PATH");
    restore("LD_PRELOAD", "NIXSTART_CLAUDE_CALLER_LD_PRELOAD");
    unsetenv("NIXSTART_CLAUDE_RESTORE_ENV");
}
