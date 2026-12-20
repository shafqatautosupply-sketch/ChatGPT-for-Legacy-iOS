#import "AGDisassembler.h"
#include <string.h>
#include <stdlib.h>
#include <stdint.h>
#include <ctype.h>
#if defined(AG_HAVE_CAPSTONE)
#include <capstone/capstone.h>
#endif

static const NSInteger AGDefaultInstructions = 40;
static const NSInteger AGMaxInstructions = 200;

#pragma mark - Mach-O reading (plain C, bounds-checked)

enum { AGLCSegment = 0x1, AGLCSymtab = 0x2, AGLCSegment64 = 0x19 };
#define AG_MAX_SEGMENTS 40

typedef struct { uint64_t vmaddr, filesize, fileoff; } AGSegment;

typedef struct {
	const uint8_t *base;        // start of the slice
	size_t size;                // bytes in the slice
	int is64;
	uint32_t cputype, cpusubtype;
	AGSegment segments[AG_MAX_SEGMENTS];
	int segmentCount;
	uint32_t symoff, nsyms, stroff, strsize;
} AGImage;

static uint32_t AGRead32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }       // Mach-O for ARM is little endian
static uint64_t AGRead64(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return v; }
static uint32_t AGReadBE32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3]; }

static NSString *AGArchName(uint32_t cputype, uint32_t subtype) {
	subtype &= 0x00ffffff;
	if (cputype == 12) {
		switch (subtype) { case 6: return @"armv6"; case 9: return @"armv7"; case 11: return @"armv7s"; case 12: return @"armv7k"; default: return @"arm"; }
	}
	if (cputype == 0x0100000c) return @"arm64";
	return [NSString stringWithFormat:@"cpu %u", cputype];
}

/// YES = it is a Mach-O and `img` is filled in. NO = not a Mach-O (*error stays nil) or unusable (*error set).
static BOOL AGParseMachO(const uint8_t *file, size_t fileSize, NSString *wantedArch, AGImage *img, NSString **error) {
	memset(img, 0, sizeof(*img));
	if (fileSize < 28) return NO;
	const uint8_t *slice = file;
	size_t sliceSize = fileSize;

	if (AGReadBE32(file) == 0xcafebabeU) {   // fat: big-endian table of slices
		uint32_t count = AGReadBE32(file + 4);
		if (count == 0 || count > 16 || 8 + (size_t)count * 20 > fileSize) { *error = @"Error: damaged fat header."; return NO; }
		NSMutableArray *found = [NSMutableArray array];
		BOOL picked = NO;
		for (uint32_t i = 0; i < count; i++) {
			const uint8_t *entry = file + 8 + (size_t)i * 20;
			uint32_t cpu = AGReadBE32(entry), sub = AGReadBE32(entry + 4), offset = AGReadBE32(entry + 8), size = AGReadBE32(entry + 12);
			NSString *name = AGArchName(cpu, sub);
			[found addObject:name];
			BOOL wanted = ([wantedArch length] == 0) ? !picked : [name isEqualToString:wantedArch];
			if (wanted && !picked && (size_t)offset < fileSize && (size_t)size <= fileSize - offset) {
				slice = file + offset; sliceSize = size; picked = YES;
			}
		}
		if (!picked) { *error = [NSString stringWithFormat:@"Error: no '%@' slice in this fat file. Slices: %@.", wantedArch, [found componentsJoinedByString:@", "]]; return NO; }
		if (sliceSize < 28) { *error = @"Error: damaged fat slice."; return NO; }
	}

	uint32_t magic = AGRead32(slice);
	if (magic != 0xfeedfaceU && magic != 0xfeedfacfU) return NO;
	img->base = slice; img->size = sliceSize; img->is64 = (magic == 0xfeedfacfU);
	img->cputype = AGRead32(slice + 4); img->cpusubtype = AGRead32(slice + 8);
	uint32_t ncmds = AGRead32(slice + 16);
	size_t pos = img->is64 ? 32 : 28;

	for (uint32_t i = 0; i < ncmds && i < 4096; i++) {
		if (pos + 8 > sliceSize) break;
		uint32_t cmd = AGRead32(slice + pos), cmdsize = AGRead32(slice + pos + 4);
		if (cmdsize < 8 || pos + cmdsize > sliceSize) break;
		if (cmd == AGLCSegment && cmdsize >= 56 && img->segmentCount < AG_MAX_SEGMENTS) {
			AGSegment *s = &img->segments[img->segmentCount++];
			s->vmaddr = AGRead32(slice + pos + 24); s->fileoff = AGRead32(slice + pos + 32); s->filesize = AGRead32(slice + pos + 36);
		} else if (cmd == AGLCSegment64 && cmdsize >= 72 && img->segmentCount < AG_MAX_SEGMENTS) {
			AGSegment *s = &img->segments[img->segmentCount++];
			s->vmaddr = AGRead64(slice + pos + 24); s->fileoff = AGRead64(slice + pos + 40); s->filesize = AGRead64(slice + pos + 48);
		} else if (cmd == AGLCSymtab && cmdsize >= 24) {
			img->symoff = AGRead32(slice + pos + 8); img->nsyms = AGRead32(slice + pos + 12);
			img->stroff = AGRead32(slice + pos + 16); img->strsize = AGRead32(slice + pos + 20);
		}
		pos += cmdsize;
	}
	return YES;
}

/// Virtual address -> file offset inside the slice, plus how many bytes are available from there.
static BOOL AGOffsetForAddress(const AGImage *img, uint64_t address, uint64_t *offset, uint64_t *available) {
	for (int i = 0; i < img->segmentCount; i++) {
		const AGSegment *s = &img->segments[i];
		if (address >= s->vmaddr && address - s->vmaddr < s->filesize) {
			uint64_t within = address - s->vmaddr, start = s->fileoff + within;
			if (start >= img->size) return NO;
			uint64_t room = s->filesize - within;
			if (room > img->size - start) room = img->size - start;
			*offset = start; *available = room;
			return YES;
		}
	}
	return NO;
}

/// Calls `visit` for every defined (non-debug) symbol: name, address, thumb flag.
typedef BOOL (^AGSymbolVisitor)(const char *name, uint64_t address, BOOL thumb);

static void AGEachSymbol(const AGImage *img, AGSymbolVisitor visit) {
	size_t entry = img->is64 ? 16 : 12;
	if (img->nsyms == 0 || img->symoff == 0 || img->stroff >= img->size) return;
	if ((uint64_t)img->symoff + (uint64_t)img->nsyms * entry > img->size) return;
	const char *strings = (const char *)img->base + img->stroff;
	uint32_t strSize = img->strsize;
	if ((uint64_t)img->stroff + strSize > img->size) strSize = (uint32_t)(img->size - img->stroff);
	for (uint32_t i = 0; i < img->nsyms; i++) {
		const uint8_t *nl = img->base + img->symoff + (size_t)i * entry;
		uint32_t strx = AGRead32(nl); uint8_t type = nl[4]; uint16_t desc; memcpy(&desc, nl + 6, 2);
		if ((type & 0xe0) != 0 || (type & 0x0e) != 0x0e || strx == 0 || strx >= strSize) continue;   // debug entries, undefined, no name
		uint64_t value = img->is64 ? AGRead64(nl + 8) : AGRead32(nl + 8);
		BOOL thumb = !img->is64 && (((desc & 0x0008) != 0) || (value & 1));
		if (!visit(strings + strx, value & ~(uint64_t)1, thumb)) return;
	}
}

#pragma mark - Small helpers

static BOOL AGParseNumber(NSString *text, uint64_t *out) {
	NSString *t = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([t length] == 0) return NO;
	const char *s = [t UTF8String];
	int base = 10;
	if (strncasecmp(s, "0x", 2) == 0) base = 16;
	else for (const char *c = s; *c; c++) if (isxdigit((unsigned char)*c) && !isdigit((unsigned char)*c)) base = 16;
	char *end = NULL;
	unsigned long long v = strtoull(s, &end, base);
	if (end == s || *end != '\0') return NO;
	*out = v;
	return YES;
}

@implementation AGDisassembler

#if defined(AG_HAVE_CAPSTONE)
+ (BOOL)isAvailable { return YES; }
#else
+ (BOOL)isAvailable { return NO; }
#endif

+ (NSString *)disassemblePath:(NSString *)path shownName:(NSString *)shownName
					   symbol:(NSString *)symbol address:(NSString *)addressText count:(NSInteger)count
						 mode:(NSString *)modeText arch:(NSString *)archText base:(NSString *)baseText {
#if !defined(AG_HAVE_CAPSTONE)
	return @"Error: this build of Agentic does not include the Capstone disassembler (see Vendor/capstone/README.md).";
#else
	if (count < 1) count = AGDefaultInstructions;
	if (count > AGMaxInstructions) count = AGMaxInstructions;
	NSString *mode = [[modeText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
	if ([mode length] == 0) mode = @"auto";
	if (![[NSArray arrayWithObjects:@"auto", @"arm", @"thumb", @"arm64", nil] containsObject:mode]) return @"Error: mode must be auto, arm, thumb or arm64.";

	// Mapped, so a big binary is not copied into memory (deprecated name, but present on iOS 6 and GNUstep).
	NSData *data = [NSData dataWithContentsOfMappedFile:path];
	if (data == nil) return [NSString stringWithFormat:@"Error: cannot read '%@'.", shownName];
	if ([data length] == 0) return [NSString stringWithFormat:@"Error: '%@' is empty.", shownName];

	AGImage img;
	NSString *parseError = nil;
	BOOL macho = AGParseMachO([data bytes], [data length], [archText lowercaseString], &img, &parseError);
	if (parseError != nil) return parseError;

	uint64_t address = 0, fileOffset = 0, available = 0, displayAddress = 0;
	BOOL haveAddress = ([addressText length] > 0);
	if (haveAddress && !AGParseNumber(addressText, &address)) return [NSString stringWithFormat:@"Error: address '%@' is not a number (use 0x... hex or decimal).", addressText];
	BOOL symbolThumb = NO, symbolFound = NO;
	NSString *symbolShown = nil;

	if (macho && [symbol length] > 0) {
		NSString *withUnderscore = [@"_" stringByAppendingString:symbol];
		__block uint64_t foundAddress = 0; __block BOOL foundThumb = NO, found = NO;
		AGEachSymbol(&img, ^BOOL(const char *name, uint64_t value, BOOL thumb) {
			if (strcmp(name, [symbol UTF8String]) == 0 || strcmp(name, [withUnderscore UTF8String]) == 0) {
				foundAddress = value; foundThumb = thumb; found = YES; return NO;
			}
			return YES;
		});
		if (!found) return [NSString stringWithFormat:@"Error: symbol '%@' not found (the binary may be stripped; use address instead).", symbol];
		address = foundAddress; haveAddress = YES; symbolThumb = foundThumb; symbolFound = YES; symbolShown = symbol;
	} else if (!macho && [symbol length] > 0) {
		return @"Error: symbol lookup needs a Mach-O file; this file is raw bytes, so give address (file offset) and mode.";
	}
	if (!haveAddress) return @"Error: give address (e.g. 0x2f50) or symbol (e.g. main).";

	// Where do the bytes live, and what address do we print?
	const uint8_t *code = NULL; size_t room = 0;
	if (macho) {
		BOOL odd = (address & 1) != 0;
		if (odd && [mode isEqualToString:@"auto"]) symbolThumb = YES;       // an odd address means Thumb on 32-bit ARM
		address &= ~(uint64_t)1;
		if (!AGOffsetForAddress(&img, address, &fileOffset, &available)) return [NSString stringWithFormat:@"Error: address 0x%llx is not inside any segment of the file.", (unsigned long long)address];
		code = img.base + fileOffset; room = (size_t)available; displayAddress = address;
	} else {
		uint64_t baseAddress = 0;
		if ([baseText length] > 0 && !AGParseNumber(baseText, &baseAddress)) return [NSString stringWithFormat:@"Error: base '%@' is not a number.", baseText];
		if (address >= [data length]) return [NSString stringWithFormat:@"Error: offset 0x%llx is past the end of the file (%lu bytes).", (unsigned long long)address, (unsigned long)[data length]];
		fileOffset = address;
		code = (const uint8_t *)[data bytes] + address; room = (size_t)([data length] - address); displayAddress = baseAddress + address;
	}
	size_t wanted = (size_t)count * 4;
	if (room > wanted) room = wanted;

	// Architecture and mode.
	cs_arch arch = CS_ARCH_ARM; cs_mode csMode = CS_MODE_ARM;
	NSString *modeShown = @"ARM";
	BOOL is64 = macho ? (img.cputype == 0x0100000c) : [mode isEqualToString:@"arm64"];
	if ([mode isEqualToString:@"arm64"] && macho && !is64) return @"Error: this file is 32-bit; use mode arm or thumb.";
	if (is64) { arch = CS_ARCH_ARM64; csMode = (cs_mode)0; modeShown = @"ARM64"; }
	else if ([mode isEqualToString:@"thumb"] || ([mode isEqualToString:@"auto"] && symbolThumb)) { csMode = CS_MODE_THUMB; modeShown = @"Thumb"; }

	csh handle;
	if (cs_open(arch, csMode, &handle) != CS_ERR_OK) return @"Error: could not start the Capstone disassembler.";
	cs_insn *insn = NULL;
	size_t n = cs_disasm(handle, code, room, displayAddress, (size_t)count, &insn);
	if (n == 0) {
		cs_close(&handle);
		return [NSString stringWithFormat:@"Error: no valid %@ instruction at 0x%llx. Try mode %@.", modeShown, (unsigned long long)displayAddress, [modeShown isEqualToString:@"Thumb"] ? @"arm" : @"thumb"];
	}

	NSMutableString *out = [NSMutableString string];
	NSString *archShown = macho ? AGArchName(img.cputype, img.cpusubtype) : @"raw bytes";
	[out appendFormat:@"[%@: %@, %@%@, 0x%llx (file offset 0x%llx), %lu instruction%s]\n", shownName, archShown, modeShown,
		symbolFound ? [NSString stringWithFormat:@", %@", symbolShown] : @"",
		(unsigned long long)displayAddress, (unsigned long long)fileOffset, (unsigned long)n, n == 1 ? "" : "s"];

	for (size_t i = 0; i < n; i++) {
		NSMutableString *bytes = [NSMutableString string];
		for (uint16_t b = 0; b < insn[i].size; b++) [bytes appendFormat:@"%02x", insn[i].bytes[b]];
		NSString *annotation = @"";
		const char *mn = insn[i].mnemonic;
		// Name the target of branches and calls when it is a symbol we know.
		if (macho && mn[0] == 'b' && strncmp(insn[i].op_str, "#0x", 3) == 0) {
			uint64_t target = strtoull(insn[i].op_str + 1, NULL, 16) & ~(uint64_t)1;
			__block const char *targetName = NULL;
			AGEachSymbol(&img, ^BOOL(const char *name, uint64_t value, BOOL thumb) {
				if (value == target) { targetName = name; return NO; }
				return YES;
			});
			if (targetName != NULL) annotation = [NSString stringWithFormat:@"   ; %s", targetName];
		}
		[out appendFormat:@"0x%08llx  %-8s  %s %s%@\n", (unsigned long long)insn[i].address, [bytes UTF8String], insn[i].mnemonic, insn[i].op_str, annotation];
	}
	if (n == (size_t)count) {
		uint64_t next = insn[n - 1].address + insn[n - 1].size;
		[out appendFormat:@"[more: continue with address=0x%llx%s%s]\n", (unsigned long long)(macho ? next : next - (displayAddress - fileOffset)),
			[modeShown isEqualToString:@"Thumb"] ? " mode=thumb" : "", macho ? "" : " (a file offset)"];
	}
	cs_free(insn, n);
	cs_close(&handle);
	return out;
#endif
}

@end
