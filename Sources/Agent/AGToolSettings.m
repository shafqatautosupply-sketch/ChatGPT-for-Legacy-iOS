#import "AGToolSettings.h"
#import "AGApproval.h"

NSString * const AGToolRunShellCommand = @"runShellCommand";
NSString * const AGToolReadFile        = @"readFile";
NSString * const AGToolWriteFile       = @"writeFile";
NSString * const AGToolEditFile        = @"editFile";
NSString * const AGToolDeleteFile      = @"deleteFile";
NSString * const AGToolWebSearch       = @"webSearch";
NSString * const AGToolDownloadFile    = @"downloadFile";
NSString * const AGToolReadWebPage     = @"readWebPage";
NSString * const AGToolGitClone        = @"gitClone";
NSString * const AGToolLoadSkill       = @"loadSkill";
NSString * const AGToolDisassemble     = @"disassemble";
NSString * const AGToolTodos           = @"todos";
NSString * const AGToolNotes           = @"notes";
NSString * const AGToolListDirectory   = @"listDirectory";
NSString * const AGToolFindFiles       = @"findFiles";
NSString * const AGToolSearchText      = @"searchText";
NSString * const AGToolJobs            = @"jobs";
NSString * const AGToolAskUser         = @"askUser";

static NSString * const AGConfirmNetworkKey = @"agent_confirm_network";

static NSDictionary *AGToolInfo(NSString *name, NSString *title, NSString *summary, NSString *group, BOOL defaultOn) {
	return [NSDictionary dictionaryWithObjectsAndKeys:
		name, @"name", title, @"title", summary, @"summary", group, @"group",
		[NSNumber numberWithBool:defaultOn], @"default", nil];
}

@implementation AGToolSettings

+ (NSArray *)allTools {
	static NSArray *tools = nil;
	if (tools == nil) {
		tools = [[NSArray alloc] initWithObjects:
			AGToolInfo(AGToolRunShellCommand, @"Run Commands", @"Lets the model run allowed commands (make, ls, grep...) in the workspace.", @"Workspace", YES),
			AGToolInfo(AGToolReadFile,        @"Read Files",   @"Lets the model read text files in the workspace.", @"Workspace", YES),
			AGToolInfo(AGToolWriteFile,       @"Write Files",  @"Lets the model create or overwrite files in the workspace.", @"Workspace", YES),
			AGToolInfo(AGToolEditFile,        @"Edit Files",   @"Lets the model change part of an existing file.", @"Workspace", YES),
			AGToolInfo(AGToolDeleteFile,      @"Delete Files", @"Lets the model move files to the workspace trash (you are asked first unless you switched that off).", @"Workspace", YES),
			AGToolInfo(AGToolLoadSkill,       @"Skills",       @"Lets the model load the how-to guides built into the app (building with Theos, reverse engineering) instead of working the toolchain out by trial and error.", @"Workspace", YES),
			AGToolInfo(AGToolListDirectory,   @"List Folder",  @"Lets the model list a folder (names and sizes) without running ls. Hidden files and build folders are left out.", @"Workspace", YES),
			AGToolInfo(AGToolFindFiles,       @"Find Files",   @"Lets the model find files by name pattern (*.m, src/**/*.h) with a short, capped result list.", @"Workspace", YES),
			AGToolInfo(AGToolSearchText,      @"Search Text",  @"Lets the model search the text of files in the workspace (regular expression or plain text) and get file:line results, capped.", @"Workspace", YES),
			AGToolInfo(AGToolTodos,           @"Task List",    @"Lets the model keep a short checklist for multi-step work. The list is also put back into the prompt so the plan survives long chats.", @"Workspace", YES),
			AGToolInfo(AGToolNotes,           @"Chat Notes",   @"Lets the model keep a small scratch pad for this chat (1500 characters). The notes are shown back to it on every turn, so key facts survive when old messages are trimmed. They belong to the chat and are deleted with it.", @"Workspace", YES),
			AGToolInfo(AGToolJobs,            @"Background Jobs", @"Lets the model check on or stop commands that were moved to the background because they ran longer than the command timeout (Settings > Agent).", @"Workspace", YES),
			AGToolInfo(AGToolAskUser,         @"Ask Me",       @"Lets the model ask you a question (optionally with choices) when it needs a decision. Its turn ends and your next message is the answer.", @"Workspace", YES),
#if defined(AG_HAVE_CAPSTONE)
			AGToolInfo(AGToolDisassemble,     @"Disassemble",  @"Lets the model disassemble ARM / Thumb / ARM64 code in a Mach-O or raw binary in the workspace (built-in Capstone).", @"Workspace", YES),
#endif
			AGToolInfo(AGToolWebSearch,       @"Web Search",   @"Lets the model search the web. Your search words are sent to DuckDuckGo.", @"Internet", YES),
			AGToolInfo(AGToolReadWebPage,     @"Read Web Pages", @"Lets the model read a web page as plain text (title, headings, text and a numbered list of links). Nothing is saved. Pages that need JavaScript cannot be read.", @"Internet", YES),
			AGToolInfo(AGToolDownloadFile,    @"Download Files", @"Lets the model download a file from a web address into the workspace.", @"Internet", YES),
			AGToolInfo(AGToolGitClone,        @"Clone Repositories", @"Lets the model fetch a GitHub repository into the workspace (a snapshot of the files, without git history).", @"Internet", YES),
			nil];
	}
	return tools;
}

+ (NSArray *)allToolNames {
	NSMutableArray *names = [NSMutableArray array];
	for (NSDictionary *info in [self allTools]) [names addObject:[info objectForKey:@"name"]];
	return names;
}

+ (NSDictionary *)infoForTool:(NSString *)name {
	for (NSDictionary *info in [self allTools]) if ([[info objectForKey:@"name"] isEqualToString:name]) return info;
	return nil;
}

+ (NSString *)keyForTool:(NSString *)name { return [@"ag_tool_" stringByAppendingString:name]; }

+ (BOOL)isToolEnabled:(NSString *)name {
	NSDictionary *info = [self infoForTool:name];
	if (info == nil) return NO;
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	NSString *key = [self keyForTool:name];
	if ([defaults objectForKey:key] == nil) return [[info objectForKey:@"default"] boolValue];
	return [defaults boolForKey:key];
}

+ (void)setTool:(NSString *)name enabled:(BOOL)enabled {
	if ([self infoForTool:name] == nil) return;
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	[defaults setBool:enabled forKey:[self keyForTool:name]];
	[defaults synchronize];
}

+ (BOOL)isInternetTool:(NSString *)name {
	return [[[self infoForTool:name] objectForKey:@"group"] isEqualToString:@"Internet"];
}

+ (BOOL)confirmNetworkEnabled {
	return ![AGApproval allPromptsDisabled] && [self storedConfirmNetwork];
}

+ (BOOL)storedConfirmNetwork {
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	return ([defaults objectForKey:AGConfirmNetworkKey] == nil) ? YES : [defaults boolForKey:AGConfirmNetworkKey];
}

+ (void)setConfirmNetworkEnabled:(BOOL)enabled {
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	[defaults setBool:enabled forKey:AGConfirmNetworkKey];
	[defaults synchronize];
}

@end
