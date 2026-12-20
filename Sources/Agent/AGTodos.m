#import "AGTodos.h"

static const NSUInteger AGMaxTodos = 25;
static const NSUInteger AGMaxTodoChars = 160;

static NSArray *g_items = nil;   // of {content, status}; guarded by @synchronized(AGTodos class)

@implementation AGTodos

+ (NSString *)format:(NSArray *)items {
	NSMutableString *text = [NSMutableString string];
	for (NSDictionary *item in items) {
		NSString *status = [item objectForKey:@"status"];
		NSString *mark = [status isEqualToString:@"completed"] ? @"[x]" : ([status isEqualToString:@"in_progress"] ? @"[>]" : @"[ ]");
		[text appendFormat:@"%@ %@\n", mark, [item objectForKey:@"content"]];
	}
	return text;
}

+ (NSString *)updateWithItems:(id)items {
	if (![items isKindOfClass:[NSArray class]]) return @"Error: 'todos' must be an array of {content, status} objects.";
	if ([items count] > AGMaxTodos) return [NSString stringWithFormat:@"Error: at most %lu todos; merge or drop some.", (unsigned long)AGMaxTodos];
	NSSet *statuses = [NSSet setWithObjects:@"pending", @"in_progress", @"completed", nil];
	NSMutableArray *clean = [NSMutableArray array];
	NSUInteger done = 0, active = 0, pending = 0;
	for (id raw in items) {
		if (![raw isKindOfClass:[NSDictionary class]]) return @"Error: every todo must be an object with 'content' and 'status'.";
		id content = [raw objectForKey:@"content"], status = [raw objectForKey:@"status"];
		if (![content isKindOfClass:[NSString class]] || [[content stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0) return @"Error: every todo needs non-empty 'content'.";
		if (![status isKindOfClass:[NSString class]] || ![statuses containsObject:status]) return @"Error: 'status' must be pending, in_progress or completed.";
		NSString *line = [[content stringByReplacingOccurrencesOfString:@"\n" withString:@" "] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		if ([line length] > AGMaxTodoChars) line = [[line substringToIndex:AGMaxTodoChars] stringByAppendingString:@"..."];
		[clean addObject:[NSDictionary dictionaryWithObjectsAndKeys:line, @"content", status, @"status", nil]];
		if ([status isEqualToString:@"completed"]) done++; else if ([status isEqualToString:@"in_progress"]) active++; else pending++;
	}
	@synchronized([AGTodos class]) {
		[g_items release];
		g_items = ([clean count] > 0) ? [clean copy] : nil;
	}
	if ([clean count] == 0) return @"Todo list cleared.";
	NSMutableString *out = [NSMutableString stringWithFormat:@"Todo list updated (%lu done, %lu in progress, %lu pending):\n%@",
		(unsigned long)done, (unsigned long)active, (unsigned long)pending, [self format:clean]];
	if (active > 1) [out appendString:@"Warning: more than one task is in_progress; work on one at a time.\n"];
	if (active == 0 && pending > 0) [out appendString:@"Note: no task is in_progress; mark the one you start now.\n"];
	return out;
}

+ (NSString *)currentList {
	NSArray *items;
	@synchronized([AGTodos class]) { items = [[g_items retain] autorelease]; }
	return ([items count] > 0) ? [self format:items] : nil;
}

+ (NSString *)promptSection {
	NSString *list = [self currentList];
	if (list == nil) return nil;
	return [NSString stringWithFormat:@"Your current todo list (keep it up to date with the todos tool):\n%@", list];
}

+ (void)reset {
	@synchronized([AGTodos class]) { [g_items release]; g_items = nil; }
}

@end
