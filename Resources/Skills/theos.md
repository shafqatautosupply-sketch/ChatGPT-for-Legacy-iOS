---
name: theos
description: Build software on this iPhone with Theos and clang: apps, tweaks, command-line tools, signing and .deb packaging.
---
# Building with Theos on this device

You run ON the device ({{OS}}, armv7, 32-bit). There is no cross-compiling and no PC.

## Environment (already set up, do not probe for it)
- Every command starts in the workspace {{WORKSPACE}}; relative paths start there.
- Theos is at {{THEOS}} and THEOS is already exported for every command. Environment variables cannot be read here (no env, printenv or $VAR). Use the paths in this guide and never search the filesystem for the toolchain.
- SDK to use: {{SDK}} (iOS {{SDK_VERSION}}). All SDKs: {{SDKS}}.
- {{TOOLS}}
- The Theos folders bin, makefiles, vendor, templates and sdks are read-only.

## Theos project (command-line tool, tweak or app)
Do not run nic.pl (it is interactive). Make a folder in the workspace, create the files with writeFile, then run `cd myproj && make package`. The .deb lands in packages/.

Makefile for a command-line tool:
    TARGET := iphone:clang:{{SDK_VERSION}}
    ARCHS = armv7
    include $(THEOS)/makefiles/common.mk
    TOOL_NAME = mytool
    mytool_FILES = main.m
    mytool_FRAMEWORKS = Foundation
    include $(THEOS_MAKE_PATH)/tool.mk

- Tweak: TWEAK_NAME = MyTweak, MyTweak_FILES = Tweak.xm (or a plain .m), include $(THEOS_MAKE_PATH)/tweak.mk, plus MyTweak.plist: { Filter = { Bundles = ( "com.apple.springboard" ); }; }. Logos files (.x, .xm) need perl: if perl is listed as not installed above, write plain Objective-C instead.
- App: APPLICATION_NAME = MyApp, MyApp_FILES = ..., MyApp_INFOPLIST = Info.plist, include $(THEOS_MAKE_PATH)/application.mk.
- A control file is required for packaging:
    Package: com.example.mytool
    Name: mytool
    Version: 0.0.1
    Architecture: iphoneos-arm
    Description: What it does
    Maintainer: you
    Section: Tweaks
    Depends: firmware (>= 6.0)

## One file without Theos
    clang -arch armv7 -isysroot {{SDK}} -miphoneos-version-min=6.0 -framework Foundation -o app main.m
    ldid -S app
Unsigned binaries do not run on a jailbroken device: always ldid -S.

## Rules
- make, python and rm ask the user for approval first. Wait for the answer; do not retry.
- A build can take minutes on this device. When the result says the command was moved to the background as job N, do NOT run it again: keep working, or check it with the jobs tool (action=output, job_id=N). You are told when it finishes.
- To look around the sources use listDirectory, findFiles and searchText: they are capped and skip build folders, unlike ls, find and grep.
- For a task with several steps, write the plan with the todos tool first and keep it up to date.
- No pipes, redirects or ; in commands. Use one command or `a && b`.
- When a build fails, read the END of the output (the error is last), fix the source or Makefile, and run it again. Do not edit Theos itself.
- Use only APIs that exist in iOS 6; newer ones fail to compile or crash.
- dpkg is not allowed, so you cannot install the .deb. Tell the user where it is (packages/).
