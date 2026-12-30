TARGET := iphone:clang:latest:14.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = SiriPlusCC

SiriPlusCC_FILES = SiriPlusCC.m
SiriPlusCC_INSTALL_PATH = /Library/ControlCenter/Bundles
SiriPlusCC_FRAMEWORKS = UIKit CoreGraphics
SiriPlusCC_PRIVATE_FRAMEWORKS = ControlCenterUIKit
SiriPlusCC_CFLAGS = -fobjc-arc
SiriPlusCC_LDFLAGS = -F$(THEOS)/lib/private-stubs

include $(THEOS_MAKE_PATH)/bundle.mk
