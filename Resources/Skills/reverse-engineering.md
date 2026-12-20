---
name: reverse-engineering
description: Static analysis of ARM / Mach-O binaries: headers, imports, strings, Objective-C classes, entitlements and disassembly (otool, nm, class-dump, ldid, disassemble).
---
# Reverse engineering (static analysis only)

Work only on files in the workspace {{WORKSPACE}} (copy the target in with cp first). Never run the target program.
{{TOOLS}}

## Workflow
1. Identify: `file X`, `lipo -info X`. For a fat binary either pass arch (armv7, armv7s, arm64) to disassemble, or make a thin copy: `lipo X -thin armv7 -output X.armv7`.
2. Structure: `otool -hv X` (header), `otool -L X` (linked libraries), `size -m X` (segments), `ldid -e X` (entitlements). `otool -l X` lists load commands; `cryptid 1` in LC_ENCRYPTION_INFO means the code is encrypted and nothing below works until the user decrypts it. Say so and stop.
3. Names: `nm -n X` (symbols by address), `nm -u X` (imports: what the program calls). Strings: `strings -a X`; add `-t x` for file offsets (use `-o` if `-t` is rejected).
4. Objective-C: `class-dump X` (or classdump-dyld) lists classes and methods. `otool -ov X` is the raw metadata. Selector and class names tell you the intent faster than disassembly, so read them first.
5. Disassemble with the disassemble tool (if it is not in your tool list, use `otool -arch armv7 -tV -p _symbol X`, which starts at the symbol and keeps going, so only the first lines help):
   - By name: filepath=X, symbol=main. By address: filepath=X, address=0x2f50. Addresses are virtual addresses, the same ones nm and otool print.
   - Thumb and ARM are detected from the symbol table. Branch and call targets that are symbols are named. A `[more: ...]` line tells you how to continue.
   - Start with 40 instructions. Raise count only when you need more (max 200).
   - Stripped binary (no symbols): find function starts with otool -tV or from strings and Objective-C method lists, then pass the address. If the output looks like nonsense, try mode=thumb or mode=arm.
   - Raw file (not Mach-O): address is a file offset, mode must be arm, thumb or arm64, and base is the load address.
6. Write findings to re-notes.md in the workspace (addresses, names, what each function does) so they survive when old messages are trimmed.
7. Report: what the program does, key functions with addresses, imports, interesting strings, entitlements.

## Notes
- To find names, strings and callers in source files or text dumps use searchText and findFiles (capped, skip build folders) instead of grep and find.
- If you need a decision from the user (which binary, which architecture), ask once with the askUser tool, with options.
- Keep the plan in the todos tool when the analysis has several steps.

## Limits (say so instead of guessing)
- Output is clipped. Ask for narrow ranges; "characters omitted" in the output means part is missing.
- Calls through the import stubs are not named (the indirect symbol table is not read); use `nm -u` and the stub order.
- No pipes or redirects, so you cannot grep a disassembly or save it to a file.
- No decompiler here. Pseudo-C needs Ghidra, which the user runs elsewhere.
- iOS 6 system libraries live inside the dyld shared cache, not as files. The user must extract them first (dyld_decache or similar).
- You cannot patch binaries (no hex-patch tool, no redirects).
