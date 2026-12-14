#undef NDEBUG

/* Clang's _FORTIFY_SOURCE breaks XrdPosixPreload */
#if defined(__clang__) && defined(_FORTIFY_SOURCE)
#undef _FORTIFY_SOURCE
#endif

#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#include <sys/stat.h>
#include <unistd.h>

/* Call stat(), or lstat() with -l, on each argument and print the type and
 * the size of the file, e.g. "regular 27" */
int main(int argc, char *argv[])
{
  bool useLstat = false;
  int i = 1;

  if (argc > 1 && !strcmp(argv[1], "-l")) {
    useLstat = true;
    ++i;
  }

  for (; i < argc; ++i) {
    struct stat st;

    if ((useLstat ? lstat(argv[i], &st) : stat(argv[i], &st)) == -1) {
      fprintf(stderr, "%s: %s: %s\n", argv[0], argv[i], strerror(errno));
      exit(EXIT_FAILURE);
    }

    const char *type = S_ISREG(st.st_mode) ? "regular"
                     : S_ISDIR(st.st_mode) ? "directory"
                     : S_ISLNK(st.st_mode) ? "link" : "other";

    printf("%s %lld\n", type, (long long)st.st_size);
  }

  exit(EXIT_SUCCESS);
}
