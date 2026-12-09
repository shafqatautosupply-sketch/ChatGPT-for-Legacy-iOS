#import "AGUsageViewController.h"
#import "AGUsageTracker.h"
#import "AGChatClient.h"

typedef enum { AGUsageSecRate, AGUsageSecLast, AGUsageSecTotals, AGUsageSecRecent, AGUsageSecReset, AGUsageSecCount } AGUsageSection;

@interface AGUsageViewController ()
@property (nonatomic, retain) NSDictionary *snapshot;
@property (nonatomic, retain) NSTimer *timer;
@end

@implementation AGUsageViewController
@synthesize snapshot = _snapshot;
@synthesize timer = _timer;

- (id)init {
	self = [super initWithStyle:UITableViewStyleGrouped];
	if (self) self.title = @"Token Usage";
	return self;
}

- (void)dealloc {
	[_timer invalidate];
	[_timer release]; [_snapshot release];
	[super dealloc];
}

- (void)refresh {
	self.snapshot = [AGUsageTracker snapshot];
	[self.tableView reloadData];
}

- (void)viewWillAppear:(BOOL)animated {
	[super viewWillAppear:animated];
	[self refresh];
	[self.timer invalidate];
	self.timer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(refresh) userInfo:nil repeats:YES];   // keeps the per-minute counter live
}

- (void)viewWillDisappear:(BOOL)animated {
	[super viewWillDisappear:animated];
	[self.timer invalidate];
	self.timer = nil;   // the timer retains us until then
}

static NSString *AGNum(id value) {
	static NSNumberFormatter *formatter = nil;
	if (formatter == nil) { formatter = [[NSNumberFormatter alloc] init]; [formatter setNumberStyle:NSNumberFormatterDecimalStyle]; }
	return [formatter stringFromNumber:([value isKindOfClass:[NSNumber class]] ? value : [NSNumber numberWithInt:0])];
}

- (NSArray *)rowsForSection:(NSInteger)section {   // each row: {title, value}
	NSDictionary *s = self.snapshot;
	#define ROWV(t, v) [NSArray arrayWithObjects:t, v, nil]
	switch (section) {
		case AGUsageSecRate:
			return [NSArray arrayWithObjects:
				ROWV(@"Requests, last 60 seconds", AGNum([s objectForKey:@"requestsLastMinute"])),
				ROWV(@"Requests, last 5 minutes", AGNum([s objectForKey:@"requestsLast5Minutes"])),
				ROWV(@"Highest in any 60 seconds", AGNum([s objectForKey:@"peakPerMinute"])),
				nil];
		case AGUsageSecLast: {
			NSDictionary *u = [AGChatClient lastUsage];
			if (u == nil) return [NSArray arrayWithObject:ROWV(@"No request yet", @"")];
			long long prompt = [[u objectForKey:@"prompt"] longLongValue], cached = [[u objectForKey:@"cached"] longLongValue];
			return [NSArray arrayWithObjects:
				ROWV(@"Input (prompt)", AGNum([u objectForKey:@"prompt"])),
				ROWV(@"  of which cached", AGNum([u objectForKey:@"cached"])),
				ROWV(@"  not cached", AGNum([NSNumber numberWithLongLong:MAX(0LL, prompt - cached)])),
				ROWV(@"Output", AGNum([u objectForKey:@"output"])),
				ROWV(@"Thinking", AGNum([u objectForKey:@"thoughts"])),
				nil];
		}
		case AGUsageSecTotals:
			return [NSArray arrayWithObjects:
				ROWV(@"Requests sent", AGNum([s objectForKey:@"requests"])),
				ROWV(@"Answers received", AGNum([s objectForKey:@"responses"])),
				ROWV(@"Rate limited (429)", AGNum([s objectForKey:@"rateLimited"])),
				ROWV(@"Failed attempts", AGNum([s objectForKey:@"failed"])),
				ROWV(@"Input (prompt)", AGNum([s objectForKey:@"prompt"])),
				ROWV(@"  of which cached", AGNum([s objectForKey:@"cached"])),
				ROWV(@"Output", AGNum([s objectForKey:@"output"])),
				ROWV(@"Thinking", AGNum([s objectForKey:@"thoughts"])),
				nil];
		case AGUsageSecRecent: {
			NSArray *recent = [s objectForKey:@"recent"];
			if ([recent count] == 0) return [NSArray arrayWithObject:ROWV(@"Nothing since the app started", @"")];
			NSDateFormatter *clock = [[[NSDateFormatter alloc] init] autorelease];
			[clock setDateFormat:@"HH:mm:ss"];
			NSMutableArray *rows = [NSMutableArray array];
			for (NSDictionary *r in recent) {
				[rows addObject:ROWV([clock stringFromDate:[r objectForKey:@"time"]],
					([NSString stringWithFormat:@"in %@ (%@ cached)  out %@", AGNum([r objectForKey:@"prompt"]), AGNum([r objectForKey:@"cached"]), AGNum([r objectForKey:@"output"])]))];
			}
			return rows;
		}
		default:
			return [NSArray arrayWithObject:ROWV(@"Reset counters", @"")];
	}
	#undef ROWV
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return AGUsageSecCount; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return (NSInteger)[[self rowsForSection:section] count]; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
	switch (section) {
		case AGUsageSecRate:   return @"Requests per minute";
		case AGUsageSecLast:   return @"Last request";
		case AGUsageSecTotals: {
			NSDate *since = [self.snapshot objectForKey:@"since"];
			NSDateFormatter *f = [[[NSDateFormatter alloc] init] autorelease];
			[f setDateStyle:NSDateFormatterMediumStyle]; [f setTimeStyle:NSDateFormatterShortStyle];
			return since != nil ? [NSString stringWithFormat:@"Totals since %@", [f stringFromDate:since]] : @"Totals";
		}
		case AGUsageSecRecent: return @"Recent requests";
		default: return nil;
	}
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
	if (section == AGUsageSecRate) return @"Counts every attempt sent to the model, including retries after a 429 or a server error, which is what a provider's per-minute limit counts.";
	if (section == AGUsageSecLast) return @"Token counts are the ones the API reports. Thinking tokens may already be part of the output on some providers.";
	return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	BOOL isReset = (indexPath.section == AGUsageSecReset);
	NSString *identifier = isReset ? @"UsageResetCell" : @"UsageValueCell";
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
	if (cell == nil) {
		cell = [[[UITableViewCell alloc] initWithStyle:(isReset ? UITableViewCellStyleDefault : UITableViewCellStyleValue1) reuseIdentifier:identifier] autorelease];
		cell.textLabel.font = [UIFont systemFontOfSize:15.0f];
		cell.detailTextLabel.font = [UIFont systemFontOfSize:15.0f];
		cell.textLabel.adjustsFontSizeToFitWidth = YES;
		cell.detailTextLabel.adjustsFontSizeToFitWidth = YES;
	}
	NSArray *row = [[self rowsForSection:indexPath.section] objectAtIndex:(NSUInteger)indexPath.row];
	cell.textLabel.text = [row objectAtIndex:0];
	cell.detailTextLabel.text = [row objectAtIndex:1];
	if (isReset) { cell.textLabel.textAlignment = NSTextAlignmentCenter; cell.textLabel.textColor = [UIColor redColor]; cell.selectionStyle = UITableViewCellSelectionStyleBlue; }
	else { cell.selectionStyle = UITableViewCellSelectionStyleNone; }
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	if (indexPath.section != AGUsageSecReset) return;
	[[[[UIAlertView alloc] initWithTitle:@"Reset counters?" message:@"Clears the totals and the per-minute counter. Your chats are not affected."
		delegate:self cancelButtonTitle:@"Cancel" otherButtonTitles:@"Reset", nil] autorelease] show];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
	if (buttonIndex == alertView.cancelButtonIndex) return;
	[AGUsageTracker reset];
	[self refresh];
}

@end
