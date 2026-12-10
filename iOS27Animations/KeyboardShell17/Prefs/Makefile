TARGET := iphone:clang:latest:17.0
ARCHS = arm64 arm64e
include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = KeyboardShell17Prefs
KeyboardShell17Prefs_FILES = KS17RootListController.m
KeyboardShell17Prefs_CFLAGS = -fobjc-arc -fvisibility=hidden -Wall -Wextra -Werror -Wno-deprecated-declarations -fno-ptrauth-objc-class-ro -I../packaging/include
KeyboardShell17Prefs_FRAMEWORKS = UIKit Foundation CoreGraphics
KeyboardShell17Prefs_PRIVATE_FRAMEWORKS = Preferences
KeyboardShell17Prefs_INSTALL_PATH = /Library/PreferenceBundles

include $(THEOS_MAKE_PATH)/bundle.mk
