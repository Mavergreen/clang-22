/* Includes lto.h from the toolchain alone, then dlopens libLTO the way ld64 does and reads its version. */
#include <dlfcn.h>
#include <stdio.h>
#include "llvm-c/lto.h"

int main(int argc, char **argv) {
  if (argc != 2) return 2;
  if (LTO_API_VERSION < 29) { fprintf(stderr, "lto.h API %d too old\n", LTO_API_VERSION); return 1; }
  void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (!lib) { fprintf(stderr, "dlopen: %s\n", dlerror()); return 1; }
  const char *(*version)(void) = (const char *(*)(void))dlsym(lib, "lto_get_version");
  unsigned (*api)(void) = (unsigned (*)(void))dlsym(lib, "lto_api_version");
  if (!version || !api) { fprintf(stderr, "dlsym: %s\n", dlerror()); return 1; }
  printf("%s api=%u header=%d\n", version(), api(), LTO_API_VERSION);
  return api() == LTO_API_VERSION ? 0 : 1;
}
