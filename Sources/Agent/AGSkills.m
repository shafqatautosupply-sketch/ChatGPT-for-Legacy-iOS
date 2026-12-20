#import "AGSkills.h"
#import "AGGuardrails.h"

@implementation AGSkills

+ (NSString *)skillsDirectory {
	NSString *override = [[NSUserDefaults standardUserDefaults] stringForKey:@"agent_skills_dir"];
	if ([override hasPrefix:@"/"]) return override;
	return [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"Skills"];
}

#pragma mark - Parsing

/// Skill names become file names, so only lowercase letters, digits and '-' are valid (no path tricks).
static BOOL AGValidSkillName(NSString *name) {
	if ([name length] == 0 || [name length] > 40) return NO;
	for (NSUInteger i = 0; i < [name length]; i++) {
		unichar c = [name characterAtIndex:i];
		BOOL ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-';
		if (!ok) return NO;
	}
	return YES;
}

/// Splits "---\nkey: value\n---\nbody" into a header dictionary and the body.
static NSString *AGSplitSkill(NSString *text, NSMutableDictionary *header) {
	text = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
	if (![text hasPrefix:@"---\n"]) return text;
	NSRange close = [text rangeOfString:@"\n---\n" options:0 range:NSMakeRange(3, [text length] - 3)];
	if (close.location == NSNotFound) return text;
	NSString *head = (close.location > 4) ? [text substringWithRange:NSMakeRange(4, close.location - 4)] : @"";
	for (NSString *line in [head componentsSeparatedByString:@"\n"]) {
		NSRange colon = [line rangeOfString:@":"];
		if (colon.location == NSNotFound) continue;
		NSString *key = [[line substringToIndex:colon.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		NSString *value = [[line substringFromIndex:colon.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		if ([key length] > 0) [header setObject:value forKey:[key lowercaseString]];
	}
	return [text substringFromIndex:NSMaxRange(close)];
}

+ (NSString *)readSkillFile:(NSString *)name header:(NSMutableDictionary *)header {
	NSString *path = [[[self skillsDirectory] stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"md"];
	NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
	if (text == nil) return nil;
	return AGSplitSkill(text, header);
}

#pragma mark - Listing

+ (NSArray *)availableSkills {
	NSMutableArray *skills = [NSMutableArray array];
	NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[self skillsDirectory] error:nil];
	for (NSString *file in files) {
		if (![[file pathExtension] isEqualToString:@"md"]) continue;
		NSString *name = [file stringByDeletingPathExtension];
		if (!AGValidSkillName(name)) continue;
		NSMutableDictionary *header = [NSMutableDictionary dictionary];
		NSString *body = [self readSkillFile:name header:header];
		if (body == nil) continue;
		NSString *description = [header objectForKey:@"description"];
		if ([description length] == 0) description = @"(no description)";
		[skills addObject:[NSDictionary dictionaryWithObjectsAndKeys:name, @"name", description, @"description", nil]];
	}
	[skills sortUsingComparator:^NSComparisonResult(id a, id b) {
		return [[a objectForKey:@"name"] compare:[b objectForKey:@"name"]];
	}];
	return skills;
}

#pragma mark - Placeholders

+ (NSString *)toolSummary {
	NSMutableArray *found = [NSMutableArray array], *missing = [NSMutableArray array];
	NSArray *names = [NSArray arrayWithObjects:@"make", @"clang", @"ldid", @"dpkg-deb", @"perl", @"python3",
		@"otool", @"nm", @"strings", @"lipo", @"class-dump", @"jq", @"tar", @"xxd", nil];
	for (NSString *name in names) {
		NSString *path = [AGGuardrails resolveBinary:name];
		if (path != nil) [found addObject:[NSString stringWithFormat:@"%@ (%@)", name, path]];
		else [missing addObject:name];
	}
	NSMutableString *text = [NSMutableString stringWithFormat:@"Installed tools: %@.", [found count] > 0 ? [found componentsJoinedByString:@", "] : @"none"];
	if ([missing count] > 0) [text appendFormat:@" Not installed: %@.", [missing componentsJoinedByString:@", "]];
	return text;
}

+ (NSDictionary *)placeholderValues {
	NSString *theos = [AGGuardrails theosDirectory];
	NSString *sdkDir = [theos stringByAppendingPathComponent:@"sdks"];
	NSMutableArray *sdks = [NSMutableArray array];
	for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:sdkDir error:nil]) {
		if ([name hasSuffix:@".sdk"]) [sdks addObject:name];
	}
	[sdks sortUsingSelector:@selector(compare:)];
	// This device runs iOS 6: prefer a 6.x SDK, otherwise the last one listed.
	NSString *sdkName = [sdks lastObject];
	for (NSString *name in sdks) if ([name rangeOfString:@"6."].location != NSNotFound) sdkName = name;

	NSString *sdkPath = @"(no SDK found in the Theos sdks folder)";
	NSString *sdkVersion = @"6.1";
	if (sdkName != nil) {
		sdkPath = [sdkDir stringByAppendingPathComponent:sdkName];
		NSString *version = [sdkName stringByReplacingOccurrencesOfString:@"iPhoneOS" withString:@""];
		version = [version stringByReplacingOccurrencesOfString:@".sdk" withString:@""];
		if ([version length] > 0) sdkVersion = version;
	}
	return [NSDictionary dictionaryWithObjectsAndKeys:
		[[NSProcessInfo processInfo] operatingSystemVersionString], @"OS",
		[AGGuardrails workspaceDirectory], @"WORKSPACE",
		theos, @"THEOS",
		sdkPath, @"SDK",
		sdkVersion, @"SDK_VERSION",
		([sdks count] > 0 ? [sdks componentsJoinedByString:@", "] : @"none"), @"SDKS",
		[self toolSummary], @"TOOLS", nil];
}

#pragma mark - Loading

+ (NSString *)loadSkillNamed:(NSString *)requested {
	NSString *name = [[requested stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
	NSMutableArray *names = [NSMutableArray array];
	for (NSDictionary *skill in [self availableSkills]) [names addObject:[skill objectForKey:@"name"]];
	NSString *listing = ([names count] > 0) ? [names componentsJoinedByString:@", "] : @"none";

	if (!AGValidSkillName(name)) return [NSString stringWithFormat:@"Error: '%@' is not a skill name. Available skills: %@.", requested ?: @"", listing];
	NSMutableDictionary *header = [NSMutableDictionary dictionary];
	NSString *body = [self readSkillFile:name header:header];
	if (body == nil) return [NSString stringWithFormat:@"Error: unknown skill '%@'. Available skills: %@.", name, listing];

	NSDictionary *values = [self placeholderValues];
	NSMutableString *text = [NSMutableString stringWithString:body];
	for (NSString *key in values) {
		[text replaceOccurrencesOfString:[NSString stringWithFormat:@"{{%@}}", key] withString:[values objectForKey:key]
								 options:0 range:NSMakeRange(0, [text length])];
	}
	return [NSString stringWithFormat:@"[skill: %@]\n%@", name, text];
}

#pragma mark - System prompt

+ (NSString *)promptSection {
	NSArray *skills = [self availableSkills];
	if ([skills count] == 0) return nil;
	NSMutableString *text = [NSMutableString string];
	[text appendFormat:@"You work ON a jailbroken iPhone (%@), not on a PC. How-to guides called skills are built into the app. "
		@"BEFORE you build software or analyse a binary, call loadSkill with the matching name and follow it: it holds the exact paths and commands for this device, "
		@"so do not search the filesystem or probe environment variables yourself.\nSkills:\n", [[NSProcessInfo processInfo] operatingSystemVersionString]];
	for (NSDictionary *skill in skills) [text appendFormat:@"- %@: %@\n", [skill objectForKey:@"name"], [skill objectForKey:@"description"]];
	return text;
}

@end
