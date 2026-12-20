#import <Foundation/Foundation.h>

/// Native listDirectory / findFiles / searchText tools. The commands the model had before (ls, find,
/// grep) go through the shell runner: no pipes, no way to cap the output, and every iOS binary behaves
/// a little differently. These return short, capped, predictable text.
///
/// The CALLER authorises the root path (AGGuardrails) and passes the canonical folder. Nothing here
/// follows symbolic links, skips hidden files and build folders by default, and gives up after a few
/// seconds so a huge folder cannot freeze the agent. Foundation-only.
@interface AGFileSearch : NSObject

+ (NSString *)listDirectory:(NSString *)root shownAs:(NSString *)shown depth:(NSInteger)depth includeHidden:(BOOL)includeHidden;

/// `pattern` is a glob: * (not across folders), ** (across folders), ?, [abc], {a,b}. Without a "/"
/// it is matched against the file name, with one against the path relative to `root`.
+ (NSString *)findFiles:(NSString *)root shownAs:(NSString *)shown pattern:(NSString *)pattern
		  includeHidden:(BOOL)includeHidden limit:(NSInteger)limit;

/// Searches text files under `root` (or the single file `root`). `include` is an optional glob that
/// file names must match. Output lines look like  path:line: text.
+ (NSString *)searchText:(NSString *)root shownAs:(NSString *)shown pattern:(NSString *)pattern include:(NSString *)include
				 literal:(BOOL)literal ignoreCase:(BOOL)ignoreCase includeHidden:(BOOL)includeHidden limit:(NSInteger)limit;

/// Glob to regular expression (exposed for tests). nil when the glob is empty.
+ (NSString *)regexForGlob:(NSString *)glob;

@end
