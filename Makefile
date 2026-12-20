# Agentic: AI coding agent for legacy iOS (iOS 6.1 SDK, armv7).
# Build:  make package      (or: make package install)

TARGET := iphone:clang:6.1
ARCHS = armv7

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = Agentic

Agentic_FILES = $(wildcard Sources/*/*.m)

Agentic_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
Agentic_CFLAGS = -Wno-error \
	-ISources/App -ISources/API -ISources/Agent -ISources/Model \
	-ISources/Storage -ISources/UI -ISources/Support -ISources/Web \
	-IVendor/curl/include
Agentic_LDFLAGS = \
	-Wl,-w \
	Vendor/curl/lib/libcurl.a \
	Vendor/curl/lib/libssl.a \
	Vendor/curl/lib/libcrypto.a \
	Vendor/curl/lib/libz.a
Agentic_INFOPLIST = Resources/Info.plist
Agentic_RESOURCE_DIRS = Resources

# Optional: the built-in disassembler (loadable by the model as the "disassemble" tool). It is linked in
# statically, so users of the .deb need nothing installed. Build the library once with Tools/build-capstone.sh.
ifneq ($(wildcard Vendor/capstone/lib/libcapstone.a),)
Agentic_CFLAGS += -DAG_HAVE_CAPSTONE=1 -IVendor/capstone/include
Agentic_LDFLAGS += Vendor/capstone/lib/libcapstone.a
endif

include $(THEOS_MAKE_PATH)/application.mk
