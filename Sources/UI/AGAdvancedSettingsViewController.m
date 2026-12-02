#import "AGAdvancedSettingsViewController.h"
#import "AGAgentSettingsViewController.h"
#import "AGChatLimitsViewController.h"
#import "AGRawJSONViewController.h"
#import "AGInfoCell.h"

// Every row on this screen, so sections can be rearranged by editing one table.
typedef enum { AGAdvRowGuardrails, AGAdvRowChatLimits, AGAdvRowRawJSON } AGAdvancedRow;

static NSArray *AGAdvancedLayout(void) {
	static NSArray *layout = nil;
	if (layout == nil) {
		#define SEC(t, ...) [NSDictionary dictionaryWithObjectsAndKeys:t, @"title", [NSArray arrayWithObjects:__VA_ARGS__, nil], @"rows", nil]
		#define ROW(r) [NSNumber numberWithInt:r]
		layout = [[NSArray alloc] initWithObjects:
			SEC(@"Agent", ROW(AGAdvRowGuardrails)),
			SEC(@"Chat",  ROW(AGAdvRowChatLimits)),
			SEC(@"Debug", ROW(AGAdvRowRawJSON)),
			nil];
		#undef SEC
		#undef ROW
	}
	return layout;
}

static AGAdvancedRow AGAdvRowAt(NSIndexPath *indexPath) {
	NSArray *rows = [[AGAdvancedLayout() objectAtIndex:(NSUInteger)indexPath.section] objectForKey:@"rows"];
	return (AGAdvancedRow)[[rows objectAtIndex:(NSUInteger)indexPath.row] intValue];
}

@implementation AGAdvancedSettingsViewController

- (id)init {
	self = [super initWithStyle:UITableViewStyleGrouped];
	if (self) self.title = @"Advanced";
	return self;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) self.tableView.rowHeight = 56.0f;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
	return (NSInteger)[AGAdvancedLayout() count];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
	return (NSInteger)[[[AGAdvancedLayout() objectAtIndex:(NSUInteger)section] objectForKey:@"rows"] count];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
	return [[AGAdvancedLayout() objectAtIndex:(NSUInteger)section] objectForKey:@"title"];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
	return (section == (NSInteger)[AGAdvancedLayout() count] - 1) ? @"The defaults work for most people. Nothing here needs to be changed to get started." : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	AGAdvancedRow row = AGAdvRowAt(indexPath);
	NSString *identifier = [NSString stringWithFormat:@"AdvRow%d", (int)row];
	AGInfoCell *cell = (AGInfoCell *)[tableView dequeueReusableCellWithIdentifier:identifier];
	if (cell == nil) cell = [[[AGInfoCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier] autorelease];
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	cell.selectionStyle = UITableViewCellSelectionStyleBlue;
	switch (row) {
		case AGAdvRowGuardrails:
			cell.textLabel.text = @"Guardrails & Workspace";
			cell.infoText = @"The workspace folder, request and command limits, background running, and the lists of allowed commands and blocked paths.";
			break;
		case AGAdvRowChatLimits:
			cell.textLabel.text = @"Chat History Limits";
			cell.infoText = @"How many messages are saved and loaded, and the token budget Token Saver works to.";
			break;
		case AGAdvRowRawJSON:
		default:
			cell.textLabel.text = @"Raw JSON Chat Debugger";
			cell.infoText = @"Shows the exact data sent to and received from the model. For troubleshooting.";
			break;
	}
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	UIViewController *controller = nil;
	switch (AGAdvRowAt(indexPath)) {
		case AGAdvRowGuardrails: controller = [[[AGAgentSettingsViewController alloc] init] autorelease]; break;
		case AGAdvRowChatLimits: controller = [[[AGChatLimitsViewController alloc] init] autorelease]; break;
		case AGAdvRowRawJSON:    controller = [[[AGRawJSONViewController alloc] init] autorelease]; break;
	}
	if (controller != nil) [self.navigationController pushViewController:controller animated:YES];
}

@end
