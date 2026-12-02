#import "AGToolsViewController.h"
#import "AGToolSettings.h"
#import "AGApproval.h"
#import "AGInfoCell.h"

static NSString * const AGGroupWorkspace = @"Workspace";
static NSString * const AGGroupInternet = @"Internet";

enum { AGSectionWorkspace = 0, AGSectionInternet, AGSectionAsk, AGSectionMaster, AGSectionCount };
enum { AGAskCode = 0, AGAskDelete, AGAskNetwork, AGAskRowCount };

// Switch tags: tools use their index into [AGToolSettings allTools] (0...n), the rest sit well above.
static const NSInteger AGAskSwitchTagBase = 1000;   // + AGAskCode / AGAskDelete / AGAskNetwork
static const NSInteger AGMasterSwitchTag  = 2000;
static const NSInteger AGDisableAllAlertTag = 3000;

@implementation AGToolsViewController

+ (NSString *)summaryText {
	if ([AGApproval allPromptsDisabled]) return @"Prompts off";
	NSUInteger on = 0;
	NSArray *names = [AGToolSettings allToolNames];
	for (NSString *name in names) if ([AGToolSettings isToolEnabled:name]) on++;
	return [NSString stringWithFormat:@"%lu of %lu on", (unsigned long)on, (unsigned long)[names count]];
}

- (id)init {
	self = [super initWithStyle:UITableViewStyleGrouped];
	if (self) self.title = @"Tools & Permissions";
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

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return AGSectionCount; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
	if (section == AGSectionWorkspace) return (NSInteger)[[self toolIndexesForGroup:AGGroupWorkspace] count];
	if (section == AGSectionInternet) return (NSInteger)[[self toolIndexesForGroup:AGGroupInternet] count];
	if (section == AGSectionAsk) return AGAskRowCount;
	return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
	switch (section) {
		case AGSectionWorkspace: return @"Workspace tools";
		case AGSectionInternet: return @"Internet tools";
		case AGSectionAsk: return @"Ask me before";
		default: return @"Prompts";
	}
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
	switch (section) {
		case AGSectionWorkspace:
			return @"A tool that is switched off is not shown to the model and cannot be used. Tools only work while Agent Mode is on.";
		case AGSectionInternet:
			return @"Search words and web addresses leave your phone; web pages and results are untrusted text. Files from the internet are only ever saved inside the workspace.";
		case AGSectionAsk:
			return [AGApproval allPromptsDisabled]
				? @"These are overridden by Disable all prompts below. Your choices come back when you switch it off."
				: @"Questions appear on this phone. With no answer in 10 minutes the action is not done.";
		default:
			return [AGApproval allPromptsDisabled]
				? @"WARNING: prompts are off. The model can run make and python, delete files and download or clone without asking you."
				: @"Recommended: off. Switch it on only if you fully trust the model and everything it reads.";
	}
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

- (AGInfoCell *)switchCellWithIdentifier:(NSString *)identifier title:(NSString *)title info:(NSString *)info tag:(NSInteger)tag
								  on:(BOOL)on enabled:(BOOL)enabled action:(SEL)action tableView:(UITableView *)tableView {
	AGInfoCell *cell = [self switchCellWithIdentifier:identifier tableView:tableView];
	cell.textLabel.text = title;
	cell.infoText = info;
	UISwitch *toggle = (UISwitch *)cell.accessoryView;
	toggle.tag = tag;
	toggle.enabled = enabled;
	[toggle removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
	[toggle addTarget:self action:action forControlEvents:UIControlEventValueChanged];
	toggle.on = on;
	return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	BOOL promptsOff = [AGApproval allPromptsDisabled];

	if (indexPath.section == AGSectionAsk) {
		switch (indexPath.row) {
			case AGAskCode:
				return [self switchCellWithIdentifier:@"AskCodeCell" title:@"Running make / python"
					info:@"Asks before the agent runs make or python (and rm). A Makefile or script can run any code as this app; the prompt shows its first lines."
					tag:AGAskSwitchTagBase + AGAskCode on:[AGApproval confirmCodeEnabled] enabled:!promptsOff action:@selector(askSwitchChanged:) tableView:tableView];
			case AGAskDelete:
				return [self switchCellWithIdentifier:@"AskDeleteCell" title:@"Deleting files"
					info:@"Asks before the agent moves a file or folder to the workspace trash. Deleted items can be restored from there."
					tag:AGAskSwitchTagBase + AGAskDelete on:[AGApproval confirmDeleteEnabled] enabled:!promptsOff action:@selector(askSwitchChanged:) tableView:tableView];
			default:
				return [self switchCellWithIdentifier:@"AskNetworkCell" title:@"Downloading & cloning"
					info:@"Asks on this phone before downloadFile or gitClone saves anything. You can allow it for the current task."
					tag:AGAskSwitchTagBase + AGAskNetwork on:[AGToolSettings confirmNetworkEnabled] enabled:!promptsOff action:@selector(askSwitchChanged:) tableView:tableView];
		}
	}

	if (indexPath.section == AGSectionMaster) {
		return [self switchCellWithIdentifier:@"MasterCell" title:@"Disable all prompts"
			info:@"Stops every question above: the model can run make and python, delete files and download or clone without asking you.\n\nYour choices for the three switches are kept and come back when you switch this off. Commands still run inside the workspace sandbox."
			tag:AGMasterSwitchTag on:promptsOff enabled:YES action:@selector(masterSwitchChanged:) tableView:tableView];
	}

	NSString *group = (indexPath.section == AGSectionWorkspace) ? AGGroupWorkspace : AGGroupInternet;
	NSNumber *toolIndex = [[self toolIndexesForGroup:group] objectAtIndex:(NSUInteger)indexPath.row];
	NSDictionary *info = [[AGToolSettings allTools] objectAtIndex:[toolIndex unsignedIntegerValue]];
	return [self switchCellWithIdentifier:@"ToolCell" title:[info objectForKey:@"title"] info:[info objectForKey:@"summary"]
		tag:(NSInteger)[toolIndex unsignedIntegerValue] on:[AGToolSettings isToolEnabled:[info objectForKey:@"name"]] enabled:YES
		action:@selector(toolSwitchChanged:) tableView:tableView];
}

#pragma mark - Actions

- (void)toolSwitchChanged:(UISwitch *)sender {
	NSArray *all = [AGToolSettings allTools];
	if (sender.tag < 0 || (NSUInteger)sender.tag >= [all count]) return;
	[AGToolSettings setTool:[[all objectAtIndex:(NSUInteger)sender.tag] objectForKey:@"name"] enabled:sender.isOn];
}

- (void)askSwitchChanged:(UISwitch *)sender {
	switch (sender.tag - AGAskSwitchTagBase) {
		case AGAskCode:    [AGApproval setStoredConfirmCode:sender.isOn]; break;
		case AGAskDelete:  [AGApproval setStoredConfirmDelete:sender.isOn]; break;
		case AGAskNetwork: [AGToolSettings setConfirmNetworkEnabled:sender.isOn]; break;
		default: break;
	}
}

- (void)masterSwitchChanged:(UISwitch *)sender {
	if (!sender.isOn) {   // turning prompts back on needs no warning
		[AGApproval setAllPromptsDisabled:NO];
		[self.tableView reloadData];
		return;
	}
	// Turning prompts OFF: the switch stays where it is until the user confirms (see the alert delegate).
	UIAlertView *alert = [[[UIAlertView alloc] initWithTitle:@"Disable all prompts?"
		message:@"The model will be able to run make and python, delete files, and download or clone repositories WITHOUT asking you first.\n\nCode it writes can do anything this app can do inside the workspace. A web page or file it reads could trick it into doing something you did not want.\n\nOnly continue if you fully trust the model and what it reads."
		delegate:self cancelButtonTitle:@"Cancel" otherButtonTitles:@"Disable Prompts", nil] autorelease];
	alert.tag = AGDisableAllAlertTag;
	[alert show];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
	if (alertView.tag != AGDisableAllAlertTag) return;
	if (buttonIndex != alertView.cancelButtonIndex) [AGApproval setAllPromptsDisabled:YES];
	[self.tableView reloadData];   // also puts the switch back to Off on Cancel
}

@end
