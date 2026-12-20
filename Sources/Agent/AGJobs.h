#import <Foundation/Foundation.h>

/// Background jobs for runShellCommand. A slow command (a Theos build on an iPhone 4S can take many
/// minutes) used to be killed at the timeout and the work thrown away. Now the command line runs on a
/// worker thread as a "job"; the tool call waits up to the normal timeout, and if the job is still
/// running it is MOVED TO THE BACKGROUND instead of killed: the model gets the job number, keeps
/// working, and polls or kills it with the jobs tool. Commands can also be started in the background
/// on purpose (background=true). Foundation-only; the commands still go through AGShellRunner, so
/// every guardrail, approval and the sandbox apply exactly as before.
///
/// Settings (NSUserDefaults): `agent_auto_background` (BOOL, default YES; NO = the old behaviour:
/// kill at the timeout), `agent_job_max_seconds` (default 1800, 60...7200: the hard limit of a job).
@interface AGJobs : NSObject

+ (BOOL)autoBackgroundEnabled;

/// How long a normal (foreground) call waits before moving the job to the background: the existing
/// `agent_command_timeout` setting (default 120 s, 1...900).
+ (NSTimeInterval)foregroundSeconds;

/// Runs `line` as a job. Waits up to `waitSeconds` (or, with `background`, just a moment to catch
/// instant failures such as a blocked command). Returns the normal command output when the job
/// finished in time, otherwise a note with the job number and the output so far.
+ (NSString *)runCommandLine:(NSString *)line workspace:(NSString *)workspace waitSeconds:(NSTimeInterval)waitSeconds
				  background:(BOOL)background isCancelled:(BOOL (^)(void))cancelled;

/// jobs tool: action is list, output or kill. `jobID` is ignored for list; `tailChars` limits output.
+ (NSString *)jobsAction:(NSString *)action jobID:(NSInteger)jobID tailChars:(NSInteger)tailChars;

/// One line per job that finished since the model last heard about it (and nil when none), so it can
/// be appended to the next tool result. Each job is reported once.
+ (NSString *)takeFinishedNotice;

/// Stops every running job (tests and app shutdown).
+ (void)killAllAndWait;

@end
