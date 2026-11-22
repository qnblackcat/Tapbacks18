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
	if ([key isEqualToString:ETPrefsDebugKey] && [value boolValue]) {
		[self presentAlertWithTitle:@"Enable Debug?"
			message:@"Writes a debug log on this device (about 128 KB per process, oldest lines are dropped). Message text and phone numbers or emails are replaced by their length. Turn it off when you are done."
			confirmTitle:@"Enable"
			confirm:^{ ETPrefsSet(value, ETPrefsDebugKey); }
			cancel:^{ [self reloadSpecifier:specifier animated:YES]; }];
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
	}
	return _specifiers;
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

- (void)copyLog {
	NSString *log = ETLogFileRead(T18CopyMaxBytes);
	if (!log.length) {
		[self presentAlertWithTitle:@"Debug log is empty" message:@"Turn on Debug, then receive or send a message." confirmTitle:@"OK" confirm:nil cancel:nil];
		return;
	}
	struct utsname system;
	uname(&system);
	NSString *header = [NSString stringWithFormat:@"Tapbacks18 debug log, iOS %@, %s\n", [UIDevice currentDevice].systemVersion, system.machine];
	[UIPasteboard generalPasteboard].string = [header stringByAppendingString:log];
	[self presentAlertWithTitle:@"Copied" message:[NSString stringWithFormat:@"%lu KB of debug log copied to the clipboard.", (unsigned long)(log.length / 1024 + 1)] confirmTitle:@"OK" confirm:nil cancel:nil];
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
