#import "AGFileSearch.h"
#include <sys/stat.h>
#include <string.h>

static const NSTimeInterval AGSearchSeconds = 8.0;
static const NSUInteger AGMaxVisited = 50000;
static const NSInteger AGDefaultLimit = 100;
static const NSInteger AGMaxLimit = 500;
static const off_t AGMaxSearchFileBytes = 2 * 1024 * 1024;
static const NSUInteger AGMaxShownLineChars = 200;
static const NSUInteger AGMaxLineForRegex = 4000;

/// Never searched or listed even with includeHidden: huge, generated, or private to the app.
static BOOL AGAlwaysSkipped(NSString *name) {
	static NSSet *skipped = nil;
	if (skipped == nil) skipped = [[NSSet alloc] initWithObjects:@".git", @".svn", @".hg", @".theos", @".agent-trash", @"node_modules", @"__pycache__", @"obj", nil];
	return [skipped containsObject:name];
}

typedef struct { BOOL isDir, isLink, isRegular; off_t size; } AGEntryInfo;

static BOOL AGInfo(NSString *path, AGEntryInfo *info) {
	struct stat st;
	if (lstat([path fileSystemRepresentation], &st) != 0) return NO;
	info->isLink = S_ISLNK(st.st_mode);
	info->isDir = S_ISDIR(st.st_mode);
	info->isRegular = S_ISREG(st.st_mode);
	info->size = st.st_size;
	return YES;
}

/// Calls `visit(relativePath, fullPath, info)` depth-first in name order; return NO to stop.
/// Symbolic links are reported (isLink) but never followed.
typedef BOOL (^AGVisit)(NSString *relative, NSString *full, AGEntryInfo info);

static BOOL AGWalk(NSString *root, NSString *relativeBase, NSInteger depthLeft, BOOL includeHidden, NSTimeInterval deadline, NSUInteger *visited, AGVisit visit) {
	NSArray *names = [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:nil] sortedArrayUsingSelector:@selector(compare:)];
	for (NSString *name in names) {
		// Drained per entry, so a big tree doesn't pile up temporaries until the tool returns.
		@autoreleasepool {
		if (!includeHidden && [name hasPrefix:@"."]) continue;
		if (AGAlwaysSkipped(name)) continue;
		if (++(*visited) > AGMaxVisited || [NSDate timeIntervalSinceReferenceDate] > deadline) return NO;
		NSString *full = [root stringByAppendingPathComponent:name];
		NSString *relative = ([relativeBase length] > 0) ? [relativeBase stringByAppendingPathComponent:name] : name;
		AGEntryInfo info;
		if (!AGInfo(full, &info)) continue;
		if (!visit(relative, full, info)) return NO;
		if (info.isDir && !info.isLink && depthLeft != 0) {
			if (!AGWalk(full, relative, depthLeft - 1, includeHidden, deadline, visited, visit)) return NO;
		}
		}
	}
	return YES;
}

static NSString *AGHumanSize(off_t bytes) {
	if (bytes < 1024) return [NSString stringWithFormat:@"%lld B", (long long)bytes];
	if (bytes < 1024 * 1024) return [NSString stringWithFormat:@"%.1f KB", bytes / 1024.0];
	return [NSString stringWithFormat:@"%.1f MB", bytes / 1048576.0];
}

static NSInteger AGClampLimit(NSInteger limit) { return (limit < 1) ? AGDefaultLimit : (limit > AGMaxLimit ? AGMaxLimit : limit); }

@implementation AGFileSearch

#pragma mark - Glob

+ (NSString *)regexForGlob:(NSString *)glob {
	if ([glob length] == 0) return nil;
	NSMutableString *re = [NSMutableString stringWithString:@"^"];
	BOOL inBraces = NO;
	NSUInteger n = [glob length];
	for (NSUInteger i = 0; i < n; i++) {
		unichar c = [glob characterAtIndex:i];
		if (c == '*') {
			if (i + 1 < n && [glob characterAtIndex:i + 1] == '*') {
				i++;
				if (i + 1 < n && [glob characterAtIndex:i + 1] == '/') { i++; [re appendString:@"(?:.*/)?"]; }
				else [re appendString:@".*"];
			} else [re appendString:@"[^/]*"];
		} else if (c == '?') {
			[re appendString:@"[^/]"];
		} else if (c == '[') {
			NSUInteger close = i + 1;
			while (close < n && [glob characterAtIndex:close] != ']') close++;
			if (close < n && close > i + 1) {
				NSString *set = [glob substringWithRange:NSMakeRange(i + 1, close - i - 1)];
				if ([set hasPrefix:@"!"]) set = [@"^" stringByAppendingString:[set substringFromIndex:1]];
				[re appendFormat:@"[%@]", [set stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]];
				i = close;
			} else [re appendString:@"\\["];
		} else if (c == '{') { inBraces = YES; [re appendString:@"(?:"]; }
		else if (c == '}' && inBraces) { inBraces = NO; [re appendString:@")"]; }
		else if (c == ',' && inBraces) { [re appendString:@"|"]; }
		else if (strchr("\\^$.|+()]}", (int)c) != NULL && c < 128) { [re appendFormat:@"\\%C", c]; }
		else { [re appendFormat:@"%C", c]; }
	}
	[re appendString:@"$"];
	return re;
}

+ (NSRegularExpression *)globExpression:(NSString *)glob {
	NSString *pattern = [self regexForGlob:glob];
	if (pattern == nil) return nil;
	return [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
}

static BOOL AGGlobMatches(NSRegularExpression *re, BOOL againstPath, NSString *relative) {
	NSString *subject = againstPath ? relative : [relative lastPathComponent];
	return [re numberOfMatchesInString:subject options:0 range:NSMakeRange(0, [subject length])] > 0;
}

#pragma mark - listDirectory

+ (NSString *)listDirectory:(NSString *)root shownAs:(NSString *)shown depth:(NSInteger)depth includeHidden:(BOOL)includeHidden {
	AGEntryInfo rootInfo;
	if (!AGInfo(root, &rootInfo)) return [NSString stringWithFormat:@"Error: '%@' does not exist.", shown];
	if (!rootInfo.isDir) return [NSString stringWithFormat:@"Error: '%@' is not a folder (use readFile).", shown];
	if (depth < 1) depth = 1;
	if (depth > 3) depth = 3;
	NSMutableString *out = [NSMutableString string];
	__block NSUInteger shownCount = 0, total = 0;
	NSUInteger limit = 200;
	NSUInteger visited = 0;
	BOOL finished = AGWalk(root, @"", depth - 1, includeHidden, [NSDate timeIntervalSinceReferenceDate] + AGSearchSeconds, &visited, ^BOOL(NSString *relative, NSString *full, AGEntryInfo info) {
		total++;
		if (shownCount < limit) {
			shownCount++;
			if (info.isLink) [out appendFormat:@"%@ -> (symbolic link)\n", relative];
			else if (info.isDir) [out appendFormat:@"%@/\n", relative];
			else [out appendFormat:@"%@  (%@)\n", relative, AGHumanSize(info.size)];
		}
		return YES;
	});
	NSMutableString *result = [NSMutableString stringWithFormat:@"[%@: %lu entr%@%@]\n", shown, (unsigned long)total, total == 1 ? @"y" : @"ies", includeHidden ? @"" : @", hidden files not shown"];
	[result appendString:out];
	if (total > shownCount) [result appendFormat:@"[%lu more not shown: list a subfolder]\n", (unsigned long)(total - shownCount)];
	if (!finished) [result appendString:@"[stopped early: the folder is very large; list a subfolder]\n"];
	if (total == 0) [result appendString:@"(empty)\n"];
	return result;
}

#pragma mark - findFiles

+ (NSString *)findFiles:(NSString *)root shownAs:(NSString *)shown pattern:(NSString *)pattern includeHidden:(BOOL)includeHidden limit:(NSInteger)limit {
	AGEntryInfo rootInfo;
	if (!AGInfo(root, &rootInfo) || !rootInfo.isDir) return [NSString stringWithFormat:@"Error: '%@' is not a folder.", shown];
	NSString *trimmed = [pattern stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	NSRegularExpression *re = [self globExpression:trimmed];
	if (re == nil) return @"Error: pattern is empty or not a valid glob (examples: *.m, src/**/*.h, Makefile).";
	BOOL againstPath = ([trimmed rangeOfString:@"/"].location != NSNotFound);
	limit = AGClampLimit(limit);

	NSMutableArray *found = [NSMutableArray array];
	__block NSUInteger matches = 0;
	NSUInteger visited = 0;
	BOOL finished = AGWalk(root, @"", -1, includeHidden, [NSDate timeIntervalSinceReferenceDate] + AGSearchSeconds, &visited, ^BOOL(NSString *relative, NSString *full, AGEntryInfo info) {
		if (info.isDir && !info.isLink) return YES;
		if (!AGGlobMatches(re, againstPath, relative)) return YES;
		matches++;
		if ((NSInteger)[found count] < limit) [found addObject:info.isLink ? [relative stringByAppendingString:@" (symbolic link)"] : relative];
		return YES;
	});
	if (matches == 0) return [NSString stringWithFormat:@"[no files match '%@' under %@%@]", trimmed, shown, finished ? @"" : @" (search stopped early: too big or too slow)"];
	NSMutableString *out = [NSMutableString stringWithFormat:@"[%lu file%@ match '%@' under %@]\n", (unsigned long)matches, matches == 1 ? @"" : @"s", trimmed, shown];
	[out appendString:[found componentsJoinedByString:@"\n"]];
	[out appendString:@"\n"];
	if (matches > [found count]) [out appendFormat:@"[%lu more not shown: narrow the pattern or the folder]\n", (unsigned long)(matches - [found count])];
	if (!finished) [out appendString:@"[search stopped early: too big or too slow; narrow the folder]\n"];
	return out;
}

#pragma mark - searchText

/// Plain text as a regular expression (our own, so it behaves the same on every Foundation).
static NSString *AGEscapedRegex(NSString *text) {
	NSMutableString *out = [NSMutableString string];
	for (NSUInteger i = 0; i < [text length]; i++) {
		unichar c = [text characterAtIndex:i];
		if (c < 128 && strchr("\\^$.|?*+()[]{}", (int)c) != NULL) [out appendFormat:@"\\%C", c]; else [out appendFormat:@"%C", c];
	}
	return out;
}

static NSString *AGShortLine(NSString *line) {
	NSString *t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([t length] > AGMaxShownLineChars) t = [[t substringToIndex:AGMaxShownLineChars] stringByAppendingString:@"..."];
	return t;
}

+ (NSString *)searchText:(NSString *)root shownAs:(NSString *)shown pattern:(NSString *)pattern include:(NSString *)include
				 literal:(BOOL)literal ignoreCase:(BOOL)ignoreCase includeHidden:(BOOL)includeHidden limit:(NSInteger)limit {
	if ([pattern length] == 0) return @"Error: pattern must not be empty.";
	AGEntryInfo rootInfo;
	if (!AGInfo(root, &rootInfo)) return [NSString stringWithFormat:@"Error: '%@' does not exist.", shown];
	NSString *source = literal ? AGEscapedRegex(pattern) : pattern;
	NSError *error = nil;
	NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:source options:(ignoreCase ? NSRegularExpressionCaseInsensitive : 0) error:&error];
	if (re == nil) return @"Error: invalid regular expression. Fix the pattern, or set literal_text=true to search for the text as typed.";
	NSString *includeTrimmed = [include stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	NSRegularExpression *includeRe = ([includeTrimmed length] > 0) ? [self globExpression:includeTrimmed] : nil;
	if ([includeTrimmed length] > 0 && includeRe == nil) return @"Error: include is not a valid glob (examples: *.m, src/**/*.h).";
	BOOL includeAgainstPath = ([includeTrimmed rangeOfString:@"/"].location != NSNotFound);
	limit = AGClampLimit(limit);

	NSMutableString *lines = [NSMutableString string];
	__block NSUInteger matchCount = 0, filesWithMatches = 0, filesSearched = 0, skippedBinary = 0;
	__block BOOL hitLimit = NO;

	// One file: returns NO to stop the whole search.
	BOOL (^searchFile)(NSString *, NSString *, off_t) = ^BOOL(NSString *relative, NSString *full, off_t size) {
		if (size > AGMaxSearchFileBytes) return YES;
		// Never map here: a live mapping pins the file's vnode, and iOS 6 on the 4S has only 1250 for the whole system.
		NSData *data = [NSData dataWithContentsOfFile:full options:0 error:NULL];
		if (data == nil || [data length] == 0) return YES;
		const char *bytes = [data bytes];
		size_t probe = MIN([data length], (NSUInteger)4000);
		if (memchr(bytes, 0, probe) != NULL) { skippedBinary++; return YES; }
		NSString *text = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
		if (text == nil) text = [[[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] autorelease];
		if (text == nil) return YES;
		filesSearched++;
		BOOL counted = NO;
		NSUInteger lineNumber = 0;
		for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
			lineNumber++;
			NSString *subject = ([line length] > AGMaxLineForRegex) ? [line substringToIndex:AGMaxLineForRegex] : line;
			if ([re firstMatchInString:subject options:0 range:NSMakeRange(0, [subject length])] == nil) continue;
			if (!counted) { counted = YES; filesWithMatches++; }
			matchCount++;
			if ((NSInteger)matchCount > limit) { hitLimit = YES; return NO; }
			[lines appendFormat:@"%@:%lu: %@\n", relative, (unsigned long)lineNumber, AGShortLine(line)];
		}
		return YES;
	};

	BOOL finished = YES;
	if (!rootInfo.isDir) {
		if (rootInfo.isRegular) searchFile(shown, root, rootInfo.size);
	} else {
		NSUInteger visited = 0;
		finished = AGWalk(root, @"", -1, includeHidden, [NSDate timeIntervalSinceReferenceDate] + AGSearchSeconds, &visited, ^BOOL(NSString *relative, NSString *full, AGEntryInfo info) {
			if (!info.isRegular || info.isLink) return YES;
			if (includeRe != nil && !AGGlobMatches(includeRe, includeAgainstPath, relative)) return YES;
			return searchFile(relative, full, info.size);
		});
		if (hitLimit) finished = YES;   // stopping at the limit is not a timeout
	}

	if (matchCount == 0) {
		return [NSString stringWithFormat:@"[no matches for '%@' in %lu file%@ under %@%@]", pattern, (unsigned long)filesSearched, filesSearched == 1 ? @"" : @"s", shown,
			finished ? @"" : @" (search stopped early: too big or too slow; narrow the folder)"];
	}
	NSUInteger shownMatches = hitLimit ? (NSUInteger)limit : matchCount;
	NSMutableString *out = [NSMutableString stringWithFormat:@"[%lu%@ match%@ in %lu file%@, %@]\n", (unsigned long)shownMatches, hitLimit ? @"+" : @"",
		shownMatches == 1 ? @"" : @"es", (unsigned long)filesWithMatches, filesWithMatches == 1 ? @"" : @"s", shown];
	[out appendString:lines];
	if (hitLimit) [out appendString:@"[limit reached: narrow the pattern, set include (e.g. *.m) or search a subfolder]\n"];
	if (!finished) [out appendString:@"[search stopped early: too big or too slow; narrow the folder]\n"];
	return out;
}

@end
