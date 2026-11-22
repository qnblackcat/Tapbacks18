TARGET = iphone:clang:16.5:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = Tapbacks18Prefs

# The tweak's version, from the control file
T18_VERSION := $(shell awk '/^Version:/ {print $$2}' ../control)

Tapbacks18Prefs_FILES = T18ListController.m T18RootListController.m T18ChatListController.m ../Source/ETChatPrefs.m ../Source/ETChatPrivacyPage.m ../Source/ETSettings.m ../Source/ETLog.m ../Source/ETGzip.m
Tapbacks18Prefs_INSTALL_PATH = /Library/PreferenceBundles
Tapbacks18Prefs_FRAMEWORKS = UIKit
Tapbacks18Prefs_LIBRARIES = z
Tapbacks18Prefs_PRIVATE_FRAMEWORKS = Preferences
Tapbacks18Prefs_CFLAGS = -fobjc-arc -DT18_VERSION=\"$(T18_VERSION)\"

include $(THEOS_MAKE_PATH)/bundle.mk

internal-stage::
	$(ECHO_NOTHING)mkdir -p $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences$(ECHO_END)
	$(ECHO_NOTHING)cp entry.plist $(THEOS_STAGING_DIR)/Library/PreferenceLoader/Preferences/Tapbacks18Prefs.plist$(ECHO_END)
