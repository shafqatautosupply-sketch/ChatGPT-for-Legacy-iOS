#import "AGToolSettings.h"
#import "AGApproval.h"

NSString * const AGToolRunShellCommand = @"runShellCommand";
NSString * const AGToolReadFile        = @"readFile";
NSString * const AGToolWriteFile       = @"writeFile";
NSString * const AGToolEditFile        = @"editFile";
NSString * const AGToolDeleteFile      = @"deleteFile";
NSString * const AGToolWebSearch       = @"webSearch";
NSString * const AGToolDownloadFile    = @"downloadFile";
NSString * const AGToolGitClone        = @"gitClone";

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
			AGToolInfo(AGToolWebSearch,       @"Web Search",   @"Lets the model search the web. Your search words are sent to DuckDuckGo.", @"Internet", YES),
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
