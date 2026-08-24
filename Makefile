# Antigravity Golden Standard Makefile
# Targeted for Procursus/Rootless iOS 15+

TARGET := iphone:clang:13.2:14.0
ARCHS = arm64
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AGLocationPro
AGLocationPro_FILES = Tweak.x
AGLocationPro_CFLAGS = -fobjc-arc -Wno-overriding-option -Wno-deprecated-declarations
AGLocationPro_FRAMEWORKS = UIKit CoreLocation MapKit

include $(THEOS_MAKE_PATH)/tweak.mk
