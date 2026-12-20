#import <Foundation/Foundation.h>

/// Whitespace-tolerant fallback for editFile. Small models often copy a block with the wrong
/// indentation (tabs shown as spaces, a different depth). When old_text is not found byte for byte,
/// this looks for the same lines ignoring leading/trailing space and runs of whitespace, and rewrites
/// new_text with the file's indentation. Whole lines only, so no half-edited lines. Foundation-only.
/// (The idea comes from Crush's edit tool; this is our own implementation.)
@interface AGEditSupport : NSObject

/// Returns the edited content, or nil when nothing was applied. `matchCount` is how many places
/// matched; nil is also returned when there are several and `replaceAll` is NO (matchCount > 1).
/// `firstLine` / `lastLine` (1-based) describe the first replaced block.
+ (NSString *)tolerantEditOfContent:(NSString *)content oldText:(NSString *)oldText newText:(NSString *)newText
						 replaceAll:(BOOL)replaceAll matchCount:(NSUInteger *)matchCount
						  firstLine:(NSUInteger *)firstLine lastLine:(NSUInteger *)lastLine;

@end
