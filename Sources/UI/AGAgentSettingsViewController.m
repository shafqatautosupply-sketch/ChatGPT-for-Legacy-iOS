#import "AGAgentSettingsViewController.h"
#import "AGProviderConfig.h"
#import "AGGuardrails.h"
#import "AGHTTPClient.h"
#import "AGApproval.h"
#import "AGBackgroundKeeper.h"
#import "AGApprovalPresenter.h"
#import "AGJobs.h"
#import "AGInfoCell.h"
#import <QuartzCore/QuartzCore.h>

@interface AGAgentTextEditorViewController : UITableViewController <UIAlertViewDelegate>
@property (nonatomic, retain) NSMutableArray *items;
@property (nonatomic, copy) NSString *defaultsKey;
@property (nonatomic, assign) NSInteger editingIndex;
@property (nonatomic, copy) NSString *footerNote;
@end

@implementation AGAgentTextEditorViewController

@synthesize items = _items;
@synthesize defaultsKey = _defaultsKey;
@synthesize editingIndex = _editingIndex;
@synthesize footerNote = _footerNote;

/// `items` is what the list starts with when nothing is saved yet. Because it is
/// taken from AGGuardrails, opening and saving a list can no longer silently
/// replace the real defaults with a shorter hand-typed copy (which weakened the
/// guardrails and dropped allowed tools).
- (id)initWithTitle:(NSString *)title defaultsKey:(NSString *)key defaultItems:(NSArray *)defaultItems footerNote:(NSString *)note {
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = title;
        self.defaultsKey = key;
        self.footerNote = note;
        self.editingIndex = -1;
        NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:key];
        _items = [[NSMutableArray alloc] initWithArray:(saved != nil ? saved : defaultItems)];
    }
    return self;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return (section == 0) ? self.footerNote : nil;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(saveTapped)] autorelease];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return [self.items count];
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return self.title;
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        static NSString *CellID = @"ItemCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:CellID];
        if (cell == nil) {
            cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:CellID] autorelease];
            cell.selectionStyle = UITableViewCellSelectionStyleBlue;
        }
        cell.textLabel.text = [self.items objectAtIndex:indexPath.row];
        cell.textLabel.font = [UIFont systemFontOfSize:17.0f];
        return cell;
    } else {
        static NSString *AddCellID = @"AddCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:AddCellID];
        if (cell == nil) {
            cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:AddCellID] autorelease];
            cell.selectionStyle = UITableViewCellSelectionStyleBlue;
            cell.textLabel.textColor = [UIColor colorWithRed:0.0f green:0.4f blue:0.8f alpha:1.0f];
            cell.textLabel.font = [UIFont boldSystemFontOfSize:17.0f];
        }
        cell.textLabel.text = @"+ Add New Item";
        return cell;
    }
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return (indexPath.section == 0);
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        return UITableViewCellEditingStyleDelete;
    }
    return UITableViewCellEditingStyleNone;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete && indexPath.section == 0) {
        [self.items removeObjectAtIndex:indexPath.row];
        [tableView deleteRowsAtIndexPaths:[NSArray arrayWithObject:indexPath] withRowAnimation:UITableViewRowAnimationFade];
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    
    if (indexPath.section == 1) {
        self.editingIndex = -1;
        UIAlertView *alert = [[[UIAlertView alloc] initWithTitle:@"Add Item"
            message:@"Enter new item:"
            delegate:self
            cancelButtonTitle:@"Cancel"
            otherButtonTitles:@"Add", nil] autorelease];
        alert.alertViewStyle = UIAlertViewStylePlainTextInput;
        [alert show];
    } else {
        self.editingIndex = indexPath.row;
        UIAlertView *alert = [[[UIAlertView alloc] initWithTitle:@"Edit Item"
            message:@"Modify item:"
            delegate:self
            cancelButtonTitle:@"Cancel"
            otherButtonTitles:@"Save", nil] autorelease];
        alert.alertViewStyle = UIAlertViewStylePlainTextInput;
        UITextField *tf = [alert textFieldAtIndex:0];
        tf.text = [self.items objectAtIndex:indexPath.row];
        [alert show];
    }
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (buttonIndex == 1) {
        UITextField *tf = [alertView textFieldAtIndex:0];
        NSString *text = [tf.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([text length] > 0) {
            if (self.editingIndex == -1) {
                [self.items addObject:text];
                NSIndexPath *newPath = [NSIndexPath indexPathForRow:[self.items count] - 1 inSection:0];
                [self.tableView insertRowsAtIndexPaths:[NSArray arrayWithObject:newPath] withRowAnimation:UITableViewRowAnimationAutomatic];
            } else {
                [self.items replaceObjectAtIndex:self.editingIndex withObject:text];
                NSIndexPath *indexPath = [NSIndexPath indexPathForRow:self.editingIndex inSection:0];
                [self.tableView reloadRowsAtIndexPaths:[NSArray arrayWithObject:indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
            }
        }
    }
}

- (void)saveTapped {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:self.items forKey:self.defaultsKey];
    [defaults synchronize];
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)dealloc {
    [_items release];
    [_defaultsKey release];
    [_footerNote release];
    [super dealloc];
}

@end


@interface AGAgentSettingsViewController () <UITextFieldDelegate>
@property (nonatomic, retain) UITextField *workspaceField;
@property (nonatomic, retain) UITextField *intervalField;
@property (nonatomic, retain) UITextField *timeoutField;
@property (nonatomic, retain) UITextField *stepsField;
@end

@implementation AGAgentSettingsViewController

@synthesize workspaceField = _workspaceField;
@synthesize intervalField = _intervalField;
@synthesize timeoutField = _timeoutField;
@synthesize stepsField = _stepsField;

enum { AGSectionWorkspace = 0, AGSectionLimits, AGSectionBackground, AGSectionSandbox, AGSectionTLS, AGSectionLists, AGSectionCount };

/// A BOOL setting whose default is ON when it was never set.
static BOOL AGSwitchOn(NSString *key) {
	id value = [[NSUserDefaults standardUserDefaults] objectForKey:key];
	return [value respondsToSelector:@selector(boolValue)] ? [value boolValue] : YES;
}

/// The sandbox switches, in row order (row 0 is the master switch).
static NSArray *AGSandboxKeys(void) {
	return [NSArray arrayWithObjects:@"agent_sandbox", @"agent_sandbox_deny_network", @"agent_sandbox_confine_writes", @"agent_sandbox_hide_home", @"agent_sandbox_deny_mach", @"agent_sandbox_deny_task_ports", nil];
}

- (id)init {
	self = [super initWithStyle:UITableViewStyleGrouped];
	if (self) self.title = @"Agent Guardrails";
	return self;
}

- (UITextField *)makeFieldWithText:(NSString *)text keyboard:(UIKeyboardType)keyboard {
	UITextField *field = [[[UITextField alloc] initWithFrame:CGRectMake(12.0f, 10.0f, 260.0f, 24.0f)] autorelease];
	field.borderStyle = UITextBorderStyleNone;
	field.font = [UIFont systemFontOfSize:17.0f];
	field.keyboardType = keyboard;
	field.autocapitalizationType = UITextAutocapitalizationTypeNone;
	field.autocorrectionType = UITextAutocorrectionTypeNo;
	field.autoresizingMask = UIViewAutoresizingFlexibleWidth;
	field.text = text;
	return field;
}

- (NSString *)defaultSandboxPath {
	NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) lastObject];
	if ([docs length] == 0) docs = @"/var/mobile/Documents";
	return [docs stringByAppendingPathComponent:@"SandBox"];
}

- (NSString *)stringForDefaultsKey:(NSString *)key fallback:(NSString *)fallback {
	id value = [[NSUserDefaults standardUserDefaults] objectForKey:key];
	return (value != nil) ? [NSString stringWithFormat:@"%@", value] : fallback;
}

- (void)viewDidLoad {
	[super viewDidLoad];
	self.navigationItem.rightBarButtonItem = [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(saveTapped)] autorelease];
	NSString *savedWs = [[NSUserDefaults standardUserDefaults] stringForKey:@"agent_workspace_dir"];
	self.workspaceField = [self makeFieldWithText:([savedWs length] > 0 ? savedWs : [self defaultSandboxPath]) keyboard:UIKeyboardTypeDefault];
	// 5.0 is the value the agent really uses when nothing is saved (the screen used to show 1.0).
	self.intervalField = [self makeFieldWithText:[self stringForDefaultsKey:@"agent_min_request_interval" fallback:@"5.0"] keyboard:UIKeyboardTypeDecimalPad];
	self.timeoutField = [self makeFieldWithText:[self stringForDefaultsKey:@"agent_command_timeout" fallback:@"120"] keyboard:UIKeyboardTypeNumberPad];
	self.stepsField = [self makeFieldWithText:[self stringForDefaultsKey:@"agent_max_steps" fallback:@"40"] keyboard:UIKeyboardTypeNumberPad];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return AGSectionCount; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
	if (section == AGSectionLimits) return 4;
	if (section == AGSectionBackground) return 3;
	if (section == AGSectionSandbox) return 6;
	if (section == AGSectionLists) return 4;
	return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
	switch (section) {
		case AGSectionWorkspace: return @"Workspace folder";
		case AGSectionLimits: return @"Limits";
		case AGSectionBackground: return @"Background";
		case AGSectionSandbox: return @"Command sandbox";
		case AGSectionTLS: return @"Network security";
		default: return @"Command lists";
	}
}

/// What the (i) button on a row says. Nothing is shown under the rows any more.
- (NSString *)infoForIndexPath:(NSIndexPath *)indexPath {
	switch (indexPath.section) {
		case AGSectionLimits:
			if (indexPath.row == 0) return @"Minimum seconds between two requests to the model.";
			if (indexPath.row == 1) return @"Seconds the agent waits for a command. A slower command is moved to the background (see the switch below) or, with that switch off, killed.";
			if (indexPath.row == 2) return @"Maximum model requests per task. A guard against runaway loops.";
			return @"On: a command that runs longer than the command timeout keeps running as a background job (a Theos build on an old iPhone can take minutes). The agent keeps working, can check it with the jobs tool and is told when it finishes. Off: such a command is killed at the timeout, as before.";
		case AGSectionBackground:
			if (indexPath.row == 0) return @"Keeps a running task going after you leave the app and notifies you when it finishes.";
			if (indexPath.row == 1) return @"When the app is not visible, questions appear as a system dialog over whatever you are doing. If that is not possible you get a notification instead.\n\nUse \"Test the approval dialog\" to try it.\n\nWhich actions ask first is set under Tools & Permissions.";
			return nil;
		case AGSectionSandbox:
			switch (indexPath.row) {
				case 0: return @"The kernel confines every command the agent runs (Seatbelt). On is the safe setting. Off: commands run with your normal user rights, the other switches here do nothing, only the app's own path and command checks remain, and 'rm' is unavailable. Takes effect on the next command.";
				case 1: return @"Commands cannot use the network (default). Turn this off if a command needs the internet from inside the command. The agent's own downloadFile, gitClone, web search and readWebPage tools are not affected by this switch.";
				case 2: return @"Commands can only write inside the workspace folder (and /dev/null). Off: commands can change any file your user can, and 'rm' is unavailable (use deleteFile). The app's path checks stay, but they are then the only protection against a command that writes elsewhere.";
				case 3: return @"Hides the private data in /var/mobile (mail, messages, photos, other apps' files) from commands, except the workspace and read-only folders such as Theos. Off: commands can read it.";
				case 4: return @"Commands cannot talk to system services such as launchd or SpringBoard. Turn this off only if a tool needs them.";
				default: return @"Commands cannot take over the memory and threads of other processes (task_for_pid).";
			}
		case AGSectionTLS:
			return @"Certificates are verified against the bundled CA list. Turn this on only if a verified connection fails and you accept that anyone on the network could read your API key.";
		case AGSectionLists:
			if (indexPath.row == 0) return @"Only 'export NAME=value' lines are used. There is no shell to run anything else.";
			if (indexPath.row == 1) return @"Commands run without a shell: pipes, redirects, ; and $() are not available.\n\ncycript is not allowed by default: it can run arbitrary code and attach to other processes.";
			return @"The built-in list is always included. Entries here are added to it.";
		default:
			return nil;
	}
}

- (AGInfoCell *)infoCellWithID:(NSString *)identifier style:(UITableViewCellStyle)style indexPath:(NSIndexPath *)indexPath tableView:(UITableView *)tableView {
	AGInfoCell *cell = (AGInfoCell *)[tableView dequeueReusableCellWithIdentifier:identifier];
	if (cell == nil) {
		cell = [[[AGInfoCell alloc] initWithStyle:style reuseIdentifier:identifier] autorelease];
	}
	cell.infoText = [self infoForIndexPath:indexPath];
	return cell;
}

- (UITableViewCell *)workspaceCell:(UITableView *)tableView {
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"WorkspaceCell"];
	if (cell == nil) {
		cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"WorkspaceCell"] autorelease];
		cell.selectionStyle = UITableViewCellSelectionStyleNone;
		[cell.contentView addSubview:self.workspaceField];
	}
	CGFloat contentWidth = tableView.bounds.size.width - 20.0f;
	if (contentWidth < 200.0f) contentWidth = 300.0f;
	CGRect frame = self.workspaceField.frame;
	frame.size.width = contentWidth - 24.0f;
	self.workspaceField.frame = frame;
	self.workspaceField.placeholder = @"Workspace path";
	return cell;
}

/// A labelled number row: title on the left (with its (i)), the value on the right.
- (UITableViewCell *)numberCellWithID:(NSString *)identifier title:(NSString *)title field:(UITextField *)field indexPath:(NSIndexPath *)indexPath tableView:(UITableView *)tableView {
	AGInfoCell *cell = [self infoCellWithID:identifier style:UITableViewCellStyleDefault indexPath:indexPath tableView:tableView];
	if (field.superview != cell.contentView) {
		cell.selectionStyle = UITableViewCellSelectionStyleNone;
		field.textAlignment = NSTextAlignmentRight;
		field.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
		[cell.contentView addSubview:field];
	}
	CGFloat contentWidth = tableView.bounds.size.width - 20.0f;
	if (contentWidth < 200.0f) contentWidth = 300.0f;
	field.frame = CGRectMake(contentWidth - 86.0f - 12.0f, 10.0f, 86.0f, 24.0f);
	field.placeholder = @"0";
	cell.textLabel.text = title;
	return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
	switch (indexPath.section) {
		case AGSectionWorkspace: return [self workspaceCell:tableView];
		case AGSectionLimits:
			if (indexPath.row == 0) return [self numberCellWithID:@"IntervalCell" title:@"Request gap (sec)" field:self.intervalField indexPath:indexPath tableView:tableView];
			if (indexPath.row == 1) return [self numberCellWithID:@"TimeoutCell" title:@"Command timeout (sec)" field:self.timeoutField indexPath:indexPath tableView:tableView];
			if (indexPath.row == 2) return [self numberCellWithID:@"StepsCell" title:@"Max steps per task" field:self.stepsField indexPath:indexPath tableView:tableView];
			return [self switchCellWithID:@"AutoBackgroundCell" title:@"Slow commands to background" on:[AGJobs autoBackgroundEnabled] action:@selector(autoBackgroundChanged:) indexPath:indexPath tableView:tableView];
		case AGSectionBackground:
			if (indexPath.row == 0) return [self switchCellWithID:@"BackgroundCell" title:@"Keep running in background" on:[AGBackgroundKeeper enabled] action:@selector(backgroundChanged:) indexPath:indexPath tableView:tableView];
			if (indexPath.row == 1) return [self switchCellWithID:@"GlobalPromptCell" title:@"Ask over other apps" on:[AGApprovalPresenter globalDialogsEnabled] action:@selector(globalPromptChanged:) indexPath:indexPath tableView:tableView];
			{
				AGInfoCell *cell = (AGInfoCell *)[tableView dequeueReusableCellWithIdentifier:@"TestPromptCell"];
				if (cell == nil) {
					cell = [[[AGInfoCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"TestPromptCell"] autorelease];
					cell.selectionStyle = UITableViewCellSelectionStyleBlue;
					cell.textLabel.textColor = [UIColor colorWithRed:0.0f green:0.4f blue:0.8f alpha:1.0f];
				}
				cell.textLabel.text = @"Test the approval dialog";
				return cell;
			}
		case AGSectionSandbox: {
			NSArray *titles = [NSArray arrayWithObjects:@"Kernel sandbox", @"Block network", @"Writes only in workspace", @"Hide private data", @"Block system services", @"Block process takeover", nil];
			NSString *key = [AGSandboxKeys() objectAtIndex:(NSUInteger)indexPath.row];
			UITableViewCell *cell = [self switchCellWithID:[NSString stringWithFormat:@"SandboxCell%ld", (long)indexPath.row] title:[titles objectAtIndex:(NSUInteger)indexPath.row]
				on:AGSwitchOn(key) action:@selector(sandboxSwitchChanged:) indexPath:indexPath tableView:tableView];
			UISwitch *toggle = (UISwitch *)cell.accessoryView;
			toggle.tag = indexPath.row;
			toggle.enabled = (indexPath.row == 0) || AGSwitchOn(@"agent_sandbox");   // the others do nothing while the master switch is off
			return cell;
		}
		case AGSectionTLS:
			return [self switchCellWithID:@"TLSCell" title:@"Allow insecure TLS" on:[AGHTTPClient isInsecureTLSEnabled] action:@selector(tlsSwitchChanged:) indexPath:indexPath tableView:tableView];
		default: {
			AGInfoCell *cell = [self infoCellWithID:@"GuardrailCell" style:UITableViewCellStyleDefault indexPath:indexPath tableView:tableView];
			cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
			cell.selectionStyle = UITableViewCellSelectionStyleBlue;
			NSArray *titles = [NSArray arrayWithObjects:@"Pre-Execution Commands", @"Allowed Binaries", @"Hard Block Paths", @"Secret Paths", nil];
			cell.textLabel.text = [titles objectAtIndex:(NSUInteger)indexPath.row];
			return cell;
		}
	}
}

- (UITableViewCell *)switchCellWithID:(NSString *)identifier title:(NSString *)title on:(BOOL)on action:(SEL)action indexPath:(NSIndexPath *)indexPath tableView:(UITableView *)tableView {
	AGInfoCell *cell = [self infoCellWithID:identifier style:UITableViewCellStyleDefault indexPath:indexPath tableView:tableView];
	cell.selectionStyle = UITableViewCellSelectionStyleNone;
	UISwitch *toggle = (UISwitch *)cell.accessoryView;
	if (![toggle isKindOfClass:[UISwitch class]]) {
		toggle = [[[UISwitch alloc] initWithFrame:CGRectZero] autorelease];
		cell.accessoryView = toggle;
	}
	cell.textLabel.text = title;
	[toggle removeTarget:nil action:NULL forControlEvents:UIControlEventValueChanged];
	[toggle addTarget:self action:action forControlEvents:UIControlEventValueChanged];
	toggle.on = on;
	return cell;
}

- (void)setBool:(BOOL)value forKey:(NSString *)key {
	[[NSUserDefaults standardUserDefaults] setBool:value forKey:key];
	[[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)backgroundChanged:(UISwitch *)sender { [self setBool:sender.isOn forKey:@"agent_background_enabled"]; }
- (void)autoBackgroundChanged:(UISwitch *)sender { [self setBool:sender.isOn forKey:@"agent_auto_background"]; }
- (void)sandboxSwitchChanged:(UISwitch *)sender {
	NSArray *keys = AGSandboxKeys();
	if (sender.tag < 0 || (NSUInteger)sender.tag >= [keys count]) return;
	[self setBool:sender.isOn forKey:[keys objectAtIndex:(NSUInteger)sender.tag]];
	if (sender.tag == 0) [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:AGSectionSandbox] withRowAnimation:UITableViewRowAnimationNone];
}
- (void)globalPromptChanged:(UISwitch *)sender { [self setBool:sender.isOn forKey:@"agent_global_prompts"]; }

- (void)tlsSwitchChanged:(UISwitch *)sender {
	[AGHTTPClient setInsecureTLSEnabled:sender.isOn];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	if (indexPath.section == AGSectionBackground && indexPath.row == 2) { [AGApprovalPresenter runTestPrompt]; return; }
	if (indexPath.section != AGSectionLists) return;

	NSString *builtIn = nil;
	AGAgentTextEditorViewController *editor = nil;
	switch (indexPath.row) {
		case 0:
			editor = [[[AGAgentTextEditorViewController alloc] initWithTitle:@"Pre-Execution Commands" defaultsKey:@"agent_pre_execution_commands"
				defaultItems:[AGGuardrails defaultPreExecutionCommands] footerNote:@"Only 'export NAME=value' lines are used (there is no shell to run anything else)."] autorelease];
			break;
		case 1:
			editor = [[[AGAgentTextEditorViewController alloc] initWithTitle:@"Allowed Binaries" defaultsKey:@"agent_allowed_binaries"
				defaultItems:[AGGuardrails defaultAllowedBinaries] footerNote:@"cycript is not allowed by default: it can run arbitrary code and attach to other processes."] autorelease];
			break;
		case 2:
			builtIn = [[AGGuardrails defaultHardBlockPaths] componentsJoinedByString:@"  "];
			editor = [[[AGAgentTextEditorViewController alloc] initWithTitle:@"Hard Block Paths" defaultsKey:@"agent_hard_block_paths"
				defaultItems:[NSArray array] footerNote:[@"Always blocked: " stringByAppendingString:builtIn]] autorelease];
			break;
		default:
			builtIn = [[AGGuardrails defaultSecretPaths] componentsJoinedByString:@"  "];
			editor = [[[AGAgentTextEditorViewController alloc] initWithTitle:@"Secret Paths" defaultsKey:@"agent_secret_paths"
				defaultItems:[NSArray array] footerNote:[@"Always blocked: " stringByAppendingString:builtIn]] autorelease];
			break;
	}
	[self.navigationController pushViewController:editor animated:YES];
}

- (void)saveTapped {
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	NSString *workspace = [self.workspaceField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([workspace length] == 0) workspace = [self defaultSandboxPath];
	workspace = [workspace stringByStandardizingPath];

	NSFileManager *fm = [NSFileManager defaultManager];
	NSError *error = nil;
	if (![fm fileExistsAtPath:workspace]) [fm createDirectoryAtPath:workspace withIntermediateDirectories:YES attributes:nil error:&error];
	if (error != nil) { // e.g. Cocoa error 513, no permission
		workspace = [self defaultSandboxPath];
		[fm createDirectoryAtPath:workspace withIntermediateDirectories:YES attributes:nil error:nil];
	}
	self.workspaceField.text = workspace;

	[defaults setObject:workspace forKey:@"agent_workspace_dir"];
	[defaults setDouble:MAX(0.0, [self.intervalField.text doubleValue]) forKey:@"agent_min_request_interval"];
	[defaults setDouble:MIN(900.0, MAX(1.0, [self.timeoutField.text doubleValue])) forKey:@"agent_command_timeout"];
	[defaults setInteger:MIN(200, MAX(1, [self.stepsField.text integerValue])) forKey:@"agent_max_steps"];
	[defaults synchronize];

	NSString *message = (error != nil)
		? [NSString stringWithFormat:@"No permission for that path. Workspace set to: %@", workspace]
		: @"Settings saved.";
	[[[[UIAlertView alloc] initWithTitle:@"Saved" message:message delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] autorelease] show];
}

- (void)dealloc {
	[_workspaceField release]; [_intervalField release]; [_timeoutField release]; [_stepsField release];
	[super dealloc];
}

@end
