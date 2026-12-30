TARGET := iphone:clang:latest:14.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = SiriPlusPrefs

SiriPlusPrefs_FILES = $(shell find Sources/SiriPlusPrefs -name '*.swift') $(shell find Sources/SiriPlusPrefsC -name '*.m')
SiriPlusPrefs_INSTALL_PATH = /Library/PreferenceBundles
SiriPlusPrefs_FRAMEWORKS = UIKit SwiftUI Combine
SiriPlusPrefs_EXTRA_FRAMEWORKS = Comet
SiriPlusPrefs_LIBRARIES = MobileGestalt
SiriPlusPrefs_CFLAGS = -fobjc-arc -ISources/SiriPlusPrefsC
SiriPlusPrefs_LDFLAGS = -L$(THEOS)/lib/private-stubs
SiriPlusPrefs_SWIFTFLAGS = -import-objc-header Sources/SiriPlusPrefsC/ObjCBridge.h

include $(THEOS_MAKE_PATH)/bundle.mk
