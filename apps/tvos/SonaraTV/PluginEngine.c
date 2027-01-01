// Compile the shared JS engine without libc, filesystem or process modules.
#define _GNU_SOURCE
#include "../../../packages/sonara_native/quickjs/quickjs-amalgam.c"
