#import "AGJobs.h"
#import "AGShellRunner.h"
#include <Block.h>

static const NSUInteger AGMaxRunningJobs = 4;
static const NSUInteger AGMaxKeptJobs = 20;
static const NSUInteger AGLiveKeep = 196608;      // bytes of live output kept per job (the newest)
static const NSUInteger AGLiveCap = 262144;
static const NSTimeInterval AGBackgroundProbe = 2.0;

@interface AGJob : NSObject {
	NSMutableData *_live;
	NSUInteger _identifier;
	NSString *_command;
	NSString *_workspace;
	NSTimeInterval _hardTimeout, _started, _finishedAt;
	BOOL _done, _killRequested, _reported;
	NSString *_finalOutput;
	unsigned long long _liveTotal;
}
@property (nonatomic, assign) NSUInteger identifier;
@property (nonatomic, copy) NSString *command;
@property (nonatomic, copy) NSString *workspace;
@property (nonatomic, assign) NSTimeInterval hardTimeout;
@property (nonatomic, assign) NSTimeInterval started;
@property (nonatomic, assign) NSTimeInterval finishedAt;
@property (nonatomic, assign) BOOL done;
@property (nonatomic, assign) BOOL killRequested;
@property (nonatomic, assign) BOOL reported;          // the model has been told the result
@property (nonatomic, copy) NSString *finalOutput;
@property (nonatomic, assign) unsigned long long liveTotal;
- (void)appendLive:(const char *)bytes length:(size_t)length;
- (NSString *)liveTail:(NSUInteger)chars;
- (BOOL)isDone;
- (BOOL)wantsKill;
@end

@implementation AGJob
@synthesize identifier = _identifier, command = _command, workspace = _workspace, hardTimeout = _hardTimeout, started = _started;
@synthesize finishedAt = _finishedAt, done = _done, killRequested = _killRequested, reported = _reported, finalOutput = _finalOutput, liveTotal = _liveTotal;

- (id)init { self = [super init]; if (self) _live = [[NSMutableData alloc] init]; return self; }
- (void)dealloc { [_live release]; [_command release]; [_workspace release]; [_finalOutput release]; [super dealloc]; }

- (void)appendLive:(const char *)bytes length:(size_t)length {
	@synchronized(self) {
		[_live appendBytes:bytes length:length];
		_liveTotal += length;
		if ([_live length] > AGLiveCap) [_live replaceBytesInRange:NSMakeRange(0, [_live length] - AGLiveKeep) withBytes:NULL length:0];
	}
}

- (NSString *)liveTail:(NSUInteger)chars {
	NSData *copy;
	@synchronized(self) { copy = [NSData dataWithData:_live]; }
	NSString *text = [[[NSString alloc] initWithData:copy encoding:NSUTF8StringEncoding] autorelease];
	if (text == nil) text = [[[NSString alloc] initWithData:copy encoding:NSISOLatin1StringEncoding] autorelease];
	if (text == nil) return @"";
	if ([text length] > chars) text = [@"[...]\n" stringByAppendingString:[text substringFromIndex:[text length] - chars]];
	return text;
}

- (BOOL)isDone { @synchronized(self) { return _done; } }
- (BOOL)wantsKill { @synchronized(self) { return _killRequested; } }
@end

static NSMutableDictionary *g_jobs = nil;      // NSNumber id -> AGJob, guarded by @synchronized([AGJobs class])
static NSUInteger g_nextID = 1;

@implementation AGJobs

#pragma mark - Settings

+ (BOOL)autoBackgroundEnabled {
	id value = [[NSUserDefaults standardUserDefaults] objectForKey:@"agent_auto_background"];
	return ([value respondsToSelector:@selector(boolValue)]) ? [value boolValue] : YES;
}

+ (NSTimeInterval)foregroundSeconds {
	id value = [[NSUserDefaults standardUserDefaults] objectForKey:@"agent_command_timeout"];
	NSTimeInterval t = (value != nil) ? [value doubleValue] : 120.0;
	if (t < 1.0) t = 120.0;
	if (t > 900.0) t = 900.0;
	return t;
}

+ (NSTimeInterval)jobMaxSeconds {
	id value = [[NSUserDefaults standardUserDefaults] objectForKey:@"agent_job_max_seconds"];
	NSTimeInterval t = [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : 1800.0;
	if (t < 60.0) t = 60.0;
	if (t > 7200.0) t = 7200.0;
	return t;
}

#pragma mark - Registry

+ (NSMutableDictionary *)registry {
	@synchronized([AGJobs class]) { if (g_jobs == nil) g_jobs = [[NSMutableDictionary alloc] init]; return g_jobs; }
}

+ (NSArray *)allJobsSorted {
	NSArray *jobs;
	@synchronized([AGJobs class]) { jobs = [[self registry] allValues]; }
	return [jobs sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
		return [(AGJob *)a identifier] < [(AGJob *)b identifier] ? NSOrderedAscending : NSOrderedDescending; }];
}

+ (void)registerJob:(AGJob *)job {
	@synchronized([AGJobs class]) {
		job.identifier = g_nextID++;
		[[self registry] setObject:job forKey:[NSNumber numberWithUnsignedInteger:job.identifier]];
	}
}

+ (void)unregisterJob:(AGJob *)job {
	@synchronized([AGJobs class]) { [[self registry] removeObjectForKey:[NSNumber numberWithUnsignedInteger:job.identifier]]; }
}

+ (AGJob *)jobWithID:(NSInteger)ident {
	@synchronized([AGJobs class]) { return [[self registry] objectForKey:[NSNumber numberWithInteger:ident]]; }
}

+ (NSUInteger)runningCount {
	NSUInteger n = 0;
	for (AGJob *job in [self allJobsSorted]) if (![job isDone]) n++;
	return n;
}

/// Keeps the newest finished jobs (reported ones go first) so memory stays bounded.
+ (void)pruneFinished {
	@synchronized([AGJobs class]) {
		NSMutableArray *finished = [NSMutableArray array];
		for (AGJob *job in [self allJobsSorted]) if ([job isDone]) [finished addObject:job];
		while ([finished count] > AGMaxKeptJobs) {
			AGJob *oldest = [finished objectAtIndex:0];
			[[self registry] removeObjectForKey:[NSNumber numberWithUnsignedInteger:oldest.identifier]];
			[finished removeObjectAtIndex:0];
		}
	}
}

#pragma mark - Running

+ (void)threadMain:(AGJob *)job {
	@autoreleasepool {
		NSMutableDictionary *threadInfo = [[NSThread currentThread] threadDictionary];
		[threadInfo setObject:[NSNumber numberWithDouble:job.hardTimeout] forKey:AGShellRunnerTimeoutKey];
		// A pointer in an NSValue, not the block itself: blocks are not always Objective-C objects.
		void (^sink)(const char *, size_t) = Block_copy(^(const char *bytes, size_t length) { [job appendLive:bytes length:length]; });
		[threadInfo setObject:[NSValue valueWithPointer:sink] forKey:AGShellRunnerOutputSinkKey];
		NSString *result = [AGShellRunner runCommandLine:job.command workspace:job.workspace isCancelled:^BOOL{ return [job wantsKill]; }];
		[threadInfo removeObjectForKey:AGShellRunnerOutputSinkKey];
		Block_release(sink);
		@synchronized(job) {
			job.finalOutput = result;
			job.finishedAt = [NSDate timeIntervalSinceReferenceDate];
			job.done = YES;
		}
	}
}

+ (NSString *)statusWord:(AGJob *)job {
	if (![job isDone]) return @"running";
	NSString *out = job.finalOutput ?: @"";
	if ([job wantsKill] && [out rangeOfString:@"[cancelled]"].location != NSNotFound) return @"killed";
	if ([out rangeOfString:@"[timed out after"].location != NSNotFound) return @"timed out";
	if ([out rangeOfString:@"[GUARDRAIL"].location != NSNotFound && [out length] < 600) return @"blocked";
	if ([out rangeOfString:@"[exit code "].location != NSNotFound) return @"failed";
	return @"finished OK";
}

+ (NSString *)age:(AGJob *)job {
	NSTimeInterval end = [job isDone] ? job.finishedAt : [NSDate timeIntervalSinceReferenceDate];
	return [NSString stringWithFormat:@"%.0fs", MAX(0.0, end - job.started)];
}

+ (NSString *)shortCommand:(NSString *)command {
	return ([command length] > 80) ? [[command substringToIndex:80] stringByAppendingString:@"..."] : command;
}

+ (NSString *)runCommandLine:(NSString *)line workspace:(NSString *)workspace waitSeconds:(NSTimeInterval)waitSeconds
				  background:(BOOL)background isCancelled:(BOOL (^)(void))cancelled {
	if ([self runningCount] >= AGMaxRunningJobs) {
		return [NSString stringWithFormat:@"Error: %lu jobs are already running. Wait for one to finish or stop one with the jobs tool (action=kill).", (unsigned long)AGMaxRunningJobs];
	}
	AGJob *job = [[[AGJob alloc] init] autorelease];
	job.command = line; job.workspace = workspace; job.started = [NSDate timeIntervalSinceReferenceDate];
	job.hardTimeout = MAX([self jobMaxSeconds], waitSeconds);
	// A job only gets a number (and shows up in the jobs list) once it really is a background job:
	// right away for background=true, or when a normal command outlives its timeout. A quick
	// foreground command never appears there.
	if (background) [self registerJob:job];
	[NSThread detachNewThreadSelector:@selector(threadMain:) toTarget:self withObject:job];

	NSTimeInterval limit = background ? AGBackgroundProbe : waitSeconds;
	NSTimeInterval until = [NSDate timeIntervalSinceReferenceDate] + limit;
	BOOL wasCancelled = NO;
	while (![job isDone] && [NSDate timeIntervalSinceReferenceDate] < until) {
		if (cancelled != nil && cancelled()) { wasCancelled = YES; break; }
		[NSThread sleepForTimeInterval:0.05];
	}
	if (wasCancelled) {
		@synchronized(job) { job.killRequested = YES; }
		NSTimeInterval killBy = [NSDate timeIntervalSinceReferenceDate] + 5.0;
		while (![job isDone] && [NSDate timeIntervalSinceReferenceDate] < killBy) [NSThread sleepForTimeInterval:0.05];
		job.reported = YES;
		if (job.identifier != 0 && [job isDone]) [self unregisterJob:job];
		return [job isDone] ? job.finalOutput : @"[cancelled]";
	}
	if ([job isDone]) {
		job.reported = YES;
		if (job.identifier != 0) [self unregisterJob:job];   // finished within the probe: it was never a background job
		return job.finalOutput;
	}
	if (job.identifier == 0) [self registerJob:job];   // outlived the timeout: now it is one
	[self pruneFinished];

	NSString *partial = [job liveTail:1500];
	NSMutableString *note = [NSMutableString string];
	if ([partial length] > 0) [note appendFormat:@"%@\n", [partial stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
	if (background) {
		[note appendFormat:@"[started in the background as job %lu: %@]\n", (unsigned long)job.identifier, [self shortCommand:line]];
	} else {
		[note appendFormat:@"[still running after %.0fs, so it was moved to the background as job %lu: %@]\n", waitSeconds, (unsigned long)job.identifier, [self shortCommand:line]];
	}
	[note appendString:@"Keep working on something else. Check it with the jobs tool (action=output, job_id=N) or stop it (action=kill). You will be told here when it finishes. If a permission prompt is open on the phone, the job is waiting for the answer."];
	return note;
}

#pragma mark - jobs tool

+ (NSString *)jobsAction:(NSString *)action jobID:(NSInteger)jobID tailChars:(NSInteger)tailChars {
	NSString *what = [[action stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
	if ([what length] == 0) what = @"list";
	NSUInteger tail = (tailChars < 200) ? 4000 : (tailChars > 20000 ? 20000 : (NSUInteger)tailChars);

	if ([what isEqualToString:@"list"]) {
		NSArray *jobs = [self allJobsSorted];
		if ([jobs count] == 0) return @"No jobs.";
		NSMutableString *out = [NSMutableString string];
		for (AGJob *job in jobs) {
			[out appendFormat:@"job %lu [%@, %@] %@\n", (unsigned long)job.identifier, [self statusWord:job], [self age:job], [self shortCommand:job.command]];
			if ([job isDone]) job.reported = YES;
		}
		return out;
	}
	if (![what isEqualToString:@"output"] && ![what isEqualToString:@"kill"]) return @"Error: action must be list, output or kill.";
	AGJob *job = [self jobWithID:jobID];
	if (job == nil) return [NSString stringWithFormat:@"Error: there is no job %ld. Use action=list.", (long)jobID];

	if ([what isEqualToString:@"kill"]) {
		if ([job isDone]) { job.reported = YES; return [NSString stringWithFormat:@"Job %lu had already finished (%@).", (unsigned long)job.identifier, [self statusWord:job]]; }
		@synchronized(job) { job.killRequested = YES; }
		NSTimeInterval until = [NSDate timeIntervalSinceReferenceDate] + 6.0;
		while (![job isDone] && [NSDate timeIntervalSinceReferenceDate] < until) [NSThread sleepForTimeInterval:0.05];
		if (![job isDone]) return [NSString stringWithFormat:@"Job %lu was asked to stop but is still running; check again with action=list.", (unsigned long)job.identifier];
		job.reported = YES;
		return [NSString stringWithFormat:@"Job %lu stopped.", (unsigned long)job.identifier];
	}

	// output
	NSString *body;
	if ([job isDone]) {
		job.reported = YES;
		body = job.finalOutput ?: @"";
		if ([body length] > tail) body = [@"[...]\n" stringByAppendingString:[body substringFromIndex:[body length] - tail]];
	} else {
		body = [job liveTail:tail];
	}
	return [NSString stringWithFormat:@"[job %lu %@, %@, %llu bytes of output so far] %@\n%@", (unsigned long)job.identifier, [self statusWord:job], [self age:job],
		job.liveTotal, [self shortCommand:job.command], body];
}

+ (NSString *)takeFinishedNotice {
	NSMutableString *notice = nil;
	for (AGJob *job in [self allJobsSorted]) {
		if (![job isDone] || job.reported) continue;
		job.reported = YES;
		if (notice == nil) notice = [NSMutableString string];
		[notice appendFormat:@"[job %lu finished: %@ after %@: %@. Read it with the jobs tool, action=output, job_id=%lu.]\n",
			(unsigned long)job.identifier, [self statusWord:job], [self age:job], [self shortCommand:job.command], (unsigned long)job.identifier];
	}
	return notice;
}

+ (void)killAllAndWait {
	NSArray *jobs = [self allJobsSorted];
	for (AGJob *job in jobs) if (![job isDone]) { @synchronized(job) { job.killRequested = YES; } }
	NSTimeInterval until = [NSDate timeIntervalSinceReferenceDate] + 8.0;
	for (AGJob *job in jobs) while (![job isDone] && [NSDate timeIntervalSinceReferenceDate] < until) [NSThread sleepForTimeInterval:0.05];
	@synchronized([AGJobs class]) { [[self registry] removeAllObjects]; }
}

@end
