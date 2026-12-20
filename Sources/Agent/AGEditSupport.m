#import "AGEditSupport.h"

/// Trimmed, with every run of whitespace collapsed to one space.
static NSString *AGNormalizeLine(NSString *line) {
	NSCharacterSet *white = [NSCharacterSet whitespaceAndNewlineCharacterSet];
	NSMutableArray *words = [NSMutableArray array];
	for (NSString *word in [line componentsSeparatedByCharactersInSet:white]) if ([word length] > 0) [words addObject:word];
	return [words componentsJoinedByString:@" "];
}

static NSString *AGLeadingWhitespace(NSString *line) {
	NSUInteger i = 0;
	while (i < [line length]) {
		unichar c = [line characterAtIndex:i];
		if (c != ' ' && c != '\t') break;
		i++;
	}
	return [line substringToIndex:i];
}

static BOOL AGAllChars(NSString *s, unichar c) {
	if ([s length] == 0) return NO;
	for (NSUInteger i = 0; i < [s length]; i++) if ([s characterAtIndex:i] != c) return NO;
	return YES;
}

/// new_text lines, re-indented from the indentation old_text used to the one the file uses.
static NSArray *AGReindent(NSArray *newLines, NSString *oldIndent, NSString *fileIndent) {
	if ([oldIndent isEqualToString:fileIndent]) return newLines;
	NSMutableArray *out = [NSMutableArray array];
	BOOL spacesToTabs = AGAllChars(oldIndent, ' ') && AGAllChars(fileIndent, '\t');
	BOOL tabsToSpaces = AGAllChars(oldIndent, '\t') && AGAllChars(fileIndent, ' ');
	NSUInteger unit = 4;   // spaces per indent level when converting
	if (spacesToTabs && [oldIndent length] % [fileIndent length] == 0) unit = [oldIndent length] / [fileIndent length];
	if (tabsToSpaces && [fileIndent length] % [oldIndent length] == 0) unit = [fileIndent length] / [oldIndent length];

	for (NSString *line in newLines) {
		if ([[line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0) { [out addObject:line]; continue; }
		NSString *lead = AGLeadingWhitespace(line);
		NSString *rest = [line substringFromIndex:[lead length]];
		if (spacesToTabs && AGAllChars(lead, ' ')) {
			NSUInteger levels = [lead length] / unit, extra = [lead length] % unit;
			NSMutableString *indent = [NSMutableString string];
			for (NSUInteger i = 0; i < levels; i++) [indent appendString:@"\t"];
			for (NSUInteger i = 0; i < extra; i++) [indent appendString:@" "];
			[out addObject:[indent stringByAppendingString:rest]];
		} else if (tabsToSpaces && AGAllChars(lead, '\t')) {
			NSMutableString *indent = [NSMutableString string];
			for (NSUInteger i = 0; i < [lead length] * unit; i++) [indent appendString:@" "];
			[out addObject:[indent stringByAppendingString:rest]];
		} else if ([oldIndent length] > 0 && [line hasPrefix:oldIndent]) {
			[out addObject:[fileIndent stringByAppendingString:[line substringFromIndex:[oldIndent length]]]];
		} else if ([oldIndent length] == 0) {
			[out addObject:[fileIndent stringByAppendingString:line]];
		} else {
			[out addObject:line];
		}
	}
	return out;
}

@implementation AGEditSupport

+ (NSString *)tolerantEditOfContent:(NSString *)content oldText:(NSString *)oldText newText:(NSString *)newText
						 replaceAll:(BOOL)replaceAll matchCount:(NSUInteger *)matchCount
						  firstLine:(NSUInteger *)firstLine lastLine:(NSUInteger *)lastLine {
	if (matchCount) *matchCount = 0;
	NSArray *contentLines = [content componentsSeparatedByString:@"\n"];
	NSMutableArray *oldLines = [NSMutableArray arrayWithArray:[oldText componentsSeparatedByString:@"\n"]];
	// A trailing newline in old_text is not an extra line; leading and trailing blank lines do not anchor a match.
	while ([oldLines count] > 0 && [AGNormalizeLine([oldLines lastObject]) length] == 0) [oldLines removeLastObject];
	while ([oldLines count] > 0 && [AGNormalizeLine([oldLines objectAtIndex:0]) length] == 0) [oldLines removeObjectAtIndex:0];
	if ([oldLines count] == 0 || [oldLines count] > [contentLines count]) return nil;

	NSMutableArray *normOld = [NSMutableArray array];
	for (NSString *l in oldLines) [normOld addObject:AGNormalizeLine(l)];
	NSMutableArray *normContent = [NSMutableArray arrayWithCapacity:[contentLines count]];
	for (NSString *l in contentLines) [normContent addObject:AGNormalizeLine(l)];

	NSMutableArray *starts = [NSMutableArray array];
	NSUInteger m = [oldLines count];
	for (NSUInteger i = 0; i + m <= [contentLines count]; ) {
		BOOL same = YES;
		for (NSUInteger j = 0; j < m; j++) {
			if (![[normContent objectAtIndex:i + j] isEqualToString:[normOld objectAtIndex:j]]) { same = NO; break; }
		}
		if (same) { [starts addObject:[NSNumber numberWithUnsignedInteger:i]]; i += m; } else { i++; }
	}
	if (matchCount) *matchCount = [starts count];
	if ([starts count] == 0 || ([starts count] > 1 && !replaceAll)) return nil;

	NSString *oldIndent = AGLeadingWhitespace([oldLines objectAtIndex:0]);
	NSMutableArray *newLines = [NSMutableArray arrayWithArray:[newText componentsSeparatedByString:@"\n"]];
	if ([newLines count] > 1 && [[newLines lastObject] length] == 0) [newLines removeLastObject];   // trailing newline of new_text

	NSMutableArray *result = [NSMutableArray array];
	NSUInteger cursor = 0;
	for (NSNumber *startNumber in starts) {
		NSUInteger start = [startNumber unsignedIntegerValue];
		while (cursor < start) { [result addObject:[contentLines objectAtIndex:cursor]]; cursor++; }
		NSString *firstContentLine = [contentLines objectAtIndex:start];
		BOOL crlf = [firstContentLine hasSuffix:@"\r"];
		NSString *fileIndent = AGLeadingWhitespace(firstContentLine);
		for (NSString *line in AGReindent(newLines, oldIndent, fileIndent)) {
			NSString *clean = [line hasSuffix:@"\r"] ? [line substringToIndex:[line length] - 1] : line;
			[result addObject:crlf ? [clean stringByAppendingString:@"\r"] : clean];
		}
		cursor = start + m;
		if (startNumber == [starts objectAtIndex:0]) {
			if (firstLine) *firstLine = start + 1;
			if (lastLine) *lastLine = start + m;
		}
	}
	while (cursor < [contentLines count]) { [result addObject:[contentLines objectAtIndex:cursor]]; cursor++; }
	return [result componentsJoinedByString:@"\n"];
}

@end
