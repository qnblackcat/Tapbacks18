#import <Foundation/Foundation.h>

// Inflates gzip data; nil when data is not gzip.
NSData *ETGunzip(NSData *data);
// Gzips data; nil on failure.
NSData *ETGzip(NSData *data);
