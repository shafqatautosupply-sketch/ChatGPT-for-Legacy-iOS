#import "AGUsageTracker.h"

static NSString * const AGUsageTotalsKey = @"ag_usage_totals";
static const NSUInteger AGUsageMaxStamps = 1000;
static const NSUInteger AGUsageMaxRecent = 10;

static NSMutableArray *sStamps = nil;        // NSDate times of recent attempts, oldest first
static NSMutableArray *sRecent = nil;        // newest first
static NSMutableDictionary *sTotals = nil;   // persisted counters
static NSInteger sPeak = 0;

static NSMutableDictionary *AGTotals(void) {
	if (sTotals == nil) {
		NSDictionary *saved = [[NSUserDefaults standardUserDefaults] dictionaryForKey:AGUsageTotalsKey];
		sTotals = [[NSMutableDictionary alloc] initWithDictionary:saved ?: [NSDictionary dictionary]];
		if ([sTotals objectForKey:@"since"] == nil) [sTotals setObject:[NSDate date] forKey:@"since"];
	}
	return sTotals;
}

static void AGAdd(NSString *key, long long amount) {
	NSMutableDictionary *t = AGTotals();
	[t setObject:[NSNumber numberWithLongLong:[[t objectForKey:key] longLongValue] + amount] forKey:key];
}

static void AGSave(void) {
	[[NSUserDefaults standardUserDefaults] setObject:AGTotals() forKey:AGUsageTotalsKey];
}

static NSInteger AGCountSince(NSTimeInterval seconds) {
	NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-seconds];
	NSInteger n = 0;
	for (NSInteger i = (NSInteger)[sStamps count] - 1; i >= 0; i--) {
		if ([[sStamps objectAtIndex:(NSUInteger)i] compare:cutoff] == NSOrderedAscending) break;
		n++;
	}
	return n;
}

@implementation AGUsageTracker

+ (void)noteRequestSent {
	@synchronized (self) {
		if (sStamps == nil) sStamps = [[NSMutableArray alloc] init];
		[sStamps addObject:[NSDate date]];
		if ([sStamps count] > AGUsageMaxStamps) [sStamps removeObjectsInRange:NSMakeRange(0, [sStamps count] - AGUsageMaxStamps)];
		NSInteger inMinute = AGCountSince(60.0);
		if (inMinute > sPeak) sPeak = inMinute;
		AGAdd(@"requests", 1);
		AGSave();
	}
}

+ (void)noteAttemptFinishedWithStatus:(NSInteger)status {
	@synchronized (self) {
		if (status == 429) AGAdd(@"rateLimited", 1);
		if (status == 0 || status >= 400) AGAdd(@"failed", 1);
		AGSave();
	}
}

+ (void)noteUsage:(NSDictionary *)usage {
	if (![usage isKindOfClass:[NSDictionary class]]) return;
	@synchronized (self) {
		long long prompt = [[usage objectForKey:@"prompt"] longLongValue], cached = [[usage objectForKey:@"cached"] longLongValue];
		long long output = [[usage objectForKey:@"output"] longLongValue], thoughts = [[usage objectForKey:@"thoughts"] longLongValue];
		AGAdd(@"responses", 1); AGAdd(@"prompt", prompt); AGAdd(@"cached", cached); AGAdd(@"output", output); AGAdd(@"thoughts", thoughts);
		AGSave();
		if (sRecent == nil) sRecent = [[NSMutableArray alloc] init];
		[sRecent insertObject:[NSDictionary dictionaryWithObjectsAndKeys:[NSDate date], @"time",
			[NSNumber numberWithLongLong:prompt], @"prompt", [NSNumber numberWithLongLong:cached], @"cached",
			[NSNumber numberWithLongLong:output], @"output", [NSNumber numberWithLongLong:thoughts], @"thoughts", nil] atIndex:0];
		while ([sRecent count] > AGUsageMaxRecent) [sRecent removeLastObject];
	}
}

+ (NSDictionary *)snapshot {
	@synchronized (self) {
		NSMutableDictionary *t = AGTotals();
		NSMutableDictionary *out = [NSMutableDictionary dictionaryWithDictionary:t];
		[out setObject:[NSNumber numberWithInteger:AGCountSince(60.0)] forKey:@"requestsLastMinute"];
		[out setObject:[NSNumber numberWithInteger:AGCountSince(300.0)] forKey:@"requestsLast5Minutes"];
		[out setObject:[NSNumber numberWithInteger:sPeak] forKey:@"peakPerMinute"];
		[out setObject:[NSArray arrayWithArray:sRecent ?: [NSArray array]] forKey:@"recent"];
		return out;
	}
}

+ (void)reset {
	@synchronized (self) {
		[sStamps removeAllObjects]; [sRecent removeAllObjects]; sPeak = 0;
		[sTotals release]; sTotals = nil;
		[[NSUserDefaults standardUserDefaults] removeObjectForKey:AGUsageTotalsKey];
		AGTotals();
		AGSave();
	}
}

@end
