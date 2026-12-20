// Tests for the features ported from the Crush agent: whitespace-tolerant editFile, project context
// (AGENTS.md), todos, native listDirectory/findFiles/searchText, background jobs, askUser.
#import <Foundation/Foundation.h>
#import "AGAgentTools.h"
#import "AGGuardrails.h"
#import "AGToolSettings.h"
#import "AGJobs.h"
#import "AGTodos.h"
#import "AGFileSearch.h"
#import "AGNotes.h"
static int fails = 0;
@interface ThreadProbe : NSObject @end
@implementation ThreadProbe
+ (void)run:(NSMutableDictionary *)probe { @autoreleasepool { [probe setObject:([AGNotes activeConversationID] ?: @"nil") forKey:@"seen"]; [AGNotes setActiveConversationID:@"chat-thread"]; [probe setObject:@"yes" forKey:@"done"]; } }
@end
#define CHECK(name, ...) do{ BOOL ok=(__VA_ARGS__); printf("%s %s\n", ok?"PASS":"FAIL", name); if(!ok)fails++; }while(0)
#define HAS(s, sub) ([(s) rangeOfString:(sub)].location != NSNotFound)
static NSString *ws = @"/tmp/agws2/ws";
static NSString *tool(NSString *name, NSDictionary *args) { return [AGAgentTools executeToolNamed:name arguments:args workspace:ws isCancelled:nil]; }
static NSString *put(NSString *path, NSString *text) { [AGAgentTools writeFileAtPath:path content:text workspace:ws]; return path; }
static NSString *slurp(NSString *path) { return [NSString stringWithContentsOfFile:[ws stringByAppendingPathComponent:path] encoding:NSUTF8StringEncoding error:nil]; }
static NSString *edit(NSString *path, NSString *old, NSString *neu, BOOL all) { return [AGAgentTools editFileAtPath:path oldText:old newText:neu replaceAll:all workspace:ws]; }
static void waitFor(double seconds) { [NSThread sleepForTimeInterval:seconds]; }

int main(){ @autoreleasepool {
 system("rm -rf /tmp/agws2; mkdir -p /tmp/agws2/ws /tmp/agws2/theos /tmp/agws2/outside; echo outside-secret > /tmp/agws2/outside/x.md");
 NSUserDefaults *d=[NSUserDefaults standardUserDefaults]; [d setObject:ws forKey:@"agent_workspace_dir"]; [d setObject:@"/tmp/agws2/theos" forKey:@"agent_theos_dir"];
 NSString *r;

 printf("=== 1. editFile: whitespace-tolerant fallback ===\n");
 put(@"t1.c", @"void f() {\n\tint a = 1;\n\tint b = 2;\n}\n");
 r=edit(@"t1.c", @"    int a = 1;\n    int b = 2;", @"    int a = 5;\n    int b = 6;\n    int c = 7;", NO);
 CHECK("spaces in old_text, tabs in file: applied, re-indented with tabs", [r hasPrefix:@"Success"] && HAS(r,@"re-indented") && HAS(r,@"lines 2-3") && [slurp(@"t1.c") isEqualToString:@"void f() {\n\tint a = 5;\n\tint b = 6;\n\tint c = 7;\n}\n"]);
 put(@"t2.c", @"    if (x) {\n        y();\n    }\n");
 r=edit(@"t2.c", @"  if (x) {\n      y();\n  }", @"  if (x) {\n      z();\n  }", NO);
 CHECK("wrong indentation depth: new_text gets the file's indentation", [r hasPrefix:@"Success"] && [slurp(@"t2.c") isEqualToString:@"    if (x) {\n        z();\n    }\n"]);
 put(@"t3.c", @"int  x   =  1;\nint y = 2;\n");
 r=edit(@"t3.c", @"int x = 1;", @"int x = 9;", NO);
 CHECK("extra spaces inside a line are ignored", [r hasPrefix:@"Success"] && [slurp(@"t3.c") isEqualToString:@"int x = 9;\nint y = 2;\n"]);
 put(@"t4.c", @"x  y\nq\nx   y\n");
 r=edit(@"t4.c", @"x y", @"X", NO);
 CHECK("ambiguous whitespace-insensitive match is refused, file untouched", [r hasPrefix:@"Error"] && HAS(r,@"2 places") && [slurp(@"t4.c") isEqualToString:@"x  y\nq\nx   y\n"]);
 r=edit(@"t4.c", @"x y", @"X", YES);
 CHECK("replace_all applies to every whitespace-equivalent block", [r hasPrefix:@"Success"] && HAS(r,@"2 replacements") && [slurp(@"t4.c") isEqualToString:@"X\nq\nX\n"]);
 put(@"t5.c", @"alpha();\nbeta();\n");
 r=edit(@"t5.c", @"alpha();", @"gamma();", NO);
 CHECK("exact match is used first and says nothing about whitespace", [r hasPrefix:@"Success"] && !HAS(r,@"Note:"));
 put(@"t6.c", @"  foobar();\n");
 r=edit(@"t6.c", @"bar( );", @"x", NO);
 CHECK("whole lines only: a fragment of a line does not match loosely", [r hasPrefix:@"Error"] && HAS(r,@"not found") && [slurp(@"t6.c") isEqualToString:@"  foobar();\n"]);
 [@"a\r\n    b\r\nc\r\n" writeToFile:[ws stringByAppendingPathComponent:@"t7.c"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
 r=edit(@"t7.c", @"\tb", @"\tB", NO);
 CHECK("CRLF file keeps its line endings; tab old_text vs space file", [r hasPrefix:@"Success"] && [slurp(@"t7.c") isEqualToString:@"a\r\n    B\r\nc\r\n"]);
 r=edit(@"t7.c", @"zzz", @"y", NO);
 CHECK("no match at all is still a plain not-found error", [r hasPrefix:@"Error"] && HAS(r,@"not found"));
 put(@"t8.c", @"one\n    two\nthree\n");
 r=edit(@"t8.c", @"\n  two  \n", @"2", NO);
 CHECK("blank lines around old_text do not stop a loose match", [r hasPrefix:@"Success"] && [slurp(@"t8.c") isEqualToString:@"one\n2\nthree\n"]);

 printf("=== 2. project instructions (AGENTS.md) ===\n");
 NSString *p;
 p=[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO]; CHECK("no AGENTS.md: prompt unchanged", [p isEqualToString:@"base"]);
 put(@"AGENTS.md", @"Build with make package.\nTarget iOS 6, no ARC.\n\x1b[31mred\x1b[0m");
 p=[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO];
 CHECK("AGENTS.md is added after the user's prompt", [p hasPrefix:@"base\n\n"] && HAS(p,@"Project instructions from AGENTS.md") && HAS(p,@"Target iOS 6, no ARC."));
 CHECK("control characters are stripped from it", !HAS(p,@"\x1b"));
 CHECK("pure chat never gets it", [[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:YES] isEqualToString:@"base"]);
 put(@"CLAUDE.md", @"claude file");
 p=[AGAgentTools systemPromptWithEnvironment:@"" pureChat:NO]; CHECK("AGENTS.md wins over CLAUDE.md; empty base gives just the section", [p hasPrefix:@"Project instructions from AGENTS.md"] && !HAS(p,@"claude file"));
 system("rm /tmp/agws2/ws/AGENTS.md"); p=[AGAgentTools systemPromptWithEnvironment:@"" pureChat:NO]; CHECK("CLAUDE.md is used when there is no AGENTS.md", HAS(p,@"from CLAUDE.md") && HAS(p,@"claude file"));
 system("rm /tmp/agws2/ws/CLAUDE.md; mkdir -p /tmp/agws2/ws/sub; echo sub-rules > /tmp/agws2/ws/sub/AGENTS.md");
 p=[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO]; CHECK("only the workspace root is read, never subfolders", [p isEqualToString:@"base"]);
 system("ln -s /tmp/agws2/outside/x.md /tmp/agws2/ws/AGENTS.md");
 p=[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO]; CHECK("AGENTS.md that is a symlink out of the workspace is ignored", [p isEqualToString:@"base"] && !HAS(p,@"outside-secret"));
 system("rm /tmp/agws2/ws/AGENTS.md");
 NSMutableString *longText=[NSMutableString string]; for(int i=0;i<600;i++) [longText appendFormat:@"rule number %d is important\n", i];
 put(@"AGENTS.md", longText); p=[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO];
 CHECK("a long AGENTS.md is cut at a line and says where to read the rest", [p length] < 6600 && HAS(p,@"continues; read it with readFile") && HAS(p,@"rule number 10 is important") && !HAS(p,@"rule number 599"));
 [d setBool:NO forKey:@"agent_project_context"]; p=[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO]; CHECK("switch off: nothing added", [p isEqualToString:@"base"]);
 [d removeObjectForKey:@"agent_project_context"]; system("rm /tmp/agws2/ws/AGENTS.md");

 printf("=== 3. todos ===\n");
 NSArray *list=[NSArray arrayWithObjects:
   [NSDictionary dictionaryWithObjectsAndKeys:@"Write Makefile",@"content",@"completed",@"status",nil],
   [NSDictionary dictionaryWithObjectsAndKeys:@"Build with make package",@"content",@"in_progress",@"status",nil],
   [NSDictionary dictionaryWithObjectsAndKeys:@"Report the .deb path",@"content",@"pending",@"status",nil], nil];
 r=tool(@"todos", [NSDictionary dictionaryWithObject:list forKey:@"todos"]);
 CHECK("todos: formatted checklist with counts", HAS(r,@"1 done, 1 in progress, 1 pending") && HAS(r,@"[x] Write Makefile") && HAS(r,@"[>] Build with make package") && HAS(r,@"[ ] Report the .deb path") && !HAS(r,@"Warning"));
 p=[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO];
 CHECK("todos: the current list is in the system prompt", HAS(p,@"Your current todo list") && HAS(p,@"[>] Build with make package"));
 [AGToolSettings setTool:AGToolTodos enabled:NO]; p=[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO];
 CHECK("todos: tool switched off -> not in the prompt, not callable", [p isEqualToString:@"base"] && HAS(tool(@"todos", [NSDictionary dictionaryWithObject:list forKey:@"todos"]), @"Unknown tool"));
 [d removeObjectForKey:@"ag_tool_todos"];
 r=tool(@"todos", [NSDictionary dictionaryWithObject:[NSArray arrayWithObjects:[NSDictionary dictionaryWithObjectsAndKeys:@"a",@"content",@"in_progress",@"status",nil],[NSDictionary dictionaryWithObjectsAndKeys:@"b",@"content",@"in_progress",@"status",nil],nil] forKey:@"todos"]);
 CHECK("todos: two tasks in progress gets a warning, not an error", HAS(r,@"Warning: more than one task"));
 r=tool(@"todos", [NSDictionary dictionaryWithObject:[NSArray arrayWithObject:[NSDictionary dictionaryWithObjectsAndKeys:@"a",@"content",@"done",@"status",nil]] forKey:@"todos"]); CHECK("todos: bad status is an error", HAS(r,@"Error: 'status'"));
 r=tool(@"todos", [NSDictionary dictionaryWithObject:@"nope" forKey:@"todos"]); CHECK("todos: not an array is an error", HAS(r,@"Error: 'todos' must be an array"));
 r=tool(@"todos", [NSDictionary dictionaryWithObject:[NSArray arrayWithObject:[NSDictionary dictionaryWithObject:@"x" forKey:@"content"]] forKey:@"todos"]); CHECK("todos: missing status is an error", HAS(r,@"Error"));
 NSMutableArray *many=[NSMutableArray array]; for(int i=0;i<26;i++) [many addObject:[NSDictionary dictionaryWithObjectsAndKeys:[NSString stringWithFormat:@"t%d",i],@"content",@"pending",@"status",nil]];
 r=tool(@"todos", [NSDictionary dictionaryWithObject:many forKey:@"todos"]); CHECK("todos: more than 25 is refused", HAS(r,@"at most 25"));
 NSString *before=[AGTodos currentList];
 r=tool(@"todos", [NSDictionary dictionaryWithObject:[NSArray array] forKey:@"todos"]); CHECK("todos: empty list clears it", HAS(r,@"cleared") && [AGTodos currentList]==nil && before!=nil);
 p=[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO]; CHECK("todos: cleared list leaves the prompt alone", [p isEqualToString:@"base"]);

 printf("=== 4. listDirectory / findFiles / searchText ===\n");
 system("cd /tmp/agws2/ws && rm -f t*.c && mkdir -p src/deep .hidden obj node_modules"
        " && printf 'int main(void) {\\n  return 0; // TODO fix\\n}\\n#import <foo.h>\\n' > src/a.m"
        " && printf '// header\\n#define A_B(x) 1\\n' > src/b.h && printf 'void deep(){}\\nint main2;\\n' > src/deep/c.m"
        " && printf '# readme\\nTODO: write docs\\n' > README.md && printf 'TODO hidden\\n' > .hidden/x.m && printf 'TODO obj\\n' > obj/junk.m && printf 'TODO nm\\n' > node_modules/y.m"
        " && printf 'TODO\\0binary\\n' > bin.dat && ln -s /etc link && ln -s /tmp/agws2/outside outlink"
        " && (printf 'TODO '; head -c 500 /dev/zero | tr '\\0' x; echo) > src/long.m && (for i in $(seq 1 30); do echo \"match $i\"; done) > src/many.m");
 r=tool(@"listDirectory", nil);
 CHECK("ls: default folder lists names, folders end with /, sizes shown", HAS(r,@"src/") && HAS(r,@"README.md  (") && HAS(r,@"bin.dat"));
 CHECK("ls: hidden files and build folders are left out", !HAS(r,@".hidden") && !HAS(r,@"obj") && !HAS(r,@"node_modules") && HAS(r,@"hidden files not shown"));
 CHECK("ls: symbolic links are marked and not followed", HAS(r,@"link -> (symbolic link)") && !HAS(r,@"passwd"));
 r=tool(@"listDirectory", [NSDictionary dictionaryWithObjectsAndKeys:@".",@"path",[NSNumber numberWithInt:2],@"depth",[NSNumber numberWithBool:YES],@"include_hidden",nil]);
 CHECK("ls: depth 2 shows children; include_hidden shows dot folders but never obj/.git", HAS(r,@"src/a.m") && HAS(r,@"src/deep/") && HAS(r,@".hidden/") && !HAS(r,@"obj"));
 r=tool(@"listDirectory", [NSDictionary dictionaryWithObject:@"src" forKey:@"path"]); CHECK("ls: a subfolder", HAS(r,@"a.m") && HAS(r,@"deep/") && !HAS(r,@"README"));
 CHECK("ls: missing path / a file / outside the workspace / through a symlink", HAS(tool(@"listDirectory",[NSDictionary dictionaryWithObject:@"nope" forKey:@"path"]),@"does not exist") && HAS(tool(@"listDirectory",[NSDictionary dictionaryWithObject:@"README.md" forKey:@"path"]),@"not a folder") && HAS(tool(@"listDirectory",[NSDictionary dictionaryWithObject:@"/etc" forKey:@"path"]),@"BLOCKED") && HAS(tool(@"listDirectory",[NSDictionary dictionaryWithObject:@"link" forKey:@"path"]),@"BLOCKED") && HAS(tool(@"listDirectory",[NSDictionary dictionaryWithObject:@"outlink" forKey:@"path"]),@"BLOCKED"));

 r=tool(@"findFiles", [NSDictionary dictionaryWithObject:@"*.m" forKey:@"pattern"]);
 CHECK("find *.m: any depth, skips hidden/obj/node_modules", HAS(r,@"src/a.m") && HAS(r,@"src/deep/c.m") && HAS(r,@"src/many.m") && !HAS(r,@"obj/junk.m") && !HAS(r,@".hidden/x.m") && !HAS(r,@"node_modules") && !HAS(r,@"b.h"));
 r=tool(@"findFiles", [NSDictionary dictionaryWithObjectsAndKeys:@"*.m",@"pattern",[NSNumber numberWithBool:YES],@"include_hidden",nil]); CHECK("find with include_hidden sees .hidden but still not obj", HAS(r,@".hidden/x.m") && !HAS(r,@"obj/junk.m"));
 r=tool(@"findFiles", [NSDictionary dictionaryWithObject:@"src/**/*.m" forKey:@"pattern"]); CHECK("find src/**/*.m (path glob)", HAS(r,@"src/a.m") && HAS(r,@"src/deep/c.m") && !HAS(r,@"junk"));
 r=tool(@"findFiles", [NSDictionary dictionaryWithObject:@"**/c.m" forKey:@"pattern"]); CHECK("find **/c.m", HAS(r,@"src/deep/c.m") && HAS(r,@"1 file match"));
 r=tool(@"findFiles", [NSDictionary dictionaryWithObject:@"{a,c}.m" forKey:@"pattern"]); CHECK("find {a,c}.m (braces)", HAS(r,@"src/a.m") && HAS(r,@"src/deep/c.m") && !HAS(r,@"many.m"));
 r=tool(@"findFiles", [NSDictionary dictionaryWithObject:@"README.*" forKey:@"pattern"]); CHECK("find README.*", HAS(r,@"README.md"));
 r=tool(@"findFiles", [NSDictionary dictionaryWithObject:@"link" forKey:@"pattern"]); CHECK("find reports a symlink as such and does not enter it", HAS(r,@"link (symbolic link)") && !HAS(r,@"passwd"));
 r=tool(@"findFiles", [NSDictionary dictionaryWithObject:@"*.zzz" forKey:@"pattern"]); CHECK("find with no match says so", HAS(r,@"no files match"));
 r=tool(@"findFiles", [NSDictionary dictionaryWithObjectsAndKeys:@"*.m",@"pattern",[NSNumber numberWithInt:2],@"limit",nil]); CHECK("find limit: shows 2 and how many more", HAS(r,@"more not shown"));
 CHECK("find: empty pattern, no pattern, outside the workspace", HAS(tool(@"findFiles",[NSDictionary dictionaryWithObject:@"  " forKey:@"pattern"]),@"Error") && HAS(tool(@"findFiles",nil),@"'pattern'") && HAS(tool(@"findFiles",[NSDictionary dictionaryWithObjectsAndKeys:@"*",@"pattern",@"../outside",@"path",nil]),@"BLOCKED"));
 CHECK("glob to regex", [[AGFileSearch regexForGlob:@"*.m"] isEqualToString:@"^[^/]*\\.m$"] && [[AGFileSearch regexForGlob:@"a/**/b"] isEqualToString:@"^a/(?:.*/)?b$"] && [AGFileSearch regexForGlob:@""]==nil);

 r=tool(@"searchText", [NSDictionary dictionaryWithObjectsAndKeys:@"TODO",@"pattern",@"*.m",@"include",nil]);
 CHECK("grep: path:line: text, include filter, skips hidden/obj/node_modules/binary", HAS(r,@"src/a.m:2: return 0; // TODO fix") && HAS(r,@"src/long.m:1:") && !HAS(r,@"README") && !HAS(r,@"junk.m") && !HAS(r,@".hidden") && !HAS(r,@"node_modules") && !HAS(r,@"bin.dat"));
 CHECK("grep: very long lines are cut", HAS(r,@"...") && [r length] < 800);
 r=tool(@"searchText", [NSDictionary dictionaryWithObject:@"TODO" forKey:@"pattern"]);
 CHECK("grep: without include also finds README.md; symlinked folders are not entered", HAS(r,@"README.md:2: TODO: write docs") && !HAS(r,@"root") && !HAS(r,@"outside-secret"));
 r=tool(@"searchText", [NSDictionary dictionaryWithObject:@"todo" forKey:@"pattern"]); CHECK("grep: case sensitive by default", HAS(r,@"no matches"));
 r=tool(@"searchText", [NSDictionary dictionaryWithObjectsAndKeys:@"todo",@"pattern",[NSNumber numberWithBool:YES],@"ignore_case",nil]); CHECK("grep: ignore_case", HAS(r,@"README.md:2"));
 r=tool(@"searchText", [NSDictionary dictionaryWithObject:@"(" forKey:@"pattern"]); CHECK("grep: invalid regex gives a hint", HAS(r,@"invalid regular expression") && HAS(r,@"literal_text"));
 r=tool(@"searchText", [NSDictionary dictionaryWithObjectsAndKeys:@"main(void)",@"pattern",[NSNumber numberWithBool:YES],@"literal_text",nil]); CHECK("grep: literal_text matches parentheses as typed", HAS(r,@"src/a.m:1: int main(void) {"));
 r=tool(@"searchText", [NSDictionary dictionaryWithObjectsAndKeys:@"match",@"pattern",[NSNumber numberWithInt:5],@"limit",nil]); CHECK("grep: match limit with a hint", HAS(r,@"5+ matches") && HAS(r,@"limit reached"));
 r=tool(@"searchText", [NSDictionary dictionaryWithObjectsAndKeys:@"deep",@"pattern",@"src/deep/c.m",@"path",nil]); CHECK("grep: a single file as path", HAS(r,@"src/deep/c.m:1: void deep(){}") && HAS(r,@"1 match"));
 r=tool(@"searchText", [NSDictionary dictionaryWithObjectsAndKeys:@"hidden",@"pattern",[NSNumber numberWithBool:YES],@"include_hidden",nil]); CHECK("grep: include_hidden searches dot folders", HAS(r,@".hidden/x.m:1"));
 CHECK("grep: no pattern / outside the workspace / via symlink", HAS(tool(@"searchText",nil),@"'pattern'") && HAS(tool(@"searchText",[NSDictionary dictionaryWithObjectsAndKeys:@"x",@"pattern",@"/etc",@"path",nil]),@"BLOCKED") && HAS(tool(@"searchText",[NSDictionary dictionaryWithObjectsAndKeys:@"x",@"pattern",@"link/passwd",@"path",nil]),@"BLOCKED"));
 CHECK("search tools can each be switched off", ({ [AGToolSettings setTool:AGToolSearchText enabled:NO]; BOOL off=HAS(tool(@"searchText",[NSDictionary dictionaryWithObject:@"x" forKey:@"pattern"]),@"Unknown tool"); [d removeObjectForKey:@"ag_tool_searchText"]; off; }));

 printf("=== 5. background jobs ===\n");
 [AGJobs killAllAndWait];
 [d setObject:[NSNumber numberWithInt:1] forKey:@"agent_command_timeout"];
 CHECK("jobs: nothing yet", HAS(tool(@"jobs",[NSDictionary dictionaryWithObject:@"list" forKey:@"action"]),@"No jobs."));
 NSDate *t0=[NSDate date]; r=tool(@"runShellCommand",[NSDictionary dictionaryWithObject:@"echo hi" forKey:@"command"]);
 CHECK("fast command: normal output, no job note, quick", [r isEqualToString:@"hi"] && [[NSDate date] timeIntervalSinceDate:t0] < 1.5);
 r=tool(@"runShellCommand",[NSDictionary dictionaryWithObject:@"echo a && echo b" forKey:@"command"]); CHECK("chained command output unchanged ($ lines)", HAS(r,@"$ echo a") && HAS(r,@"b"));
 r=tool(@"runShellCommand",[NSDictionary dictionaryWithObject:@"ls /nonexistent-dir-xyz" forKey:@"command"]); CHECK("failing command still reports its exit code", HAS(r,@"[exit code"));
 r=tool(@"runShellCommand",[NSDictionary dictionaryWithObject:@"notallowed 1" forKey:@"command"]); CHECK("blocked command: guardrail text straight back, no job", HAS(r,@"GUARDRAIL") && !HAS(r,@"background"));

 t0=[NSDate date]; r=tool(@"runShellCommand",[NSDictionary dictionaryWithObject:@"sleep 3 && echo slowdone" forKey:@"command"]);
 double waited=[[NSDate date] timeIntervalSinceDate:t0];
 CHECK("slow command: moved to the background after the timeout instead of being killed", HAS(r,@"still running after 1s") && HAS(r,@"moved to the background as job 1") && waited < 2.5 && !HAS(r,@"timed out"));
 CHECK("jobs list shows it running", HAS(tool(@"jobs",[NSDictionary dictionaryWithObject:@"list" forKey:@"action"]),@"job 1 [running"));
 waitFor(4.5);
 r=tool(@"listDirectory", nil);
 CHECK("when a job finishes the next tool result carries a one-line notice", HAS(r,@"[job 1 finished: finished OK") && HAS(r,@"action=output, job_id=1"));
 CHECK("the notice comes only once", !HAS(tool(@"listDirectory", nil),@"[job 1"));
 r=tool(@"jobs",[NSDictionary dictionaryWithObjectsAndKeys:@"output",@"action",[NSNumber numberWithInt:1],@"job_id",nil]); CHECK("jobs output of a finished job is its real output", HAS(r,@"job 1 finished OK") && HAS(r,@"slowdone"));

 t0=[NSDate date]; r=tool(@"runShellCommand",[NSDictionary dictionaryWithObjectsAndKeys:@"sleep 20",@"command",[NSNumber numberWithBool:YES],@"background",nil]);
 CHECK("background=true returns at once with the job number", HAS(r,@"started in the background as job 2") && [[NSDate date] timeIntervalSinceDate:t0] < 4.0);
 r=tool(@"jobs",[NSDictionary dictionaryWithObjectsAndKeys:@"kill",@"action",[NSNumber numberWithInt:2],@"job_id",nil]); CHECK("jobs kill stops it", HAS(r,@"Job 2 stopped"));
 CHECK("jobs list says killed", HAS(tool(@"jobs",[NSDictionary dictionaryWithObject:@"list" forKey:@"action"]),@"job 2 [killed"));
 CHECK("kill on a finished job is harmless", HAS(tool(@"jobs",[NSDictionary dictionaryWithObjectsAndKeys:@"kill",@"action",[NSNumber numberWithInt:2],@"job_id",nil]),@"already finished"));
 CHECK("jobs: unknown job and bad action", HAS(tool(@"jobs",[NSDictionary dictionaryWithObjectsAndKeys:@"output",@"action",[NSNumber numberWithInt:99],@"job_id",nil]),@"no job 99") && HAS(tool(@"jobs",[NSDictionary dictionaryWithObject:@"restart" forKey:@"action"]),@"action must be"));

 put(@"live.log", @"livehello\n");
 r=tool(@"runShellCommand",[NSDictionary dictionaryWithObjectsAndKeys:@"tail -f live.log",@"command",[NSNumber numberWithBool:YES],@"background",nil]);
 CHECK("background start already shows output printed so far", HAS(r,@"livehello") && HAS(r,@"as job 3"));
 system("echo livemore >> /tmp/agws2/ws/live.log"); waitFor(1.6);
 r=tool(@"jobs",[NSDictionary dictionaryWithObjectsAndKeys:@"output",@"action",[NSNumber numberWithInt:3],@"job_id",nil]);
 CHECK("jobs output of a RUNNING job shows its live output", HAS(r,@"job 3 running") && HAS(r,@"livehello") && HAS(r,@"livemore"));
 tool(@"jobs",[NSDictionary dictionaryWithObjectsAndKeys:@"kill",@"action",[NSNumber numberWithInt:3],@"job_id",nil]);

 for(int i=0;i<4;i++) tool(@"runShellCommand",[NSDictionary dictionaryWithObjectsAndKeys:@"sleep 20",@"command",[NSNumber numberWithBool:YES],@"background",nil]);
 r=tool(@"runShellCommand",[NSDictionary dictionaryWithObjectsAndKeys:@"sleep 20",@"command",[NSNumber numberWithBool:YES],@"background",nil]);
 CHECK("at most 4 jobs run at once", HAS(r,@"4 jobs are already running"));
 [AGJobs killAllAndWait];

 __block int polls=0; t0=[NSDate date];
 r=[AGAgentTools executeToolNamed:@"runShellCommand" arguments:[NSDictionary dictionaryWithObject:@"sleep 30" forKey:@"command"] workspace:ws isCancelled:^BOOL{ return ++polls > 8; }];
 CHECK("Stop while waiting kills the job and returns promptly", [[NSDate date] timeIntervalSinceDate:t0] < 8.0 && (HAS(r,@"cancelled") || HAS(r,@"[exit code")));
 [AGJobs killAllAndWait];

 [d setBool:NO forKey:@"agent_auto_background"];
 t0=[NSDate date]; r=tool(@"runShellCommand",[NSDictionary dictionaryWithObject:@"sleep 4" forKey:@"command"]);
 CHECK("agent_auto_background=NO: the old behaviour, killed at the timeout", HAS(r,@"[timed out after 1s") && [[NSDate date] timeIntervalSinceDate:t0] < 3.5 && !HAS(r,@"background"));
 [d removeObjectForKey:@"agent_auto_background"]; [d removeObjectForKey:@"agent_command_timeout"];
 CHECK("jobs tool can be switched off", ({ [AGToolSettings setTool:AGToolJobs enabled:NO]; BOOL off=HAS(tool(@"jobs",[NSDictionary dictionaryWithObject:@"list" forKey:@"action"]),@"Unknown tool"); [d removeObjectForKey:@"ag_tool_jobs"]; off; }));

 printf("=== 6. askUser ===\n");
 NSString *q=[AGAgentTools questionTextFromArguments:[NSDictionary dictionaryWithObjectsAndKeys:@"Which SDK?",@"question",[NSArray arrayWithObjects:@"6.1",@"9.3",@"",[NSNumber numberWithInt:5],@"7.0",nil],@"options",nil]];
 CHECK("question text: numbered options, junk options dropped", [q isEqualToString:@"Question from the agent: Which SDK?\n1. 6.1\n2. 9.3\n3. 7.0\nAnswer with a number or your own words."]);
 CHECK("question text: plain question, no options", [[AGAgentTools questionTextFromArguments:[NSDictionary dictionaryWithObject:@"Proceed?" forKey:@"question"]] isEqualToString:@"Question from the agent: Proceed?"]);
 CHECK("question text: nil without a usable question", [AGAgentTools questionTextFromArguments:nil]==nil && [AGAgentTools questionTextFromArguments:[NSDictionary dictionaryWithObject:@"   " forKey:@"question"]]==nil);
 NSMutableArray *seven=[NSMutableArray array]; for(int i=1;i<=9;i++) [seven addObject:[NSString stringWithFormat:@"o%d",i]];
 q=[AGAgentTools questionTextFromArguments:[NSDictionary dictionaryWithObjectsAndKeys:@"Pick",@"question",seven,@"options",nil]]; CHECK("question text: at most 6 options", HAS(q,@"6. o6") && !HAS(q,@"7. o7"));
 CHECK("askUser tool result tells the model its turn is over", HAS(tool(@"askUser",[NSDictionary dictionaryWithObject:@"Which SDK?" forKey:@"question"]),@"Your turn ends here") && HAS(tool(@"askUser",nil),@"'question'"));

 printf("=== 8. per-chat notes ===\n");
 [d setObject:@"/tmp/agws2/notes" forKey:@"agent_notes_dir"]; system("rm -rf /tmp/agws2/notes");
 [AGNotes setActiveConversationID:nil];
 CHECK("notes: without an active chat there is nothing to write to", HAS(tool(@"notes",[NSDictionary dictionaryWithObjectsAndKeys:@"add",@"action",@"x",@"text",nil]),@"no chat to keep notes for"));
 [AGNotes setActiveConversationID:@"chat-A"];
 CHECK("notes: empty pad reads as empty and adds nothing to the prompt", HAS(tool(@"notes",[NSDictionary dictionaryWithObject:@"read" forKey:@"action"]),@"no notes yet") && [[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO] isEqualToString:@"base"]);
 r=tool(@"notes",[NSDictionary dictionaryWithObjectsAndKeys:@"add",@"action",@"SDK is 6.1, target iOS 6.0",@"text",nil]);
 CHECK("notes: add saves and shows the pad with its size", HAS(r,@"Notes saved (26/1500 characters)") && HAS(r,@"SDK is 6.1, target iOS 6.0"));
 tool(@"notes",[NSDictionary dictionaryWithObjectsAndKeys:@"add",@"action",@"make package works\r\nwith  tabs\x01 and junk",@"text",nil]);
 CHECK("notes: add appends a new line; control characters and CRs are removed", [[AGNotes notesForConversation:@"chat-A"] isEqualToString:@"SDK is 6.1, target iOS 6.0\nmake package works\nwith  tabs and junk"]);
 p=[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO];
 CHECK("notes: the pad is in the system prompt, labelled as facts and not orders", [p hasPrefix:@"base\n\n"] && HAS(p,@"Your notes for this chat") && HAS(p,@"not orders") && HAS(p,@"make package works"));
 CHECK("notes: pure chat never gets them", [[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:YES] isEqualToString:@"base"]);
 [AGNotes setActiveConversationID:@"chat-B"];
 CHECK("notes: another chat has its own, empty pad", [AGNotes notesForConversation:@"chat-B"]==nil && [[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO] isEqualToString:@"base"] && HAS(tool(@"notes",[NSDictionary dictionaryWithObject:@"read" forKey:@"action"]),@"no notes yet"));
 tool(@"notes",[NSDictionary dictionaryWithObjectsAndKeys:@"add",@"action",@"only in B",@"text",nil]);
 [AGNotes setActiveConversationID:@"chat-A"];
 CHECK("notes: writing in B did not touch A", HAS([AGNotes notesForConversation:@"chat-A"],@"make package works") && !HAS([AGNotes notesForConversation:@"chat-A"],@"only in B"));
 r=tool(@"notes",[NSDictionary dictionaryWithObjectsAndKeys:@"replace",@"action",@"short",@"text",nil]);
 CHECK("notes: replace rewrites everything", HAS(r,@"Notes saved (5/1500") && [[AGNotes notesForConversation:@"chat-A"] isEqualToString:@"short"]);
 NSMutableString *big=[NSMutableString string]; for(int i=0;i<160;i++) [big appendString:@"0123456789"];
 r=tool(@"notes",[NSDictionary dictionaryWithObjectsAndKeys:@"add",@"action",big,@"text",nil]);
 CHECK("notes: over the 1500-character limit is refused with advice to shorten, pad unchanged", HAS(r,@"Error") && HAS(r,@"limit is 1500") && HAS(r,@"action=replace") && [[AGNotes notesForConversation:@"chat-A"] isEqualToString:@"short"]);
 r=tool(@"notes",[NSDictionary dictionaryWithObjectsAndKeys:@"replace",@"action",[big substringToIndex:1500],@"text",nil]); CHECK("notes: exactly 1500 characters fits", HAS(r,@"(1500/1500"));
 CHECK("notes: 1501 does not", HAS(tool(@"notes",[NSDictionary dictionaryWithObjectsAndKeys:@"replace",@"action",[big substringToIndex:1501],@"text",nil]),@"Error"));
 CHECK("notes: bad action, missing text", HAS(tool(@"notes",[NSDictionary dictionaryWithObject:@"delete" forKey:@"action"]),@"action must be") && HAS(tool(@"notes",[NSDictionary dictionaryWithObjectsAndKeys:@"add",@"action",@"   ",@"text",nil]),@"'text' is required"));
 r=tool(@"notes",[NSDictionary dictionaryWithObject:@"clear" forKey:@"action"]); CHECK("notes: clear empties the pad and the prompt", HAS(r,@"cleared") && [AGNotes notesForConversation:@"chat-A"]==nil && [[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO] isEqualToString:@"base"]);
 tool(@"notes",[NSDictionary dictionaryWithObjectsAndKeys:@"add",@"action",@"keep me",@"text",nil]);
 [AGNotes deleteNotesForConversation:@"chat-A"]; CHECK("notes: deleting the chat's notes removes them", [AGNotes notesForConversation:@"chat-A"]==nil);
 for (NSString *bad in [NSArray arrayWithObjects:@"../evil", @"a/b", @".hidden", @"", @"x y", nil]) {
   [AGNotes setActiveConversationID:bad];
   const char *nm=[[NSString stringWithFormat:@"notes: unsafe chat id '%@' is refused (no file outside the notes folder)", bad] UTF8String];
   CHECK(nm, (HAS(tool(@"notes",[NSDictionary dictionaryWithObjectsAndKeys:@"add",@"action",@"x",@"text",nil]),@"no chat") || [bad length]==0) && ![[NSFileManager defaultManager] fileExistsAtPath:@"/tmp/agws2/evil.txt"]);
 }
 [AGNotes setActiveConversationID:@"chat-A"];
 {   // a different thread has its own active chat
   NSMutableDictionary *probe = [NSMutableDictionary dictionary];
   [NSThread detachNewThreadSelector:@selector(run:) toTarget:[ThreadProbe class] withObject:probe];
   for (int i = 0; i < 100 && ![probe objectForKey:@"done"]; i++) waitFor(0.05);
   CHECK("notes: another thread starts with no active chat and cannot change this thread's", [[probe objectForKey:@"seen"] isEqualToString:@"nil"] && [[AGNotes activeConversationID] isEqualToString:@"chat-A"]);
 }
 CHECK("notes: the active chat is per thread (this thread kept chat-A)", [[AGNotes activeConversationID] isEqualToString:@"chat-A"]);
 [AGToolSettings setTool:AGToolNotes enabled:NO];
 [AGNotes setActiveConversationID:@"chat-A"]; [AGNotes applyAction:@"replace" text:@"hidden when off"];
 CHECK("notes: tool switched off -> not callable and not in the prompt", HAS(tool(@"notes",[NSDictionary dictionaryWithObject:@"read" forKey:@"action"]),@"Unknown tool") && [[AGAgentTools systemPromptWithEnvironment:@"base" pureChat:NO] isEqualToString:@"base"]);
 [d removeObjectForKey:@"ag_tool_notes"]; [AGNotes deleteNotesForConversation:@"chat-A"]; [AGNotes setActiveConversationID:nil];
 NSMutableDictionary *nd=[NSMutableDictionary dictionary]; for(NSDictionary *g in [AGAgentTools toolDeclarations]) for(NSDictionary *f in [g objectForKey:@"functionDeclarations"]) [nd setObject:f forKey:[f objectForKey:@"name"]];
 CHECK("notes: declared with a required action", [nd objectForKey:@"notes"] && [[[[nd objectForKey:@"notes"] objectForKey:@"parameters"] objectForKey:@"required"] containsObject:@"action"]);

 printf("=== 7. declarations ===\n");
 NSMutableDictionary *decl=[NSMutableDictionary dictionary];
 for(NSDictionary *g in [AGAgentTools toolDeclarations]) for(NSDictionary *f in [g objectForKey:@"functionDeclarations"]) [decl setObject:f forKey:[f objectForKey:@"name"]];
 CHECK("all six new tools are declared by default", [decl objectForKey:@"todos"] && [decl objectForKey:@"listDirectory"] && [decl objectForKey:@"findFiles"] && [decl objectForKey:@"searchText"] && [decl objectForKey:@"jobs"] && [decl objectForKey:@"askUser"]);
 NSDictionary *todoSchema=[[[[decl objectForKey:@"todos"] objectForKey:@"parameters"] objectForKey:@"properties"] objectForKey:@"todos"];
 CHECK("todos schema: ARRAY of OBJECT {content,status}", [[todoSchema objectForKey:@"type"] isEqual:@"ARRAY"] && [[[todoSchema objectForKey:@"items"] objectForKey:@"type"] isEqual:@"OBJECT"] && [[[[todoSchema objectForKey:@"items"] objectForKey:@"properties"] objectForKey:@"status"] objectForKey:@"type"]);
 NSDictionary *optSchema=[[[[decl objectForKey:@"askUser"] objectForKey:@"parameters"] objectForKey:@"properties"] objectForKey:@"options"];
 CHECK("askUser schema: options is an ARRAY of STRING", [[optSchema objectForKey:@"type"] isEqual:@"ARRAY"] && [[[optSchema objectForKey:@"items"] objectForKey:@"type"] isEqual:@"STRING"]);
 CHECK("runShellCommand has the background flag", [[[[[decl objectForKey:@"runShellCommand"] objectForKey:@"parameters"] objectForKey:@"properties"] objectForKey:@"background"] objectForKey:@"type"] != nil);
 NSString *oa=[[AGAgentTools openAIToolDeclarations] description];
 CHECK("OpenAI format: nested schema types are lowercase (array/object/string)", HAS(oa,@"array") && !HAS(oa,@"ARRAY") && !HAS(oa,@"= OBJECT") && !HAS(oa,@"= STRING"));

 [AGJobs killAllAndWait];
 printf("\n%s (%d failures)\n", fails ? "SOME FAILED" : "ALL PASSED", fails); return fails; }}
