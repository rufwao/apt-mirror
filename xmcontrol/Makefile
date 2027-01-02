ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:16.0
THEOS_PACKAGE_SCHEME = rootless
include $(THEOS)/makefiles/common.mk
TWEAK_NAME = XMControl
XMControl_FILES = native/XMProbe.m native/XMShared.m core/xm_core.c
XMControl_CFLAGS = -fobjc-arc
XMControl_FRAMEWORKS = Foundation UIKit ExternalAccessory
include $(THEOS_MAKE_PATH)/tweak.mk
SUBPROJECTS += prefs module linkapp
include $(THEOS_MAKE_PATH)/aggregate.mk
