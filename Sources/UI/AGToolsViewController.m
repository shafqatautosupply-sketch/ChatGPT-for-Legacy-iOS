#import "AGToolsViewController.h"
#import "AGToolSettings.h"
#import "AGInfoCell.h"

static NSString * const AGGroupWorkspace = @"Workspace";
static NSString * const AGGroupInternet = @"Internet";

enum { AGSectionWorkspace = 0, AGSectionInternet = 1, AGSectionSafety = 2 };
static const NSInteger AGSafetySwitchTag = 1000;

@implementation AGToolsViewController

+ (NSString *)summaryText {
	NSUInteger on = 0;
	NSArray *names = [AGToolSettings allToolNames];
	for (NSString *name in names) if ([AGToolSettings isToolEnabled:name]) on++;
	return [NSString stringWithFormat:@"%lu of %lu on", (unsigned long)on, (unsigned long)[names count]];
}

- (id)init {
	self = [super initWithStyle:UITableViewStyleGrouped];
	if (self) self.title = @"Tools";
	return self;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) self.tableView.rowHeight = 56.0f;
}

/// Tools of one group, as indexes into [AGToolSettings allTools] (the switch tag).
- (NSArray *)toolIndexesForGroup:(NSString *)group {
	NSMutableArray *indexes = [NSMutableArray array];
	NSArray *all = [AGToolSettings allTools];
	for (NSUInteger i = 0; i < [all count]; i++) {
		if ([[[all objectAtIndex:i] objectForKey:@"group"] isEqualToString:group]) [indexes addObject:[NSNumber numberWithUnsignedInteger:i]];
	}
	return indexes;
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
	if (section == AGSectionWorkspace) return (NSInteger)[[self toolIndexesForGroup:AGGroupWorkspace] count];
	if (section == AGSectionInternet) return (NSInteger)[[self toolIndexesForGroup:AGGroupInternet] count];
	return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
	if (section == AGSectionWorkspace) return @"Workspace tools";
	if (section == AGSectionInternet) return @"Internet tools";
	return @"Safety";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
	if (section == AGSectionWorkspace) return @"A tool that is switched off is not shown to the model and cannot be used, even if it asks. Tools only work while Agent Mode is on.";
	if (section == AGSectionInternet) return @"Off until you switch them on. What the model searches for and the addresses it fetches leave your phone. Web pages and search results are untrusted text.";
	return @"Files from the internet are only ever saved inside the workspace.";
}

- (AGInfoCell *)switchCellWithIdentifier:(NSString *)identifier tableView:(UITableView *)tableView {
	AGInfoCell *cell = (AGInfoCell *)[tableView dequeueReusableCellWithIdentifier:identifier];
	if (cell == nil) {
		cell = [[[AGInfoCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier] autorelease];
		cell.selectionStyle = UITableViewCellSelectionStyleNone;
		cell.accessoryView = [[[UISwitch alloc] initWithFrame:CGRectZero] autorelease];
	}
	return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	if (indexPath.section == AGSectionSafety) {
		AGInfoCell *cell = [self switchCellWithIdentifier:@"SafetyCell" tableView:tableView];
		cell.textLabel.text = @"Ask before downloading";
		cell.infoText = @"Ask on this phone before downloadFile or gitClone saves anything. You can allow it for the current task. Switching this off lets the model download without asking.";
		UISwitch *toggle = (UISwitch *)cell.accessoryView;
		toggle.tag = AGSafetySwitchTag;
		[toggle removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
		[toggle addTarget:self action:@selector(safetySwitchChanged:) forControlEvents:UIControlEventValueChanged];
		toggle.on = [AGToolSettings confirmNetworkEnabled];
		return cell;
	}

	NSString *group = (indexPath.section == AGSectionWorkspace) ? AGGroupWorkspace : AGGroupInternet;
	NSNumber *toolIndex = [[self toolIndexesForGroup:group] objectAtIndex:(NSUInteger)indexPath.row];
	NSDictionary *info = [[AGToolSettings allTools] objectAtIndex:[toolIndex unsignedIntegerValue]];

	AGInfoCell *cell = [self switchCellWithIdentifier:@"ToolCell" tableView:tableView];
	cell.textLabel.text = [info objectForKey:@"title"];
	cell.infoText = [info objectForKey:@"summary"];
	UISwitch *toggle = (UISwitch *)cell.accessoryView;
	toggle.tag = (NSInteger)[toolIndex unsignedIntegerValue];
	[toggle removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
	[toggle addTarget:self action:@selector(toolSwitchChanged:) forControlEvents:UIControlEventValueChanged];
	toggle.on = [AGToolSettings isToolEnabled:[info objectForKey:@"name"]];
	return cell;
}

- (void)toolSwitchChanged:(UISwitch *)sender {
	NSArray *all = [AGToolSettings allTools];
	if (sender.tag < 0 || (NSUInteger)sender.tag >= [all count]) return;
	[AGToolSettings setTool:[[all objectAtIndex:(NSUInteger)sender.tag] objectForKey:@"name"] enabled:sender.isOn];
}

- (void)safetySwitchChanged:(UISwitch *)sender {
	[AGToolSettings setConfirmNetworkEnabled:sender.isOn];
}

@end
