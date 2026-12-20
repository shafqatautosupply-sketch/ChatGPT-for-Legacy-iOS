#import <Foundation/Foundation.h>

/// Project instructions: if the workspace root has an AGENTS.md (or CLAUDE.md / CRUSH.md, first one
/// found), its text goes into the system prompt, so the person writes "build with make package,
/// target iOS 6, no ARC" once instead of in every chat. Only the workspace ROOT is read, never a
/// cloned repository's subfolders, and the file must really live inside the workspace (no symlink
/// out). Switch off with the BOOL default `agent_project_context` = NO. Foundation-only.
@interface AGProjectContext : NSObject

+ (NSString *)promptSectionForWorkspace:(NSString *)workspace;

@end
