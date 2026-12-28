#ifndef VIMLocalizedString_h
#define VIMLocalizedString_h

#import <Foundation/Foundation.h>

// Catalog entries are managed explicitly so keys remain stable when copy changes.
// Always pass literal keys and English fallbacks; test-localization checks both.
#define VIMLocalized(key, fallback) NSLocalizedStringWithDefaultValue(key, nil, NSBundle.mainBundle, fallback, nil)

#endif
