// The iOS SDK lacks this header, which USearch includes for `getentropy`.
#pragma once
#include <stdlib.h>

static inline int getentropy(void *buffer, size_t length) {
    arc4random_buf(buffer, length);
    return 0;
}
