#import <Foundation/Foundation.h>

/// Which model-facing tools are switched on. This is the single place that knows the
/// tool names, so the declarations sent to the model, the dispatcher and the Settings
/// screen cannot disagree.
///
/// A tool that is switched off is (1) left out of the declarations, so the model is never
/// told it exists, and (2) refused by the dispatcher as an unknown tool, in case the model
/// calls it anyway (for example from an old chat). Foundation-only.
///
/// Defaults: all tools are ON (fifteen, plus disassemble when Capstone is built in), so a new user can ask the model to search, download or
/// clone straight away. The three internet tools stay safe because downloadFile / gitClone
/// ask on the phone before saving anything (`agent_confirm_network`, default YES) and write
/// only inside the workspace; webSearch only sends the search words out.
extern NSString * const AGToolRunShellCommand;
extern NSString * const AGToolReadFile;
extern NSString * const AGToolWriteFile;
extern NSString * const AGToolEditFile;
extern NSString * const AGToolDeleteFile;
extern NSString * const AGToolWebSearch;
extern NSString * const AGToolDownloadFile;
extern NSString * const AGToolReadWebPage;
extern NSString * const AGToolGitClone;
extern NSString * const AGToolLoadSkill;
extern NSString * const AGToolTodos;
extern NSString * const AGToolNotes;
extern NSString * const AGToolListDirectory;
extern NSString * const AGToolFindFiles;
extern NSString * const AGToolSearchText;
extern NSString * const AGToolJobs;
extern NSString * const AGToolAskUser;
extern NSString * const AGToolDisassemble;   // only exists when built with Capstone (AG_HAVE_CAPSTONE)

@interface AGToolSettings : NSObject

/// Every tool, in display order, as dictionaries: name, title, summary, group
/// ("Workspace" or "Internet"), default (NSNumber BOOL).
+ (NSArray *)allTools;
+ (NSArray *)allToolNames;
+ (NSDictionary *)infoForTool:(NSString *)name;

+ (BOOL)isToolEnabled:(NSString *)name;   // unknown names are never enabled
+ (void)setTool:(NSString *)name enabled:(BOOL)enabled;
+ (BOOL)isInternetTool:(NSString *)name;

/// `agent_confirm_network`, default YES: ask before downloadFile / gitClone write anything.
/// Answers NO while AGApproval's master switch (disable all prompts) is on.
+ (BOOL)confirmNetworkEnabled;
/// The stored value, ignoring the master switch (what the Settings row shows when it is off).
+ (BOOL)storedConfirmNetwork;
+ (void)setConfirmNetworkEnabled:(BOOL)enabled;

@end
