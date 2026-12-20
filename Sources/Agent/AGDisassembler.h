#import <Foundation/Foundation.h>

/// Built-in ARM / ARM64 disassembler for the `disassemble` tool, based on Capstone, linked INTO the app
/// (Vendor/capstone/lib/libcapstone.a), so users of the .deb need nothing installed. When the library
/// was not present at build time (no AG_HAVE_CAPSTONE), the tool does not exist: it is not in the
/// Settings list and not declared to the model.
///
/// Understands thin and fat Mach-O files (segments, symbol table, Thumb flags), so the model can ask
/// for "_main" or a virtual address instead of converting offsets and copying hex by hand. Any other
/// file is treated as raw bytes: `address` is then a file offset and `base` the load address.
@interface AGDisassembler : NSObject

+ (BOOL)isAvailable;

/// `canonicalPath` must already have passed AGGuardrails (the caller does that); `shownName` is only
/// used in the output. address/base accept "0x1f50" or decimal. mode: auto, arm, thumb, arm64.
/// arch picks a slice of a fat file: armv7, armv7s, arm64. Returns the listing or a line "Error: ...".
+ (NSString *)disassemblePath:(NSString *)canonicalPath shownName:(NSString *)shownName
					  symbol:(NSString *)symbol address:(NSString *)address count:(NSInteger)count
						mode:(NSString *)mode arch:(NSString *)arch base:(NSString *)base;

@end
