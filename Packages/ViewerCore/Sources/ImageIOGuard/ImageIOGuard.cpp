#include "ImageIOGuard.h"

bool GuardedCopyImageSource(CGImageDestinationRef destination, CGImageSourceRef source, CFDictionaryRef options) {
    try {
        return CGImageDestinationCopyImageSource(destination, source, options, nullptr);
    } catch (...) {
        return false;
    }
}
