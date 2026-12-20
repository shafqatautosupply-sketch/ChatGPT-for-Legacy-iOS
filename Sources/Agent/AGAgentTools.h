#import <Foundation/Foundation.h>

/// The model-facing tools: runShellCommand, readFile, writeFile, editFile, deleteFile, and the
/// internet tools webSearch, downloadFile, gitClone (see AGNetworkTools). Which of them the model
/// sees and may call is decided by AGToolSettings (Settings > Tools).
/// Every path goes through AGGuardrails/AGPathJail; every result is bounded.
@interface AGAgentTools : NSObject

/// Gemini `functionDeclarations` payload (kept short: it is sent with every request). Contains only
/// the tools that are switched on; EMPTY (no tools block) when all are off.
+ (NSArray *)toolDeclarations;

/// The user's configured system prompt plus, in agent mode, the list of built-in skills (see AGSkills)
/// and one instruction to load them with loadSkill, so the model does not burn steps discovering the
/// toolchain. Nothing is added when the loadSkill tool is off. Also off with the BOOL default
/// "agent_env_briefing" = NO.
/// For the agent loop: the text to show the person when the model called askUser (question plus
/// numbered options), or nil when the call has no usable question.
+ (NSString *)questionTextFromArguments:(id)arguments;

+ (NSString *)systemPromptWithEnvironment:(NSString *)base pureChat:(BOOL)pureChat;
/// The same tools in OpenAI Chat Completions format: [{"type":"function","function":{name,description,parameters}}].
/// Derived from toolDeclarations so the two formats cannot drift apart.
+ (NSArray *)openAIToolDeclarations;

/// Runs one tool call. `arguments` comes straight from the model and may have
/// any shape; bad input yields an error string, never an exception.
+ (NSString *)executeToolNamed:(NSString *)name
                     arguments:(id)arguments
                     workspace:(NSString *)workspace
                   isCancelled:(BOOL (^)(void))cancelled;

+ (NSString *)readFileAtPath:(NSString *)path lineStart:(NSInteger)lineStart lineEnd:(NSInteger)lineEnd workspace:(NSString *)workspace;
+ (NSString *)writeFileAtPath:(NSString *)path content:(id)content workspace:(NSString *)workspace;
+ (NSString *)editFileAtPath:(NSString *)path oldText:(NSString *)oldText newText:(NSString *)newText replaceAll:(BOOL)replaceAll workspace:(NSString *)workspace;

/// Moves a file or folder into `<workspace>/.agent-trash/<timestamp>/` after the user
/// confirms (unless confirmation is switched off). Nothing is ever deleted for good,
/// and the workspace, the Theos folder, `.git` and the trash itself cannot be moved.
/// Folders need `recursive`. A symlink is removed itself; its target is never touched.
+ (NSString *)deleteFileAtPath:(NSString *)path recursive:(BOOL)recursive workspace:(NSString *)workspace isCancelled:(BOOL (^)(void))cancelled;

/// Name of the trash folder inside the workspace.
+ (NSString *)trashDirectoryName;

/// Max characters of one tool result sent to the model (default 8000).
+ (NSUInteger)toolOutputLimit;

/// Keeps the beginning AND the end of long text (errors are usually at the end
/// of build output) and says how much was dropped.
+ (NSString *)clipText:(NSString *)text toLimit:(NSUInteger)limit tailFraction:(double)tailFraction;

@end
