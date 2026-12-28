TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME ?= rootless
include $(THEOS)/makefiles/common.mk
TWEAK_NAME = SmoothX SmoothXThermal
SmoothXThermal_FILES = Thermal.x
SmoothXThermal_CFLAGS = -fobjc-arc
SmoothXThermal_FRAMEWORKS = Foundation IOKit
SmoothX_FILES = Tweak.x
SmoothX_CFLAGS = -fobjc-arc
SmoothX_FRAMEWORKS = UIKit QuartzCore IOKit MetalKit Metal CallKit
include $(THEOS_MAKE_PATH)/tweak.mk
SUBPROJECTS += Prefs
include $(THEOS_MAKE_PATH)/aggregate.mk
