#import <Foundation/Foundation.h>
#import "ETSettings.h"

// Logs with the "[Tapbacks18Log]" prefix, split into chunks so unified logging does not truncate. Only while Debug is on
// (Settings → Tapbacks18 → Debug): every line goes to the console and is appended to the debug log file (see below).
// Nothing is logged, and the text is not even built, while Debug is off. Variadic because ObjC message sends
// ([… stringWithFormat:@"%@", a, b]) put bare commas in the argument.
#define ETLog(tag, ...) do { if (ETDebugEnabled()) ETLogWrite(tag, __VA_ARGS__); } while (0)
// Use ETLog. Also checks the Debug switch.
void ETLogWrite(NSString *tag, NSString *text);

// "<N chars>": message text, handles and other identifiers never go into logs.
NSString *ETRedact(NSString *text);

// Debug log kept in jbroot, one file per process (imagent.log, MobileSMS.log, …), each capped at ETLogFileMaxBytes and
// rotated to <name>.1. Written only while Settings → Tapbacks18 → Debug is on.
#define ETLogFileMaxBytes (128 * 1024)

// All processes' logs merged by time, newest last, limited to the last maxBytes characters.
NSString *ETLogFileRead(NSUInteger maxBytes);
NSUInteger ETLogFileTotalSize(void);
void ETLogFileClear(void);

// Pretty JSON of an IDS payload: (gzipped) plists inside NSData are decoded, other data shown as a short hex preview,
// message text and handles redacted.
NSString *ETDump(id obj);
// base + " TAPBACK" when the dump contains associated-message keys, so tapbacks are easy to grep.
NSString *ETTag(NSString *base, NSString *dump);
