#import <Foundation/Foundation.h>

/// Skills: short how-to guides the model can load on demand with the loadSkill tool, instead of
/// working out the toolchain by trial and error. They ship INSIDE the app (Agentic.app/Skills/<name>.md),
/// not in the workspace, so the model cannot edit them.
///
/// File format: optional header between two "---" lines (name, description), then Markdown.
/// Placeholders in the body are filled in when the skill is loaded: {{OS}} {{WORKSPACE}} {{THEOS}}
/// {{SDK}} {{SDK_VERSION}} {{SDKS}} {{TOOLS}}. Only the description of each skill is sent on every
/// request; the body costs tokens only when the model loads it. Foundation-only.
@interface AGSkills : NSObject

/// <app bundle>/Skills, or the folder in the `agent_skills_dir` default (used by the host-side tests).
+ (NSString *)skillsDirectory;

/// One dictionary per skill (name, description), sorted by name.
+ (NSArray *)availableSkills;

/// The guide with placeholders filled in, or a line starting "Error:" that lists the valid names.
+ (NSString *)loadSkillNamed:(NSString *)name;

/// The few lines added to the system prompt: what skills are and the list of names + descriptions.
/// nil when the app ships no skills.
+ (NSString *)promptSection;

@end
