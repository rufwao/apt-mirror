include $(THEOS)/makefiles/common.mk
BUNDLE_NAME = XMControlPrefs
XMControlPrefs_FILES = XMRootListController.m ../native/XMShared.m
XMControlPrefs_CFLAGS = -fobjc-arc
XMControlPrefs_FRAMEWORKS = UIKit Foundation
XMControlPrefs_PRIVATE_FRAMEWORKS = Preferences
XMControlPrefs_LDFLAGS = -F$(CURDIR)/link
XMControlPrefs_INSTALL_PATH = /Library/PreferenceBundles
include $(THEOS_MAKE_PATH)/bundle.mk
