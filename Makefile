export THEOS_PACKAGE_SCHEME = rootless

TARGET := iphone:clang:16.5:14.0
ARCHS = arm64 arm64e
INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = SiriPlus

SiriPlus_FILES = $(shell find Sources/SiriPlus -name '*.swift') $(shell find Sources/SiriPlusC -name '*.m')
SiriPlus_SWIFTFLAGS = -ISources/SiriPlusC/include
SiriPlus_CFLAGS = -fobjc-arc -ISources/SiriPlusC/include
SiriPlus_FRAMEWORKS = UIKit Foundation Contacts EventKit
SiriPlus_PRIVATE_FRAMEWORKS = AssistantServices SAObjects
SiriPlus_LIBRARIES = MobileGestalt

SUBPROJECTS += SiriPlusPrefs SiriPlusCC

include $(THEOS_MAKE_PATH)/tweak.mk
include $(THEOS_MAKE_PATH)/aggregate.mk
