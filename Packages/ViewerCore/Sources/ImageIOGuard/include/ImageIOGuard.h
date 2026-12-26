#pragma once
#include <ImageIO/ImageIO.h>

CF_ASSUME_NONNULL_BEGIN
CF_EXTERN_C_BEGIN

/// CGImageDestinationCopyImageSource, but returns false where ImageIO throws a C++ exception.
///
/// ImageIO throws on some damaged JPEG files. Swift cannot catch C++ exceptions, so without this the app would quit.
bool GuardedCopyImageSource(CGImageDestinationRef destination, CGImageSourceRef source, CFDictionaryRef options);

CF_EXTERN_C_END
CF_ASSUME_NONNULL_END
