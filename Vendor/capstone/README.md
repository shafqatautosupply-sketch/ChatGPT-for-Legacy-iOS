# Capstone (optional, linked into the app)

Agentic can disassemble ARM / Thumb / ARM64 code for the model (the `disassemble` tool). The
disassembler is Capstone, linked statically into the app, so people who install the .deb need
nothing extra. It is optional at build time: without `lib/libcapstone.a` the app builds the same
and the tool simply does not exist.

To enable it, build the library once on the phone (Theos + iOS 6.1 SDK, like the curl libraries):

    sh Tools/build-capstone.sh

That fills this folder with `include/capstone/*.h` and `lib/libcapstone.a` (armv7, ARM and AArch64
only). The next `make package` picks it up automatically. Capstone is BSD licensed.
