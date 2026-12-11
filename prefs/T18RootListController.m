#import "T18RootListController.h"
#import <Preferences/PSSpecifier.h>
#import "../Source/ETSettings.h"
#import "../Source/ETLog.h"
#import <sys/utsname.h>
#import <spawn.h>
#import <sys/wait.h>
#import <sys/sysctl.h>
#import <errno.h>
#import <signal.h>
#include <roothide.h>

#define T18CopyMaxBytes (200 * 1024)

extern char **environ;

static NSArray<NSString *> *T18DebugRowIDs(void) {
	return @[ @"debugLogShare", @"debugLogCopy", @"debugLogClear", @"debugRestart" ];
}

// Kills every process called name with kill(2); returns a short failure reason, nil on success.
static NSString *T18KillByName(NSString *name) {
	int mib[] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL };
	size_t size = 0;
	if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0) return [NSString stringWithFormat:@"sysctl failed: %s", strerror(errno)];
	struct kinfo_proc *procs = malloc(size);
	if (sysctl(mib, 3, procs, &size, NULL, 0) != 0) { free(procs); return [NSString stringWithFormat:@"sysctl failed: %s", strerror(errno)]; }
	NSString *failure = nil;
	int found = 0;
	for (size_t i = 0; i < size / sizeof(struct kinfo_proc); i++) {
		if (strcmp(procs[i].kp_proc.p_comm, name.UTF8String) != 0) continue;
		found++;
		if (kill(procs[i].kp_proc.p_pid, SIGKILL) != 0) failure = [NSString stringWithFormat:@"kill(%d) failed: %s", procs[i].kp_proc.p_pid, strerror(errno)];
	}
	free(procs);
	return found ? failure : @"process not found";
}

// killall lives under the jailbreak root (/var/jb on rootless, a random path on roothide): resolve it with jbroot().
static BOOL T18Killall(NSString *name) {
	for (NSString *path in @[ jbroot(@"/usr/bin/killall"), jbroot(@"/bin/killall") ]) {
		if (![[NSFileManager defaultManager] isExecutableFileAtPath:path]) continue;
		char *argv[] = { (char *)path.fileSystemRepresentation, "-9", (char *)name.UTF8String, NULL };
		pid_t pid;
		int status = 0;
		if (posix_spawn(&pid, argv[0], NULL, NULL, argv, environ) != 0) continue;
		waitpid(pid, &status, 0);
		return WIFEXITED(status) && WEXITSTATUS(status) == 0;
	}
	return NO;
}

@implementation T18RootListController

// Settings used to go through cfprefsd: carry them over to the jbroot plist once.
- (void)migrateOldPreferences {
	if ([[NSFileManager defaultManager] fileExistsAtPath:ETPrefsPath()]) return;
	NSDictionary *old = CFBridgingRelease(CFPreferencesCopyMultiple(NULL, CFSTR("com.qn.tapbacks18"), kCFPreferencesCurrentUser, kCFPreferencesAnyHost));
	if (old.count) ETPrefsReplaceAll(old);
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
	NSString *key = specifier.properties[@"key"];
	if ([key isEqualToString:ETPrefsDebugKey]) {
		[super setPreferenceValue:value specifier:specifier];
		if (![value boolValue]) ETLogFileClear();
		[self setDebugRowsVisible:[value boolValue]];
		return;
	}
	if (![key isEqualToString:ETPrefsNativeEmojiTapbacksKey]) {
		[super setPreferenceValue:value specifier:specifier];
		return;
	}
	// The capability only reaches Apple (or stops reaching it) when iMessage registers again.
	if ([value boolValue]) {
		[self presentAlertWithTitle:@"Enable native emoji tapbacks?"
			message:@"After enabling, turn iMessage off and on again in Settings → Messages → iMessage to apply it.\n\nThis changes the registration data sent to Apple. Use at your own risk."
			confirmTitle:@"Enable"
			confirm:^{ ETPrefsSet(value, ETPrefsNativeEmojiTapbacksKey); }
			cancel:^{ [self reloadSpecifier:specifier animated:YES]; }];
	} else {
		ETPrefsSet(value, ETPrefsNativeEmojiTapbacksKey);
		[self presentAlertWithTitle:@"Re-activate iMessage"
			message:@"To apply this, turn iMessage off and on again in Settings → Messages → iMessage, so this device stops advertising iOS 18+ emoji tapbacks."
			confirmTitle:@"OK" confirm:nil cancel:nil];
	}
}

- (NSArray *)specifiers {
	if (!_specifiers) {
		[self migrateOldPreferences];
		_specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
		// The log and restart buttons only show while Debug is on.
		if (![ETPrefsLoad()[ETPrefsDebugKey] boolValue]) {
			NSMutableArray *kept = [NSMutableArray array];
			for (PSSpecifier *specifier in _specifiers) {
				if (![T18DebugRowIDs() containsObject:specifier.identifier]) [kept addObject:specifier];
			}
			_specifiers = kept;
		}
	}
	return _specifiers;
}

// Share / Copy / Clear / Restart exist only while Debug is on: add them under the switch or drop them.
- (void)setDebugRowsVisible:(BOOL)visible {
	BOOL present = [self specifierForID:@"debugLogShare"] != nil;
	if (visible == present) return;
	if (!visible) {
		NSMutableArray *rows = [NSMutableArray array];
		for (NSString *rowID in T18DebugRowIDs()) {
			PSSpecifier *row = [self specifierForID:rowID];
			if (row) [rows addObject:row];
		}
		[self removeContiguousSpecifiers:rows animated:YES];
		return;
	}
	NSMutableArray *rows = [NSMutableArray array];
	NSArray *titles = @[ @"Share Debug Log", @"Copy Debug Log", @"Clear Debug Log", @"Restart Messages & Daemons" ];
	NSArray *actions = @[ @"shareLog", @"copyLog", @"clearLog", @"restartAll" ];
	for (NSUInteger i = 0; i < titles.count; i++) {
		PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:titles[i] target:self set:nil get:nil detail:nil cell:PSButtonCell edit:nil];
		row.identifier = T18DebugRowIDs()[i];
		row.buttonAction = NSSelectorFromString(actions[i]);
		[rows addObject:row];
	}
	[self insertContiguousSpecifiers:rows afterSpecifier:[self specifierForID:@"debugSwitch"] animated:YES];
}

- (void)killProcesses:(NSArray<NSString *> *)names successTitle:(NSString *)successTitle {
	NSMutableArray *failed = [NSMutableArray array];
	NSString *firstFailure = nil;
	for (NSString *name in names) {
		NSString *failure = T18KillByName(name);
		if (failure == nil || T18Killall(name)) continue;
		[failed addObject:name];
		if (!firstFailure) firstFailure = failure;
	}
	[self presentAlertWithTitle:failed.count ? [NSString stringWithFormat:@"Could not restart %@", [failed componentsJoinedByString:@", "]] : successTitle
		message:firstFailure confirmTitle:@"OK" confirm:nil cancel:nil];
}

// IMDPersistenceAgent builds the notification text, imagent does the rest, MobileSMS draws the tapbacks and the unsend tag.
- (void)restartAll {
	[self killProcesses:@[ @"imagent", @"IMDPersistenceAgent", @"MobileSMS" ] successTitle:@"Messages and daemons restarted"];
}

// Log with a device header, or nil (after telling the user) when it is empty.
- (NSString *)logForSending {
	NSString *log = ETLogFileRead(T18CopyMaxBytes);
	if (!log.length) {
		[self presentAlertWithTitle:@"Debug log is empty" message:@"Turn on Debug, then receive or send a message." confirmTitle:@"OK" confirm:nil cancel:nil];
		return nil;
	}
	struct utsname system;
	uname(&system);
	NSString *header = [NSString stringWithFormat:@"Tapbacks18 debug log, iOS %@, %s\n", [UIDevice currentDevice].systemVersion, system.machine];
	return [header stringByAppendingString:log];
}

- (void)copyLog {
	NSString *log = [self logForSending];
	if (!log) return;
	[UIPasteboard generalPasteboard].string = log;
	[self presentAlertWithTitle:@"Copied" message:[NSString stringWithFormat:@"%lu KB of debug log copied to the clipboard.", (unsigned long)(log.length / 1024 + 1)] confirmTitle:@"OK" confirm:nil cancel:nil];
}

- (void)shareLog {
	NSString *log = [self logForSending];
	if (!log) return;
	NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"Tapbacks18-debug-log.txt"]];
	NSError *error = nil;
	if (![log writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
		[self presentAlertWithTitle:@"Could not write the log file" message:error.localizedDescription confirmTitle:@"OK" confirm:nil cancel:nil];
		return;
	}
	UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[ url ] applicationActivities:nil];
	sheet.popoverPresentationController.sourceView = self.view;
	[self presentViewController:sheet animated:YES completion:nil];
}

- (void)clearLog {
	[self presentAlertWithTitle:@"Clear debug log?" message:nil confirmTitle:@"Clear" confirm:^{ ETLogFileClear(); } cancel:^{}];
}

- (NSString *)tweakVersion:(PSSpecifier *)specifier {
	return @T18_VERSION;
}

- (void)openURLString:(NSString *)string {
	[[UIApplication sharedApplication] openURL:[NSURL URLWithString:string] options:@{} completionHandler:nil];
}

- (void)openSourceCode:(PSSpecifier *)specifier {
	[self openURLString:@"https://github.com/qnblackcat/TapBacks18"];
}

- (void)openTwitter:(PSSpecifier *)specifier {
	[self openURLString:@"https://x.com/t70438299"];
}

@end
