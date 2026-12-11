TARGET=iphone:clang:16.5:15.0
INSTALL_TARGET_PROCESSES = Preferences MobileSMS imagent identityservicesd
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

# imagent: plain-text emoji tapback -> real tapback (+ payload logger); privacy switches (read / delivered / typing). No UIKit.
# ChatKit (MobileSMS & extensions): draws the emoji in the tapback platter.
# identityservicesd: experimental "supports-stick-moji-backs" capability (Settings → Tapbacks18, off by default).
TWEAK_NAME = Tapbacks18Daemon Tapbacks18UI Tapbacks18IDS

# In every dylib: logging and settings (ETLog's payload dump inflates gzip, hence libz). The parser needs ETUtil.
ET_COMMON_FILES = Source/ETLog.m Source/ETSettings.m Source/ETGzip.m
ET_PARSER_FILES = Source/ETUtil.m Source/ETTapbackParser.m

Tapbacks18IDS_FILES = Source/IDSHook.x $(ET_COMMON_FILES)
Tapbacks18IDS_FRAMEWORKS = Foundation
Tapbacks18IDS_LIBRARIES = z
Tapbacks18IDS_CFLAGS = -fobjc-arc

Tapbacks18Daemon_FILES = $(sort $(filter-out Source/IDSHook.x,$(wildcard Source/*Hook.x Source/*Hook.xm)) $(filter-out Source/ETAcknowledgment.m Source/ETChatPrivacyPage.m Source/ETEmojiSheet.m Source/ETColorTapback.m,$(wildcard Source/ET*.m)))
Tapbacks18Daemon_FRAMEWORKS = Foundation
Tapbacks18Daemon_LIBRARIES = z
Tapbacks18Daemon_CFLAGS = -fobjc-arc

Tapbacks18UI_FILES = $(sort $(wildcard Source/*UI.x Source/*Send.x) $(filter-out Source/ETNativeTapback.m Source/ETTapbackInterpreter.m,$(wildcard Source/ET*.m)))
Tapbacks18UI_FRAMEWORKS = UIKit
Tapbacks18UI_LIBRARIES = z
Tapbacks18UI_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += prefs
include $(THEOS_MAKE_PATH)/aggregate.mk
